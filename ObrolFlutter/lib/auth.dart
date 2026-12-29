import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config.dart';
import 'main.dart';

Future<void>? _googleReady;

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> with SingleTickerProviderStateMixin {
  final email = TextEditingController(), pass = TextEditingController();
  final user = TextEditingController(), code = TextEditingController();
  bool signup = false, verify = false, busy = false, hide = true;
  late final float = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat(reverse: true);

  @override
  void dispose() {
    float.dispose();
    super.dispose();
  }

  void toast(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> run(Future<void> Function() job) async {
    setState(() => busy = true);
    try {
      await job();
    } on AuthException catch (x) {
      if (x.message.toLowerCase().contains('not confirmed')) {
        verify = true;
      } else {
        toast(x.message.toLowerCase().contains('database error') ? 'Username sudah dipakai.' : x.message);
      }
    } on GoogleSignInException catch (x) {
      if (x.code != GoogleSignInExceptionCode.canceled) toast('Login Google gagal: ${x.description}');
    } catch (x) {
      toast('$x');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> google() => run(() async {
        if (googleWebClientId.isEmpty) return toast('Login Google belum diatur.');
        await (_googleReady ??= GoogleSignIn.instance.initialize(serverClientId: googleWebClientId));
        final account = await GoogleSignIn.instance.authenticate();
        await db.auth.signInWithIdToken(provider: OAuthProvider.google, idToken: account.authentication.idToken!);
      });

  Future<void> submit() => run(() async {
        final e = email.text.trim(), u = user.text.trim().toLowerCase();
        if (verify) {
          await db.auth.verifyOTP(email: e, token: code.text.trim(), type: OtpType.signup);
        } else if (signup) {
          if (!RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(u)) return toast('Username 3-20 huruf, angka, atau _.');
          final r = await db.auth.signUp(email: e, password: pass.text, data: {'username': u});
          if (r.session == null && mounted) setState(() => verify = true);
        } else {
          await db.auth.signInWithPassword(email: e, password: pass.text);
        }
      });

  Widget field(TextEditingController c, String label, IconData icon, {bool password = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          obscureText: password && hide,
          decoration: InputDecoration(
            labelText: label,
            prefixIcon: Icon(icon),
            filled: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
            suffixIcon: password
                ? IconButton(icon: Icon(hide ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setState(() => hide = !hide))
                : null,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft,
              end: Alignment.bottomRight, colors: [Color(0xFF00A884), Color(0xFF008069), Color(0xFF053B33)])),
          child: SafeArea(child: Center(child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              AnimatedBuilder(
                animation: float,
                builder: (_, child) => Transform.translate(
                    offset: Offset(0, Curves.easeInOut.transform(float.value) * -14), child: child),
                child: const CircleAvatar(radius: 48, backgroundColor: Colors.white,
                    child: Icon(Icons.chat_rounded, size: 52, color: green)),
              ),
              const SizedBox(height: 12),
              const Text('Obrol', style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold)),
              const SizedBox(height: 20),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 700),
                curve: Curves.easeOutBack,
                builder: (_, v, child) => Transform.translate(offset: Offset(0, (1 - v) * 80), child: child),
                child: Card(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 250),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (verify) field(code, 'Kode verifikasi dari email', Icons.pin) else ...[
                          if (signup) field(user, 'Username', Icons.alternate_email),
                          field(email, 'Email', Icons.email),
                          field(pass, 'Kata sandi', Icons.lock, password: true),
                        ],
                        FilledButton(
                            onPressed: busy ? null : submit,
                            child: busy
                                ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                : Text(verify ? 'Verifikasi' : signup ? 'Daftar' : 'Masuk')),
                        if (!verify)
                          OutlinedButton.icon(onPressed: busy ? null : google,
                              icon: const Icon(Icons.account_circle), label: const Text('Lanjutkan dengan Google')),
                        TextButton(
                            onPressed: () => setState(() {
                                  signup = !verify && !signup;
                                  verify = false;
                                }),
                            child: Text(verify ? 'Kembali' : signup ? 'Sudah punya akun? Masuk' : 'Buat akun baru')),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
          ))),
        ),
      );
}
