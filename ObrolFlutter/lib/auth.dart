import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final email = TextEditingController(), pass = TextEditingController();
  final user = TextEditingController(), code = TextEditingController();
  bool signup = false, verify = false, busy = false;

  void toast(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> submit() async {
    final e = email.text.trim(), u = user.text.trim().toLowerCase();
    if (!verify && signup && !RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(u)) {
      return toast('Username 3-20 huruf, angka, atau _.');
    }
    setState(() => busy = true);
    try {
      if (verify) {
        await db.auth.verifyOTP(email: e, token: code.text.trim(), type: OtpType.signup);
      } else if (signup) {
        final r = await db.auth.signUp(email: e, password: pass.text, data: {'username': u});
        if (r.session == null && mounted) setState(() => verify = true);
      } else {
        await db.auth.signInWithPassword(email: e, password: pass.text);
      }
    } on AuthException catch (x) {
      if (!mounted) return;
      if (x.message.toLowerCase().contains('not confirmed')) {
        setState(() => verify = true);
      } else {
        toast(x.message.toLowerCase().contains('database error') ? 'Username sudah dipakai.' : x.message);
      }
    } catch (x) {
      if (mounted) toast('$x');
    }
    if (mounted) setState(() => busy = false);
  }

  Widget field(TextEditingController c, String label, {bool hide = false}) =>
      TextField(controller: c, obscureText: hide, decoration: InputDecoration(labelText: label));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Obrol')),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          if (verify) field(code, 'Kode verifikasi dari email') else ...[
            if (signup) field(user, 'Username'),
            field(email, 'Email'),
            field(pass, 'Kata sandi', hide: true),
          ],
          const SizedBox(height: 24),
          FilledButton(onPressed: busy ? null : submit,
              child: Text(verify ? 'Verifikasi' : signup ? 'Daftar' : 'Masuk')),
          TextButton(
              onPressed: () => setState(() {
                    signup = !verify && !signup;
                    verify = false;
                  }),
              child: Text(verify ? 'Kembali' : signup ? 'Sudah punya akun? Masuk' : 'Buat akun baru')),
        ]),
      );
}
