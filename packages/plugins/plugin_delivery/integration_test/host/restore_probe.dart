import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hightouch_delivery/hightouch_delivery.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  void record(String value) => debugPrint('DELIVERY_RESTORE $value');

  HightouchDelivery.pushEvents.listen((event) async {
    if (event.kind != PushEventKind.tap) return;
    final route = event.customData['route']!;
    record(route);
    if (route == 'test-rich-push') await postRichPush();
  });
  // Give the native listener a channel round trip to drain the launch intent.
  await HightouchDelivery.userId;
  record('ready');
}

Future<void> postRichPush() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final served = server.first.then((request) async {
    request.response.headers.contentType = ContentType('image', 'png');
    request.response.add(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAEUlEQVR4nGMoX7UbK2IYWhIAbnp3ATrdRTQAAAAASUVORK5CYII='));
    await request.response.close();
  });
  try {
    await const MethodChannel('delivery_test/inject').invokeMethod<bool>(
        'fcm',
        jsonEncode({
          'messageId': 'release-media-$pid',
          'notificationTag': 'release-media-$pid',
          'attachmentUrl': 'http://127.0.0.1:${server.port}/image.png',
        }));
    await served.timeout(const Duration(seconds: 25));
  } finally {
    await server.close(force: true);
  }
}
