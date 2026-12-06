import Flutter
import Hightouch
import HightouchPush
import UIKit
import hightouch_delivery

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private var lastForegroundTitle: String?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let host = "localhost:18749"
        let analytics = Analytics(
            configuration: Configuration(writeKey: "local-write-key")
                .apiHost(host + "/v1").cdnHost(host).flushAt(1).trackApplicationLifecycleEvents(false))
        var messages = HightouchMessagesConfig()
        messages.messagesHost = host
        messages.syncOnLaunch = false
        var config = HightouchPushConfig(appId: "local-app")
        config.messages = messages
        HightouchDeliveryHost.initialize(analytics: analytics, config: config, appDelegate: self)
        UNUserNotificationCenter.current().delegate = self
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    // Keep the fixture independent of simulator-issued token rotations on identify.
    override func application(
        _ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data
    ) {
        super.application(
            application, didRegisterForRemoteNotificationsWithDeviceToken: Data([10, 11, 0, 17, 34]))
    }

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        let fixture = FlutterMethodChannel(
            name: "delivery_test/inject",
            binaryMessenger: engineBridge.applicationRegistrar.messenger())
        guard let delivery = engineBridge.pluginRegistry.valuePublished(byPlugin: "HightouchDeliveryPlugin")
            as? HightouchDeliveryPlugin else { preconditionFailure("Missing registered delivery plugin") }
        fixture.setMethodCallHandler { [weak self] call, result in
            switch call.method {
            case "authorize":
                let options: UNAuthorizationOptions =
                    call.arguments as? Bool == true ? [.alert, .badge, .sound] : [.alert, .badge, .provisional]
                UNUserNotificationCenter.current().requestAuthorization(options: options) {
                    granted, _ in DispatchQueue.main.async { result(granted) }
                }
            case "foregroundTitle": result(self?.lastForegroundTitle)
            case "background", "backgroundAndLogout":
                // Exercise FlutterAppDelegate's actual dispatch through the registered
                // lifecycle delegates. simctl's background fetch action lacks userInfo.
                guard let payload = call.arguments as? [String: Any],
                    let delegate = UIApplication.shared.delegate,
                    delegate.responds(
                        to: #selector(
                            UIApplicationDelegate.application(
                                _:didReceiveRemoteNotification:fetchCompletionHandler:)))
                else {
                    result(FlutterError(code: "no_delegate", message: nil, details: nil))
                    return
                }
                delegate.application?(
                    UIApplication.shared,
                    didReceiveRemoteNotification: ["aps": ["content-available": 1], "hightouch": payload],
                    fetchCompletionHandler: { outcome in result(outcome != .failed) })
                if call.method == "backgroundAndLogout" {
                    // End the session in the same main-thread turn that accepted the push.
                    let logout = FlutterMethodCall(methodName: "logout", arguments: nil)
                    delivery.handle(logout) { _ in }
                }
            default: result(FlutterMethodNotImplemented)
            }
        }
    }

    override func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        lastForegroundTitle = notification.request.content.title
        if #available(iOS 14, *) {
            completion([.banner, .list])
        } else {
            completion([.alert])
        }
    }

    override func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completion: @escaping () -> Void
    ) {
        guard response.notification.request.content.userInfo["hightouch"] != nil else {
            super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completion)
            return
        }
        HightouchDeliveryHost.didReceive(center, response: response, completion: completion)
    }
}
