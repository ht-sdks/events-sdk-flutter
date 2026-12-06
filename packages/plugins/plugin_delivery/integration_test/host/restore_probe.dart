import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:hightouch_delivery/hightouch_delivery.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  final log = File('${Directory.systemTemp.path}/delivery-restore.log');
  log.writeAsStringSync('');
  void record(String value) => log.writeAsStringSync('$pid $value\n',
      mode: FileMode.append, flush: true);

  HightouchDelivery.pushEvents.listen((event) {
    if (event.kind == PushEventKind.tap) record(event.customData['route']!);
  });
  // Give the native listener a channel round trip to drain the launch intent.
  await HightouchDelivery.userId;
  record('ready');
}
