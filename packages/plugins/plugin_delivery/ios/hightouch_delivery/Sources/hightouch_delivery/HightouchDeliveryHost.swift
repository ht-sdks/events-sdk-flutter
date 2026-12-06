import Flutter
import Hightouch
import HightouchPush
import UserNotifications

/// Initialize in didFinishLaunching, before iOS can deliver a notification or
/// start Flutter. Native delegates can still be supplied for background work.
public final class HightouchDeliveryHost: NSObject, HightouchSilentPushDelegate, HightouchCustomActionDelegate {
    static let shared = HightouchDeliveryHost()
    private(set) static var initialized = false
    // The native SDK calls the silent delegate from a child Task.
    @TaskLocal private static var receivingIdentity: Int?
    private let identityLock = NSLock()
    private var identityVersion = 0
    private var pending: [[String: Any]] = []
    private var sinks: [UUID: FlutterEventSink] = [:]

    @MainActor
    public static func initialize(
        analytics: Analytics, config: HightouchPushConfig, appDelegate: FlutterAppDelegate
    ) {
        var config = config
        if config.silentPushDelegate == nil { config.silentPushDelegate = shared }
        if config.customActionDelegate == nil { config.customActionDelegate = shared }
        HightouchPush.initialize(analytics: analytics, config: config)
        if !initialized {
            appDelegate.add(shared)
        }
        initialized = true
    }

    /// Forward owned taps from the host's notification-center delegate.
    public static func didReceive(
        _ center: UNUserNotificationCenter, response: UNNotificationResponse,
        completion: @escaping () -> Void
    ) {
        if response.actionIdentifier != UNNotificationDismissActionIdentifier,
            let data = HightouchAppIntegration.customData(from: response), !data.isEmpty
        {
            var event: [String: Any] = ["kind": "tap", "customData": data]
            if response.actionIdentifier != UNNotificationDefaultActionIdentifier {
                event["buttonIdentifier"] = response.actionIdentifier
            }
            shared.emit(event)
        }
        HightouchAppIntegration.userNotificationCenter(
            center, didReceive: response, withCompletionHandler: completion)
    }

    public func receive(customData: [String: String]) async {
        let version = Self.receivingIdentity ?? identityLock.withLock { identityVersion }
        await MainActor.run {
            if version == identityVersion { emit(["kind": "silent", "customData": customData]) }
        }
    }

    public func handle(customAction action: HightouchAction, inContext context: HightouchActionContext) -> Bool {
        var event: [String: Any] = ["kind": "customAction", "actionType": action.type]
        event["actionData"] = action.data
        if case .actionButton(let identifier) = context.source { event["buttonIdentifier"] = identifier }
        emit(event)
        return true
    }

    private func emit(_ event: [String: Any]) {
        if !Thread.isMainThread {
            // A sign-out can reach the main queue before this background callback.
            let version = identityLock.withLock { identityVersion }
            DispatchQueue.main.async {
                if version == self.identityVersion { self.emit(event) }
            }
        } else if !sinks.isEmpty {
            sinks.values.forEach { $0(event) }
        } else {
            if pending.count == 32 { pending.removeFirst() }
            pending.append(event)
        }
    }

    func listen(id: UUID, events: @escaping FlutterEventSink) {
        sinks[id] = events
        pending.forEach { events($0) }
        pending.removeAll()
    }

    func cancel(id: UUID) { sinks.removeValue(forKey: id) }
    func clearPending() {
        identityLock.withLock { identityVersion &+= 1 }
        pending.removeAll()
    }
}

// FlutterAppDelegate advertises the background fetch selector to UIKit only
// when a registered lifecycle delegate implements it. Register at app launch
// so a silent push can run even before there is a Flutter engine.
extension HightouchDeliveryHost: FlutterApplicationLifeCycleDelegate {
    public func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        HightouchPush.register(token: deviceToken)
    }

    public func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completion: @escaping (UIBackgroundFetchResult) -> Void
    ) -> Bool {
        guard let payload = userInfo["hightouch"] as? [String: Any],
            payload["messageId"] is String
                || (payload["command"] as? [String: Any])?["verb"] as? String == "syncMessages"
        else { return false }
        let version = identityLock.withLock { identityVersion }
        Self.$receivingIdentity.withValue(version) {
            HightouchAppIntegration.application(
                application, didReceiveRemoteNotification: userInfo,
                fetchCompletionHandler: completion)
        }
        return true
    }
}

final class PushStream: NSObject, FlutterStreamHandler {
    private let id = UUID()

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        HightouchDeliveryHost.shared.listen(id: id, events: events)
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        cancel()
        return nil
    }

    func cancel() { HightouchDeliveryHost.shared.cancel(id: id) }
}
