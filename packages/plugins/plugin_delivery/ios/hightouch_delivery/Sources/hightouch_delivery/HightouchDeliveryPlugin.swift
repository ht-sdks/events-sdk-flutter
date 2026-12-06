import Flutter
import Foundation
import HightouchPush

public final class HightouchDeliveryPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    private let pushStream = PushStream()
    private var changeObserver: NSObjectProtocol?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let plugin = HightouchDeliveryPlugin()
        let messenger = registrar.messenger()
        let methods = FlutterMethodChannel(name: "com.hightouch.flutter/delivery", binaryMessenger: messenger)
        registrar.addMethodCallDelegate(plugin, channel: methods)
        FlutterEventChannel(name: "com.hightouch.flutter/messageChanges", binaryMessenger: messenger)
            .setStreamHandler(plugin)
        FlutterEventChannel(name: "com.hightouch.flutter/pushEvents", binaryMessenger: messenger)
            .setStreamHandler(plugin.pushStream)
        registrar.publish(plugin)
    }

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
        -> FlutterError?
    {
        removeObserver()
        changeObserver = NotificationCenter.default.addObserver(
            forName: .hightouchMessagesDidChange,
            object: nil, queue: .main
        ) { notification in
            guard
                let change = notification.userInfo?[HightouchMessages.changeUserInfoKey]
                    as? HightouchMessagesChange
            else { return }
            events([
                "insertedIds": change.insertedIds, "updatedIds": change.updatedIds,
                "removedIds": change.removedIds,
            ])
        }
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        removeObserver()
        return nil
    }

    private func removeObserver() {
        if let observer = changeObserver { NotificationCenter.default.removeObserver(observer) }
        changeObserver = nil
    }

    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        pushStream.cancel()
        removeObserver()
    }

    deinit { removeObserver() }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard HightouchDeliveryHost.initialized else {
            result(
                FlutterError(
                    code: "uninitialized", message: "Initialize HightouchDeliveryHost at app launch.", details: nil
                ))
            return
        }
        let args = call.arguments as? [String: Any] ?? [:]
        let string = call.arguments as? String
        let invalid = FlutterError(code: "invalid_argument", message: call.method, details: nil)
        switch call.method {
        case "userId": result(HightouchPush.userId)
        case "anonymousId": result(HightouchPush.anonymousId)
        case "identify":
            guard let id = args["userId"] as? String, !id.isEmpty else {
                result(invalid)
                return
            }
            var traits: [String: Any]?
            if let json = args["traits"] as? String {
                guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
                else {
                    result(invalid)
                    return
                }
                traits = object
            }
            if let old = HightouchPush.userId, old != id { HightouchDeliveryHost.shared.clearPending() }
            HightouchPush.identify(userId: id, traits: traits)
            result(nil)
        case "logout":
            HightouchDeliveryHost.shared.clearPending()
            HightouchPush.logout()
            result(nil)
        case "registerToken":
            guard let hex = string, !hex.isEmpty, hex.utf8.count % 2 == 0,
                hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
                )
            else {
                result(invalid)
                return
            }
            var token = Data()
            var i = hex.startIndex
            while i < hex.endIndex {
                let next = hex.index(i, offsetBy: 2)
                token.append(UInt8(hex[i..<next], radix: 16)!)
                i = next
            }
            HightouchPush.register(token: token)
            result(nil)
        case "collectionEnabled": result(HightouchPush.isDataCollectionEnabled)
        case "setCollectionEnabled":
            guard let enabled = call.arguments as? Bool else {
                result(invalid)
                return
            }
            HightouchPush.setDataCollectionEnabled(enabled)
            result(nil)
        case "wipeData":
            HightouchDeliveryHost.shared.clearPending()
            HightouchPush.wipeData()
            result(nil)
        case "setBadge":
            guard let count = call.arguments as? Int else {
                result(invalid)
                return
            }
            Task { @MainActor in
                await HightouchPush.setBadge(count)
                result(nil)
            }
        case "sync":
            HightouchMessages.sync(force: call.arguments as? Bool ?? false) { outcome in
                DispatchQueue.main.async {
                    switch outcome {
                    case .changed(let count): result(count)
                    case .unchanged: result(0)
                    case .failed(let error):
                        result(
                            FlutterError(code: "sync_failed", message: error.localizedDescription, details: nil))
                    }
                }
            }
        case "messagesEnabled": result(HightouchMessages.isInitialized)
        case "messageCount": result(HightouchMessages.messageCount(matching: query(args)))
        case "messages":
            HightouchMessages.loadMessages(matching: query(args)) { messages in
                do { result(try messages.map(Self.encode)) } catch {
                    result(
                        FlutterError(code: "invalid_payload", message: error.localizedDescription, details: nil))
                }
            }
        case "message":
            guard let id = string else {
                result(invalid)
                return
            }
            do { result(try HightouchMessages.message(withId: id).map(Self.encode)) } catch {
                result(FlutterError(code: "invalid_payload", message: error.localizedDescription, details: nil))
            }
        case "deleteMessage":
            guard let id = string else {
                result(invalid)
                return
            }
            HightouchMessages.deleteMessage(withId: id) { result($0) }
        case "clearMessages": HightouchMessages.clearCachedMessages { result($0) }
        case "trackImpression", "trackDismissed":
            guard let id = string else {
                result(invalid)
                return
            }
            if call.method == "trackImpression" {
                HightouchMessages.trackImpression(messageId: id)
            } else {
                HightouchMessages.trackDismissed(messageId: id)
            }
            result(nil)
        case "trackClick":
            guard let id = args["messageId"] as? String else {
                result(invalid)
                return
            }
            HightouchMessages.trackClick(messageId: id, identifier: args["identifier"] as? String)
            result(nil)
        default: result(FlutterMethodNotImplemented)
        }
    }

    private static func encode(_ message: HightouchMessage) throws -> [String: Any] {
        var fields: [String: Any] = ["payload": String(decoding: try message.payloadData(), as: UTF8.self)]
        fields["createdAt"] = message.createdAt.map { $0.timeIntervalSince1970 * 1000 }
        fields["expiresAt"] = message.expiresAt.map { $0.timeIntervalSince1970 * 1000 }
        return fields
    }

    private func query(_ args: [String: Any]) -> HightouchMessageQuery {
        let sort: HightouchMessageSort
        switch args["sort"] as? String {
        case "priorityThenOldest": sort = .priorityThenOldest
        case "newestFirst": sort = .newestFirst
        case "oldestFirst": sort = .oldestFirst
        default: sort = .priorityThenNewest
        }
        return HightouchMessageQuery(
            locationId: args["locationId"] as? String,
            variantSlug: args["variantSlug"] as? String,
            limit: args["limit"] as? Int,
            includeExpired: args["includeExpired"] as? Bool ?? false,
            sort: sort,
            now: (args["now"] as? NSNumber).map {
                Date(timeIntervalSince1970: $0.doubleValue / 1000)
            })
    }
}
