import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hightouch_delivery/hightouch_delivery.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'native registration, message sync, engagement, identity and consent',
      (tester) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 18749);
    addTearDown(server.close);
    final batches = <dynamic>[];
    final requests = <(String?, String?, String?)>[];
    var malformed = false;
    Completer<void>? aliceFetchStarted;
    final releaseAlice = Completer<void>();
    server.listen((request) async {
      request.response.persistentConnection = false;
      if (request.uri.path == '/v1/inapp/messages') {
        final user = request.headers.value('x-hightouch-user-id');
        requests.add((
          user,
          request.headers.value('x-hightouch-device-token'),
          request.headers.value('authorization')
        ));
        final started = aliceFetchStarted;
        if (user == 'alice' && started != null) {
          aliceFetchStarted = null;
          started.complete();
          await releaseAlice.future;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(malformed
            ? {'bad': true}
            : {
                'messages': user == 'alice'
                    ? [
                        {
                          'messageId': 'm1',
                          'locationId': 'home',
                          'variantSlug': 'blue',
                          'priority': 'low',
                          'createdAt': '2026-01-01T00:00:00Z',
                          'content': {
                            'nested': [true, 3]
                          },
                          'customValues': {'vip': true},
                          'messageContext': {'local_attribution': 'campaign-a'}
                        },
                        {
                          'messageId':
                              started == null ? 'm2' : 'late-alice-only',
                          'locationId': 'home',
                          'priority': 'high',
                          'createdAt': 1700000000
                        },
                      ]
                    : []
              }));
      } else if (request.uri.path.endsWith('/batch')) {
        final bytes = <int>[];
        try {
          await request.forEach(bytes.addAll);
        } on HttpException {
          // A canceled upload has no complete batch for the server to record.
          return;
        }
        if (bytes.isEmpty) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        final body = jsonDecode(utf8.decode(
            bytes.length > 1 && bytes[0] == 31 && bytes[1] == 139
                ? gzip.decode(bytes)
                : bytes));
        batches.addAll(body['batch'] as List);
        request.response.write('{}');
      } else {
        request.response.write('{}');
      }
      await request.response.close();
    });
    final changes = <Object?>[];
    final subscription =
        HightouchDelivery.messageChanges.cast<Object?>().listen(changes.add);
    addTearDown(subscription.cancel);
    expect(await HightouchDelivery.messagesEnabled, isTrue);
    await HightouchDelivery.setDataCollectionEnabled(true);
    await HightouchDelivery.logout();
    await HightouchDelivery.identify('alice', traits: {'tier': 'gold'});
    await HightouchDelivery.clearCachedMessages();
    final token = Platform.isIOS ? '0a0b001122' : 'Local:Case-Sensitive_FCM';
    await HightouchDelivery.registerToken(token);
    expect(await HightouchDelivery.userId, 'alice');
    expect(await HightouchDelivery.anonymousId, isNotEmpty);
    await HightouchDelivery.syncMessages(force: true);
    final aliceFetch = requests.lastWhere((entry) => entry.$1 == 'alice');
    expect(aliceFetch.$2, token);
    expect(aliceFetch.$3,
        'Basic ${base64Encode(utf8.encode('local-write-key:'))}');
    expect(await HightouchDelivery.messageCount(), 2);
    expect((await HightouchDelivery.messages()).map((m) => m.messageId),
        ['m2', 'm1']);
    final message = (await HightouchDelivery.messages(
            query: const MessageQuery(
                locationId: 'home', variantSlug: 'blue', limit: 1)))
        .single;
    expect(message.content, {
      'nested': [true, 3]
    });
    expect(message.customValues, {'vip': true});
    expect((await HightouchDelivery.message('m1'))?.createdAt?.isUtc, true);
    expect(
        (await HightouchDelivery.message('m2'))
            ?.createdAt
            ?.millisecondsSinceEpoch,
        1700000000000);
    await waitUntil(() => changes.isNotEmpty);
    final all = await HightouchDelivery.messages(
        query: const MessageQuery(limit: 1 << 40));
    expect(all.map((m) => m.messageId), ['m2', 'm1']);
    expect(
        await HightouchDelivery.messageCount(
            query: const MessageQuery(limit: -(1 << 40))),
        2);
    const limited = MessageQuery(locationId: 'home', limit: 1);
    expect(await HightouchDelivery.messageCount(query: limited),
        (await HightouchDelivery.messages(query: limited)).length);
    // Complete Alice's request after Bob signs in. Its rows belong to Alice.
    final started = aliceFetchStarted = Completer<void>();
    final outstanding = HightouchDelivery.syncMessages(force: true);
    late int beforeAliceResponse;
    try {
      await started.future.timeout(const Duration(seconds: 10));
      await HightouchDelivery.identify('bob');
      expect(await HightouchDelivery.messages(), isEmpty);
      beforeAliceResponse = changes.length;
    } finally {
      releaseAlice.complete();
    }
    expect(await outstanding, greaterThan(0));
    await waitUntil(() => changes.length > beforeAliceResponse);
    // Native change notifications cover all owners. The bridge signals a
    // reload without sending Alice's IDs to Bob's listener.
    expect(changes, everyElement(isNull));
    expect(await HightouchDelivery.message('m1'), isNull);
    expect(await HightouchDelivery.message('late-alice-only'), isNull);
    await HightouchDelivery.syncMessages(force: true);
    expect(await HightouchDelivery.messages(), isEmpty);
    await HightouchDelivery.identify('alice');
    await HightouchDelivery.syncMessages(force: true);
    expect(await HightouchDelivery.messageCount(), 2);
    await exercisePush(batches, requests);
    malformed = true;
    await expectLater(
        HightouchDelivery.syncMessages(force: true),
        throwsA(isA<PlatformException>()
            .having((e) => e.code, 'code', 'sync_failed')));
    expect(await HightouchDelivery.messageCount(), 2);
    malformed = false;
    await HightouchDelivery.trackImpression('m1');
    await HightouchDelivery.trackClick('m1', identifier: 'cta');
    await HightouchDelivery.trackDismissed('m1');
    await HightouchDelivery.syncMessages(force: true);
    expect(await HightouchDelivery.message('m1'), isNull);
    expect(await HightouchDelivery.deleteMessage('m2'), isTrue);
    expect(await HightouchDelivery.deleteMessage('m2'), isFalse);
    await HightouchDelivery.syncMessages(force: true);
    expect(await HightouchDelivery.messageCount(), 1);
    // A push received with no Dart listener must not replay under another account.
    await injectPush({
      'messageId': 'old-route',
      'isSilent': true,
      'customData': {'route': 'alice'}
    });
    await HightouchDelivery.identify('bob');
    await injectPush({
      'messageId': 'new-route',
      'isSilent': true,
      'customData': {'route': 'bob'}
    });
    final first = await HightouchDelivery.pushEvents.first
        .timeout(const Duration(seconds: 5));
    expect(first.customData, {'route': 'bob'});
    expect(await HightouchDelivery.message('m2'), isNull);
    if (Platform.isIOS) {
      await const MethodChannel('delivery_test/inject')
          .invokeMethod<void>('backgroundAndLogout', {
        'messageId': 'signout',
        'customData': {'route': 'signed-out-user'}
      });
      await injectPush({
        'messageId': 'post-logout',
        'customData': {'route': 'anonymous'}
      });
      final next = await HightouchDelivery.pushEvents.first
          .timeout(const Duration(seconds: 5));
      expect(next.customData, {'route': 'anonymous'});
    }

    await HightouchDelivery.identify('alice');
    await HightouchDelivery.syncMessages(force: true);
    expect(await HightouchDelivery.clearCachedMessages(), 1);
    await HightouchDelivery.identify('bob');
    expect(await HightouchDelivery.messageCount(), 0);
    // Identify starts a native sync. Finish that work before measuring whether
    // a new sync with collection disabled makes a gateway request.
    await HightouchDelivery.syncMessages(force: true);
    await HightouchDelivery.setDataCollectionEnabled(false);
    expect(await HightouchDelivery.isDataCollectionEnabled, isFalse);
    final before = requests.length;
    expect(await HightouchDelivery.syncMessages(force: true), 0);
    expect(requests.length, before);
    await HightouchDelivery.wipeData();
    expect(await HightouchDelivery.userId, isNull);
    if (Platform.isIOS) {
      await HightouchDelivery.resetBadge();
    }
    await waitUntil(() => batches
        .any((e) => e['properties']?['provider_event_type'] == 'deleted'));
    final tokens = batches.where((e) =>
        e['event'] == 'CEP Push Token Events' &&
        e['properties']['token'] == token);
    expect(tokens.map((e) => e['properties']['provider_event_type']),
        containsAll(['registered', 'disabled', 'deleted']));
    final attributed = batches
        .map((e) => e['properties'])
        .whereType<Map>()
        .where((p) => p['local_attribution'] == 'campaign-a')
        .toList();
    expect(attributed.map((p) => p['provider_event_type']),
        containsAll(['displayed', 'clicked', 'dismissed']));
    expect(
        attributed.firstWhere(
                (p) => p['provider_event_type'] == 'clicked')['action']
            ['identifier'],
        'cta');
  });
}

