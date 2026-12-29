import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'main.dart';

/// Push lewat FCM. Saat aplikasi ditutup, Android sendiri yang menampilkan notifikasinya.
class Push {
  static bool on = false;
  static String? _endpoint;

  static Future<void> start(String me) async {
    try {
      await Firebase.initializeApp(); // membaca res/values/firebase.xml
      final fcm = FirebaseMessaging.instance;
      await fcm.requestPermission();
      Future<void> save(String token) async {
        _endpoint = 'fcm:$token';
        // tanpa "v": server mengirim notifikasi yang langsung ditampilkan sistem
        await db.from('push_subs').upsert({'endpoint': _endpoint, 'owner': me, 'sub': {'fcm': token}});
        on = true;
      }

      final token = await fcm.getToken();
      if (token != null) await save(token);
      fcm.onTokenRefresh.listen(save);
    } catch (e) {
      debugPrint('push: $e');
    }
  }

  static Future<void> send(dynamic messageId) async {
    try {
      await db.functions.invoke('push', body: {'id': messageId});
    } catch (e) {
      debugPrint('push: $e');
    }
  }

  static Future<void> stop() async {
    on = false;
    if (_endpoint != null) await db.from('push_subs').delete().eq('endpoint', _endpoint!);
  }
}
