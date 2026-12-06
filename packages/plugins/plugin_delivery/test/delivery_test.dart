import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hightouch_delivery/hightouch_delivery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.hightouch.flutter/delivery');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('query preserves sort, location, expiry clock and future payload fields',
      () async {
    final now = DateTime.utc(2026, 12, 6);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'messages');
      expect(call.arguments, {
        'locationId': 'home',
        'variantSlug': 'blue',
        'limit': 2,
        'includeExpired': true,
        'sort': 'oldestFirst',
        'now': now.millisecondsSinceEpoch,
      });
      return [
        {
          'createdAt': 1250,
          'payload': jsonEncode({
            'messageId': 'm',
            'priority': 'unknown',
            'createdAt': 1.25,
            'variantSlug': 42,
            'content': [false, null],
            'futureKey': {'v': 2}
          })
        }
      ];
    });
    final message = (await HightouchDelivery.messages(
            query: MessageQuery(
                locationId: 'home',
                variantSlug: 'blue',
                limit: 2,
                includeExpired: true,
                sort: MessageSort.oldestFirst,
                now: now)))
        .single;
    expect(message.messageId, 'm');
    expect(message.priority, 'default');
    expect(message.variantSlug, isNull);
    expect(message.createdAt?.millisecondsSinceEpoch, 1250);
    expect(message.content, [false, null]);
    expect(message.raw['futureKey'], {'v': 2});
  });

  test('an out-of-range timestamp leaves the rest of the inbox readable',
      () async {
    messenger.setMockMethodCallHandler(
        channel,
        (_) async => [
              {
                'payload': '{"messageId":"old"}',
                'createdAt': -9223372036854775808
              },
              {'payload': '{"messageId":"valid"}', 'createdAt': -1},
            ]);
    final rows = await HightouchDelivery.messages();
    expect(rows.first.createdAt, isNull);
    expect(rows.last.createdAt?.millisecondsSinceEpoch, -1);
  });

  test('lookup misses stay null and sync failures reach the caller', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'sync') throw PlatformException(code: 'sync_failed');
      expect(call.method, 'message');
      return null;
    });
    expect(await HightouchDelivery.message('gone'), isNull);
    await expectLater(
        HightouchDelivery.syncMessages(), throwsA(isA<PlatformException>()));
  });

  test('login keeps nested traits and rejects blank identities', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'identify');
      expect(call.arguments['userId'], 'u');
      expect(jsonDecode(call.arguments['traits'] as String), {
        'info': [true, 1, null]
      });
      return null;
    });
    expect(() => HightouchDelivery.identify(' '), throwsArgumentError);
    await HightouchDelivery.identify('u', traits: {
      'info': [true, 1, null]
    });
  });
}
