import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart';

class Hadir {
  static final online = ValueNotifier<Set<String>>({});
  static final typing = ValueNotifier<Map<String, String>>({}); // id chat -> teks
  static RealtimeChannel? _ch;
  static final _timers = <String, Timer>{};
  static DateTime _last = DateTime(0);
  static String _me = '';
  static Set<String> groups = {};

  static void start(String me) {
    _me = me;
    final ch = _ch = db.channel('flutter_hadir');
    ch.onPresenceSync((_) {
      online.value = {for (final s in ch.presenceState()) for (final p in s.presences) '${p.payload['id']}'};
    }).onBroadcast(event: 'typing', callback: (p) {
      final gid = p['gid'];
      if (p['from'] == _me || (gid == null ? p['to'] != _me : !groups.contains(gid))) return;
      final key = '${gid ?? p['from']}';
      typing.value = {...typing.value, key: gid == null ? 'mengetik...' : '${p['name']} mengetik...'};
      _timers[key]?.cancel();
      _timers[key] = Timer(const Duration(seconds: 3), () => typing.value = {...typing.value}..remove(key));
    }).subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed) visible(true);
    });
  }

  static Future<void> visible(bool on) async {
    try {
      on ? await _ch?.track({'id': _me}) : await _ch?.untrack();
      await db.rpc('touch_seen');
    } catch (e) {
      debugPrint('presence: $e');
    }
  }

  static void type(String chat, bool isGroup) {
    if (DateTime.now().difference(_last).inSeconds < 2) return;
    _last = DateTime.now();
    _ch?.sendBroadcastMessage(event: 'typing', payload: {
      'from': _me, 'name': db.auth.currentUser?.userMetadata?['username'],
      if (isGroup) 'gid': chat else 'to': chat,
    });
  }

  static void stop() {
    if (_ch != null) db.removeChannel(_ch!);
  }
}