Future<void> waitUntil(FutureOr<bool> Function() condition) async {
  final timer = Stopwatch()..start();
  while (!await condition()) {
    if (timer.elapsed >= const Duration(seconds: 25)) {
      fail('Timed out waiting for the native delivery callback');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<void> exercisePush(List<dynamic> batches, List<Object?> requests) async {
  const inject = MethodChannel('delivery_test/inject');
  final events = <PushEvent>[];
  final subscription = HightouchDelivery.pushEvents.listen(events.add);
  try {
    if (Platform.isIOS) {
      debugPrint('Requesting fixture notification authorization');
      expect(
          await inject.invokeMethod<bool>(
              'authorize', const bool.fromEnvironment('TAP_IOS')),
          true);
      debugPrint('LOCAL_IOS_PUSH visible');
      await waitUntil(() async =>
          await inject.invokeMethod<String>('foregroundTitle') ==
          'Local offer');
      if (const bool.fromEnvironment('TAP_IOS')) {
        debugPrint('Tap the Local offer notification in Notification Center');
        await waitUntil(() => events.any((e) =>
            e.kind == PushEventKind.tap && e.customData['route'] == 'shop'));
        await waitUntil(() => events.any((e) =>
            e.kind == PushEventKind.customAction &&
            e.actionType == 'viewOffer' &&
            e.actionData == 'offer-7'));
        await waitUntil(() => batches
            .any((e) => e['properties']?['provider_event_type'] == 'opened'));
      }
    } else {
      debugPrint('LOCAL_ANDROID_GRANT');
      await waitUntil(() async =>
          await inject.invokeMethod<bool>('notificationsEnabled') == true);
    }
    await injectPush({
      'messageId': 'silent-1',
      'isSilent': true,
      'customData': {'route': 'inbox'}
    });
    await waitUntil(() => events.any((e) =>
        e.kind == PushEventKind.silent && e.customData['route'] == 'inbox'));
    final before = requests.length;
    await injectPush({
      'messageId': 'ghost-1',
      'command': {'verb': 'syncMessages'}
    });
    await waitUntil(() =>
        requests.length > before &&
        batches.any((e) =>
            e['properties']?['provider_event_type'] == 'delivered' &&
            e['properties']?['sync_reason'] == 'syncMessages'));
    if (Platform.isAndroid) {
      await injectPush({
        'messageId': 'tap-1',
        'defaultAction': {'type': 'viewOffer', 'data': 'offer-7'},
        'customData': {'route': 'shop'}
      });
      await inject.invokeMethod<void>('tap');
      await waitUntil(() => events.any((e) =>
          e.kind == PushEventKind.customAction &&
          e.actionType == 'viewOffer' &&
          e.actionData == 'offer-7' &&
          e.customData['route'] == 'shop'));
      await waitUntil(() => events.any((e) =>
          e.kind == PushEventKind.tap && e.customData['route'] == 'shop'));
      await waitUntil(() => batches
          .any((e) => e['properties']?['provider_event_type'] == 'opened'));
      await injectPush({
        'messageId': 'button-1',
        'actionButtons': [
          {
            'identifier': 'save',
            'title': 'Save',
            'openApp': false,
            'action': {'type': 'saveOffer', 'data': 'offer-7'}
          }
        ],
        'customData': {'route': 'wishlist'}
      });
      await inject.invokeMethod<void>('tap', 'Save');
      await waitUntil(() => events.any((e) =>
          e.kind == PushEventKind.customAction &&
          e.buttonIdentifier == 'save' &&
          e.actionType == 'saveOffer' &&
          e.actionData == 'offer-7' &&
          e.customData['route'] == 'wishlist'));
      await waitUntil(() => batches.any((e) =>
          e['properties']?['provider_event_type'] == 'opened' &&
          e['properties']?['message_id'] == 'button-1' &&
          e['properties']?['action']?['identifier'] == 'save'));
    }
  } finally {
    await subscription.cancel();
  }
}

Future<void> injectPush(Map<String, Object?> payload) async {
  const channel = MethodChannel('delivery_test/inject');
  final handled = Platform.isIOS
      ? await channel.invokeMethod<bool>('background', payload)
      : await channel.invokeMethod<bool>('fcm', jsonEncode(payload));
  expect(handled, isTrue);
}
