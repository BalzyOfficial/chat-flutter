import 'package:flutter_local_notifications/flutter_local_notifications.dart';

final _n = FlutterLocalNotificationsPlugin();
String? openPeer;

Future<void> initNotify() async {
  await _n.initialize(const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  await _n.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
}

Future<void> notify(String title, String body) => _n.show(title.hashCode & 0x7fffffff, title, body,
    const NotificationDetails(android: AndroidNotificationDetails('pesan', 'Pesan',
        importance: Importance.max, priority: Priority.high)));
