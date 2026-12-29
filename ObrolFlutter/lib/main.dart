import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth.dart';
import 'chats.dart';
import 'config.dart';
import 'notify.dart';

final nav = GlobalKey<NavigatorState>();

const green = Color(0xFF008069);
SupabaseClient get db => Supabase.instance.client;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, anonKey: supabaseKey);
  await initNotify();
  runApp(MaterialApp(
    title: 'Obrol',
    navigatorKey: nav,
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: green,
        appBarTheme: const AppBarTheme(backgroundColor: green, foregroundColor: Colors.white)),
    home: StreamBuilder(
      stream: db.auth.onAuthStateChange,
      builder: (_, __) {
        final s = db.auth.currentSession;
        return s == null ? const AuthPage() : ChatList(key: ValueKey(s.user.id), me: s.user.id);
      },
    ),
  ));
}
