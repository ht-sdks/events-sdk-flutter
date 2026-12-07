# Hightouch Delivery for Flutter

Add push notifications and embedded in-app messages to an iOS or Android Flutter app. The native SDK receives notifications and manages the per-user inbox even when the Flutter engine is stopped. Dart reads the inbox, renders your UI, and records interactions.

From a checkout, add the package to the app's `pubspec.yaml` and run `flutter pub get`.

```yaml
dependencies:
  hightouch_delivery:
    path: ../events-sdk-flutter/packages/plugins/plugin_delivery
```

## iOS

Use Flutter's Swift Package Manager integration. When installed alongside `hightouch_events`, Flutter also uses CocoaPods for its `flutter_fgbg` dependency. The plugin links the `Hightouch` and `HightouchPush` products from Swift SDK 2.0.0. Add Push Notifications and Background Modes → Remote notifications to the Runner target. Configure the Hightouch push app with APNs credentials for the app’s bundle ID.

Initialize at launch in `AppDelegate.application(_:didFinishLaunchingWithOptions:)`. Use your workspace's Events write key and the Hightouch push app ID. Pass your existing native Analytics instance if you have one. If Flutter Events already tracks app lifecycle events, turn off lifecycle tracking on the native delivery client as shown here.

```swift
import Hightouch
import HightouchPush
import hightouch_delivery

let analytics = Analytics(configuration: Configuration(writeKey: writeKey)
    .trackApplicationLifecycleEvents(false))
var config = HightouchPushConfig(appId: appId)
config.messages = HightouchMessagesConfig()
HightouchDeliveryHost.initialize(analytics: analytics, config: config, appDelegate: self)
```

If your app has no notification-center delegate, set `UNUserNotificationCenter.current().delegate = self` in the Flutter AppDelegate at launch. The host registers a Flutter application lifecycle delegate for APNs token changes and background notifications. If the app overrides these callbacks, forward them to `super` so Flutter can dispatch them. In your notification-center delegate, forward taps on Hightouch notifications to `HightouchDeliveryHost.didReceive(_:response:completion:)`. Preserve the app’s existing handling for other providers.

```swift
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
```

Request alert, badge and sound authorization at the point chosen by your app, then call `UIApplication.shared.registerForRemoteNotifications()` on the main thread. Choose foreground presentation options in your notification-center delegate. For rich media and dynamic action buttons, add a Notification Service Extension, link the same `HightouchPush` product to that target, and subclass its extension.

```swift
import HightouchPush

final class NotificationService: HightouchNotificationServiceExtension {}
```

The native config also accepts a URL delegate, allowed schemes, token heartbeat interval and automatic foreground badge clearing. Use `HightouchDelivery.setBadge(count)` or `resetBadge()` on iOS to change the badge from Dart. [Apple background notification setup](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app)

## Android

The plugin pins the native Kotlin SDK at `0de462e750`. The published Maven Central version 0.1.0 predates embedded messages and the consent APIs. The plugin requires WorkManager 2.11.2 or later so minified apps can start the worker that displays image notifications. Add JitPack alongside Google and Maven Central in the repositories used by the app and its plugins. For projects with centralized repositories, use `dependencyResolutionManagement.repositories` in `settings.gradle.kts`.

```kotlin
maven("https://jitpack.io") {
    content { includeGroup("com.github.ht-sdks.events-sdk-kotlin") }
}
```

Configure Firebase Cloud Messaging for the application ID, including the Google Services plugin and the app's `google-services.json`. Initialize in `Application.onCreate()`, and register that Application class in the manifest. Request `POST_NOTIFICATIONS` at runtime on Android 13 or later.

```kotlin
import com.hightouch.analytics.kotlin.android.Analytics
import com.hightouch.analytics.kotlin.push.messages.HightouchMessagesConfig
import com.hightouch.flutter.delivery.HightouchDeliveryHost

val analytics = Analytics(writeKey, this)
val config = HightouchDeliveryHost.config(appId)
    .setMessages(HightouchMessagesConfig.Builder().build())
    .build()
HightouchDeliveryHost.initialize(analytics, config)
```

