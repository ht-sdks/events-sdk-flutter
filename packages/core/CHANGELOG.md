## 1.3.2

- Keep transiently failed events queued with their original message IDs and preserve events added during an in-flight upload.
- Preserve captured event data and identity when replaying events queued during startup or reset.

## 1.3.1

- Fixed an unhandled `FileSystemException` (e.g. `No space left on device`, errno 28) when persisting state. Write failures are now reported to the configured error handler as `StorageUnableToWrite`, and the file lock and handle are always released when a write fails.

## 1.3.0

- Added Swift Package Manager support for iOS and macOS, per [Flutter's plugin-author migration guide](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-plugin-authors). CocoaPods remains fully supported; native sources moved to `ios/hightouch_events/Sources/hightouch_events/` and `macos/hightouch_events/Sources/hightouch_events/`, and the podspecs now point at the new paths.

## 1.2.1

- Upgraded the Android Kotlin Gradle plugin to 2.4.20-RC3 to fix [CVE-2026-53914](https://github.com/advisories/GHSA-r937-wjx7-w2jp) (unsafe deserialization in Kotlin build cache metadata). 2.4.20 stable is not published yet; 2.4.20-RC3 is the latest patched release.
- Raised the Android Gradle Plugin to 8.7.3, which is required for Kotlin 2.4.x.

## 1.2.0

- Added an optional per-call `enrichment` closure (`RawEvent Function(RawEvent)`) to `track`, `screen`, `identify`, `group`, and `alias`, mirroring the per-call enrichment API of the sibling SDKs. The closure runs after platform context is stamped and before destinations; its return value is used verbatim.

## 1.1.1

- Fixed an issue where an event tracked immediately before `flush()` could be missed, because destination plugin execution was not awaited before `track()` resolved.

## 1.1.0

- Added session tracking via `SessionPlugin`, enriching events with a `session` context object and top-level `sessionId` and `sessionStart` fields for parity with the JS SDK.
- Added configurable `foregroundSessionTimeout` and `backgroundSessionTimeout` options on `Configuration` (default 30 minutes each); set both to `0` to disable session tracking.
- **Breaking change**: `Configuration.appStateStream` now accepts an `onData` callback so multiple SDK consumers (lifecycle events and session tracking) can share a single subscription. If you override this option, update from `appStateStream: () => ...` to `appStateStream: (onData) => ...` (for example, `appStateStream: (onData) => controller.stream.listen(onData)`).

## 1.0.5

- Fixed an issue where SDK-generated event timestamps could be sent without UTC normalization, which could shift event times on some devices.
- Updated SDK-generated `timestamp` and `sentAt` fields to be sent as UTC ISO-8601 timestamps.

## 1.0.4

- Fixed `TypeError: type 'Null' is not a subtype of type 'String'` crash in `DeepLinkData.fromJson` when `referringApplication` is null in the deep link event payload from Android
- Made `referringApplication` nullable to accurately represent cases where the referring app is unknown
- Added defensive error handling around deep link event processing

## 1.0.3

- Fixed nullable receiver issue for applicationInfo on Android API 33+

## 1.0.2

- Updated dependencies to latest versions
- Fixed flutter_fgbg API breaking change (FGBGEvents.stream → FGBGEvents.instance.stream)
- Code style modernization for flutter_lints 6.0

## 1.1.0

- Cleared out malformed files on error and reduced chance of files not writing completely if program exits prematurely
- Fixed podspec name
- Token added to device context
- Fixed route name on ScreenObserver
- Add flag to disable data storage

## 1.0.2

- Fixed an issue with EU Workspaces not respecting the proper apiHost

## 1.0.1

- Fix cocoapods

## 1.0.0

- iOS, Android, Web, and MacOS support
- Firebase, Adjust, and Appsflyer destination plugins
- adverising_id and IDFA enrichment plugins
- All event types supported (track, identify, screen, alias, group)
- Automatic Screen events
- Application life-cycle capture
- Customisable Flushing policies
- Customisable logging and error reporting
- Customisable HTTP (CDN) client
- Unit tested (although not all parts)
- Strongly typed, including User Traits and Context objects and plugin settings
- Fully asynchronous and concurrency safe state and persistence management
- Example app showing off usage of the SDK
