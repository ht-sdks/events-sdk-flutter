import 'package:flutter/widgets.dart';
import 'package:hightouch_delivery/hightouch_delivery.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  void record(String value) => debugPrint('DELIVERY_RESTORE $value');

  HightouchDelivery.pushEvents.listen((event) {
    if (event.kind == PushEventKind.tap) record(event.customData['route']!);
  });
  // Give the native listener a channel round trip to drain the launch intent.
  await HightouchDelivery.userId;
  record('ready');
}