The native service handles FCM token refresh, background messages, notification display, rich media and action buttons. If your app owns its FirebaseMessagingService, forward its token and message callbacks using the native integration instructions. [Android integration](https://github.com/ht-sdks/events-sdk-kotlin/blob/0de462e750/docs/push/integration.md)

## Flutter

Call `identify` at login and `logout` at sign-out so that the device token follows the account. Supply the same application user ID if you also use the Dart `hightouch_events` client. Delivery consent, wipe and identity operations apply to the native delivery client. The standalone Dart Events client has its own state and anonymous ID.

```dart
import 'package:hightouch_delivery/hightouch_delivery.dart';

await HightouchDelivery.identify(userId, traits: {'tier': 'gold'});
await HightouchDelivery.syncMessages(force: true);
final home = await HightouchDelivery.messages(
  query: const MessageQuery(locationId: 'home', limit: 3),
);
```

Render `message.content` and `message.customValues` in your widget. Listen to `messageChanges` to reload the current user’s query after an insert, update or removal. The stream emits a signal for changes anywhere in the native cache, including syncs that finish after an account switch. Also reload on login and logout. The query supports location, variant, sort order, limit and expired messages. Use `message(id)` for lookup. `messageCount(query: ...)` counts matching messages up to the query limit.

Record each event when the corresponding user interaction happens.

```dart
await HightouchDelivery.trackImpression(message.messageId);
await HightouchDelivery.trackClick(message.messageId, identifier: 'primary');
await HightouchDelivery.trackDismissed(message.messageId);
```

Dismissal suppresses the message on later syncs for the current user. `deleteMessage` and `clearCachedMessages` remove local entries that a later sync may fetch again. A sync requires an identified user, a registered push token and enabled collection. `syncMessages` returns zero when it skips a fetch, otherwise it returns the number of changed entries. It throws `PlatformException` if the native fetch fails. Configure launch sync, foreground sync, cooldown, storage cap and gateway overrides through the native message config.

Subscribe to `pushEvents` early for silent custom data, custom actions and tap data. A tap carrying both a custom action and custom data can emit two events. On iOS, read the custom data from the tap event. On Android, the custom action also carries it, and the tap event arrives when the SDK launches the app. Built-in URL actions use the native URL handler and scheme allowlist. Native handlers can take ownership of custom actions and silent pushes. Use a native silent handler for work that must finish within the OS background deadline. The stream keeps the last 32 events received without a listener in this process. Switching accounts, signing out, or wiping data through the plugin discards queued events.

For opt-in collection, set the default on native Analytics before initialization and on Android's push config as well. Use `setDataCollectionEnabled` for later changes, `isDataCollectionEnabled` to read the stored choice, and `wipeData` to initiate the native device deletion flow.

## Run the tests locally

Run these commands from the delivery package. The test host installs both Events and Delivery in an empty directory. Its local HTTP server records token and engagement uploads.

```sh
flutter pub get
flutter analyze
flutter test
python3 integration_test/host/prepare.py /tmp/hightouch-delivery-test
flutter devices
python3 integration_test/host/run.py /tmp/hightouch-delivery-test DEVICE_ID
```

Use an iOS simulator or an Android 13+ emulator. The iOS runner sends a visible notification through `simctl push` and passes silent and sync payloads through the registered application delegate. Add `--tap-ios` to also verify a notification tap. Allow notifications and tap the “Local offer” banner when the test prompts. The Android runner uses `adb` from PATH or `ANDROID_HOME`, supplies FCM data locally, and exercises the posted notification’s body tap and background action button.

To test Android process restoration, run the following against the prepared host and an emulator. It installs a minified release APK, opens it with notification data, kills the background process, and checks which taps reach Dart when Android reopens the task. It also serves an image on the emulator and checks that Android posts a picture notification.

```sh
python3 integration_test/host/android_restore_test.py /tmp/hightouch-delivery-test emulator-5554
```
