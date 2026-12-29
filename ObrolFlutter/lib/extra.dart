import 'dart:io';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';
import 'main.dart';

final _urls = <String, Future<String>>{};
Future<String> signed(String p) => _urls[p] ??= db.storage.from('media').createSignedUrl(p, 86400);
void snack(BuildContext c, Object t) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text('$t')));

class Avatar extends StatelessWidget {
  final String? path;
  final String name;
  final double r;
  const Avatar(this.path, this.name, {super.key, this.r = 24});
  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: path == null ? null : signed(path!),
        builder: (_, s) => CircleAvatar(radius: r,
            backgroundImage: s.hasData ? NetworkImage(s.data!) : null,
            child: s.hasData ? null : Text(name.isEmpty ? '?' : name[0].toUpperCase())),
      );
}

/// Buka foto/video di dalam aplikasi, dengan tombol simpan ke galeri.
class MediaPage extends StatefulWidget {
  final String path;
  final bool video;
  const MediaPage(this.path, {super.key, this.video = false});
  @override
  State<MediaPage> createState() => _MediaPageState();
}

class _MediaPageState extends State<MediaPage> {
  String? url;
  VideoPlayerController? v;

  @override
  void initState() {
    super.initState();
    open();
  }

  Future<void> open() async {
    final u = await signed(widget.path);
    if (!mounted) return;
    if (widget.video) {
      v = VideoPlayerController.networkUrl(Uri.parse(u));
      await v!.initialize();
      if (!mounted) return;
      v!.play();
    }
    setState(() => url = u);
  }

  Future<void> save() async {
    try {
      final bytes = await db.storage.from('media').download(widget.path);
      final f = File('${Directory.systemTemp.path}/obrol_${DateTime.now().millisecondsSinceEpoch}.${widget.video ? 'mp4' : 'jpg'}');
      await f.writeAsBytes(bytes);
      widget.video ? await Gal.putVideo(f.path) : await Gal.putImage(f.path);
      if (mounted) snack(context, 'Tersimpan di galeri');
    } catch (e) {
      if (mounted) snack(context, 'Gagal menyimpan: $e');
    }
  }

  @override
  void dispose() {
    v?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(actions: [IconButton(icon: const Icon(Icons.download), onPressed: save)]),
        body: Center(
          child: url == null
              ? const CircularProgressIndicator()
              : v == null
                  ? InteractiveViewer(child: Image.network(url!))
                  : GestureDetector(
                      onTap: () => v!.value.isPlaying ? v!.pause() : v!.play(),
                      child: AspectRatio(aspectRatio: v!.value.aspectRatio, child: VideoPlayer(v!))),
        ),
      );
}

/// Info profil orang (atau diri sendiri) dan info grup.
class InfoPage extends StatefulWidget {
  final String id;
  final bool group;
  const InfoPage(this.id, {super.key, this.group = false});
  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage> {
  Map<String, dynamic>? data;
  List<Map<String, dynamic>> members = [];
  String get me => db.auth.currentUser!.id;
  bool get mine => widget.id == me;

  @override
  void initState() {
    super.initState();
    run(() async {});
  }

  Future<void> run(Future<void> Function() job) async {
    try {
      await job();
      final d = await db.from(widget.group ? 'groups' : 'profiles').select().eq('id', widget.id).single();
      if (widget.group) {
        final m = await db.from('group_members').select().eq('group_id', widget.id);
        members = await db.from('profiles').select().inFilter('id', m.map((e) => e['user_id']).toList());
      }
      if (mounted) setState(() => data = d);
    } catch (e) {
      if (mounted) snack(context, e);
    }
  }

  Future<String?> ask(String title, [String initial = '']) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(context: context, builder: (d) => AlertDialog(
          title: Text(title),
          content: TextField(controller: c, autofocus: true),
          actions: [TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Simpan'))],
        ));
  }

  Future<void> photo() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 320, imageQuality: 80);
    if (f == null) return;
    await run(() async {
      final path = '$me/avatar/${DateTime.now().microsecondsSinceEpoch}';
      await db.storage.from('media').upload(path, File(f.path), fileOptions: const FileOptions(contentType: 'image/jpeg'));
      widget.group
          ? await db.rpc('update_group', params: {'gid': widget.id, 'gavatar': path})
          : await db.from('profiles').update({'avatar': path}).eq('id', me);
    });
  }

  Widget action(IconData i, String t, VoidCallback f) => ListTile(leading: Icon(i, color: green), title: Text(t), onTap: f);

  @override
  Widget build(BuildContext context) {
    final d = data;
    final name = '${d?[widget.group ? 'name' : 'username'] ?? ''}';
    return Scaffold(
      appBar: AppBar(title: Text(widget.group ? 'Info grup' : 'Info profil')),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              const SizedBox(height: 24),
              Center(child: GestureDetector(
                  onTap: d['avatar'] == null ? null : () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => MediaPage(d['avatar']))),
                  child: Avatar(d['avatar'], name, r: 64))),
              ListTile(title: Text(name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22))),
              if (!widget.group) ListTile(leading: const Icon(Icons.info_outline), title: Text('${d['bio'] ?? 'Belum ada info.'}')),
              if (mine || widget.group) action(Icons.camera_alt, 'Ganti foto', photo),
              if (mine)
                action(Icons.alternate_email, 'Ubah username', () async {
                  final u = await ask('Username', name);
                  if (u != null && context.mounted && await renameUser(context, u)) await run(() async {});
                }),
              if (mine)
                action(Icons.edit, 'Ubah info', () async {
                  final b = await ask('Info', '${d['bio'] ?? ''}');
                  if (b != null) await run(() async => db.from('profiles').update({'bio': b}).eq('id', me));
                }),
              if (!mine && !widget.group)
                action(Icons.person_add, 'Simpan kontak', () async {
                  final n = await ask('Nama kontak', name);
                  if (n == null || n.isEmpty) return;
                  await run(() async => db.from('contacts').upsert({'owner': me, 'contact_id': widget.id, 'name': n}));
                  if (context.mounted) snack(context, 'Kontak disimpan');
                }),
              if (widget.group) ...[
                action(Icons.person_add, 'Tambah anggota', () async {
                  final u = await ask('Username');
                  if (u != null && u.isNotEmpty) {
                    await run(() async => db.rpc('add_member', params: {'gid': widget.id, 'uname': u.toLowerCase()}));
                  }
                }),
                ListTile(title: Text('${members.length} anggota')),
                for (final m in members)
                  ListTile(leading: Avatar(m['avatar'], '${m['username']}'), title: Text('${m['username']}'),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => InfoPage('${m['id']}')))),
              ],
            ]),
    );
  }
}

/// Simpan username baru. Mengembalikan false kalau ditolak.
Future<bool> renameUser(BuildContext context, String name) async {
  final u = name.trim().toLowerCase();
  if (!RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(u)) {
    snack(context, 'Username 3-20 huruf, angka, atau _.');
    return false;
  }
  try {
    await db.from('profiles').update({'username': u}).eq('id', db.auth.currentUser!.id);
    await db.auth.updateUser(UserAttributes(data: {'username': u}));
    return true;
  } catch (e) {
    if (context.mounted) snack(context, 'Username sudah dipakai atau gagal disimpan.');
    return false;
  }
}
