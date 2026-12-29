import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';
import 'main.dart';

class StatusPage extends StatefulWidget {
  final String me;
  const StatusPage({super.key, required this.me});
  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage> {
  List<Map<String, dynamic>> items = [];
  Map<String, String> names = {};

  @override
  void initState() {
    super.initState();
    load();
  }

  void toast(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> load() async {
    try {
      final since = DateTime.now().toUtc().subtract(const Duration(hours: 24)).toIso8601String();
      final rows = await db.from('stories').select().gt('created_at', since).order('id');
      final people = await db.from('profiles').select().inFilter('id', rows.map((r) => r['user_id']).toSet().toList());
      if (mounted) {
        setState(() {
          items = rows;
          names = {for (final p in people) '${p['id']}': '${p['username']}'};
        });
      }
    } catch (e) {
      toast('Gagal memuat status: $e');
    }
  }

  Future<void> add(bool video, ImageSource source) async {
    final picker = ImagePicker();
    final f = video
        ? await picker.pickVideo(source: source)
        : await picker.pickImage(source: source, maxWidth: 1280, imageQuality: 75);
    if (f == null || !mounted) return;
    final c = TextEditingController();
    final caption = await showDialog<String>(context: context, builder: (d) => AlertDialog(
          title: const Text('Keterangan'),
          content: TextField(controller: c),
          actions: [TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Kirim'))],
        ));
    if (caption == null) return;
    toast('Mengunggah...');
    try {
      final path = '${widget.me}/story/${DateTime.now().microsecondsSinceEpoch}';
      await db.storage.from('media').upload(path, File(f.path),
          fileOptions: FileOptions(contentType: video ? 'video/mp4' : 'image/jpeg'));
      await db.from('stories').insert({'path': path, 'type': video ? 'video' : 'image', 'caption': caption});
      await load();
    } catch (e) {
      toast('Gagal: $e');
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          TextButton.icon(onPressed: () => add(false, ImageSource.camera), icon: const Icon(Icons.camera_alt), label: const Text('Kamera')),
          TextButton.icon(onPressed: () => add(false, ImageSource.gallery), icon: const Icon(Icons.photo), label: const Text('Foto')),
          TextButton.icon(onPressed: () => add(true, ImageSource.gallery), icon: const Icon(Icons.videocam), label: const Text('Video')),
        ]),
        Expanded(child: RefreshIndicator(
          onRefresh: load,
          child: ListView(children: [
            for (final s in items.reversed)
              ListTile(
                leading: Icon(s['type'] == 'video' ? Icons.play_circle : Icons.image, color: green, size: 40),
                title: Text(s['user_id'] == widget.me ? 'Status saya' : names[s['user_id']] ?? '...'),
                subtitle: Text('${s['caption'] ?? ''}'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StoryView(story: s))),
              ),
          ]),
        )),
      ]);
}

class StoryView extends StatefulWidget {
  final Map<String, dynamic> story;
  const StoryView({super.key, required this.story});
  @override
  State<StoryView> createState() => _StoryViewState();
}

class _StoryViewState extends State<StoryView> {
  String? url;
  VideoPlayerController? video;

  @override
  void initState() {
    super.initState();
    open();
  }

  Future<void> open() async {
    final u = await db.storage.from('media').createSignedUrl(widget.story['path'], 3600);
    if (!mounted) return;
    if (widget.story['type'] == 'video') {
      video = VideoPlayerController.networkUrl(Uri.parse(u));
      await video!.initialize();
      if (!mounted) return;
      video!.play();
    }
    setState(() => url = u);
  }

  @override
  void dispose() {
    video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: Text('${widget.story['caption'] ?? ''}')),
        body: Center(
          child: url == null
              ? const CircularProgressIndicator()
              : video != null
                  ? AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!))
                  : Image.network(url!),
        ),
      );
}
