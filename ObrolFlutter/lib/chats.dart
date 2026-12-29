import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'call.dart';
import 'main.dart';
import 'notify.dart';
import 'status.dart';

typedef Msg = Map<String, dynamic>;

/// 500 pesan terbaru milik pengguna (dibatasi RLS), ikut berubah secara realtime.
Stream<List<Msg>> inbox() => db.from('messages').stream(primaryKey: ['id']).order('id').limit(500);

String clock(Msg m) {
  final t = DateTime.parse(m['created_at']).toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

String label(Msg m) => switch (m['type']) {
      'text' => '${m['body']}',
      'image' => '📷 Foto',
      'video' => '🎥 Video',
      'audio' => '🎤 Suara',
      'sticker' => 'Stiker',
      'call' => '📞 Panggilan',
      _ => '📎 Berkas',
    };

class ChatList extends StatefulWidget {
  final String me;
  const ChatList({super.key, required this.me});
  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  late final stream = inbox();
  final names = <String, String>{};
  final asked = <String>{};

  StreamSubscription? watcher;
  Set<dynamic>? seen;

  @override
  void initState() {
    super.initState();
    Signal.listen(widget.me);
    watcher = inbox().listen((list) async {
      final old = seen;
      seen = {...?old, for (final m in list) m['id']};
      if (old == null) return;
      for (final m in list) {
        if (!old.contains(m['id']) && m['receiver'] == widget.me && m['group_id'] == null && m['sender'] != openPeer) {
          await loadNames([m['sender']]);
          notify(names[m['sender']] ?? 'Obrol', label(m));
        }
      }
    });
  }

  @override
  void dispose() {
    watcher?.cancel();
    Signal.stop();
    super.dispose();
  }

  Future<void> loadNames(Iterable<String> ids) async {
    final missing = ids.where(asked.add).toList();
    if (missing.isEmpty) return;
    final rows = await db.from('profiles').select().inFilter('id', missing);
    if (mounted) {
      setState(() {
        for (final r in rows) {
          names[r['id']] = r['username'];
        }
      });
    }
  }

  void open(String id, String name) => Navigator.push(context,
      MaterialPageRoute(builder: (_) => ChatPage(me: widget.me, peer: id, name: name)));

  Future<void> newChat() async {
    final c = TextEditingController();
    final u = await showDialog<String>(context: context, builder: (d) => AlertDialog(
          title: const Text('Chat baru'),
          content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(labelText: 'Username teman')),
          actions: [TextButton(onPressed: () => Navigator.pop(d, c.text.trim().toLowerCase()), child: const Text('Buka'))],
        ));
    if (u == null || u.isEmpty) return;
    final r = await db.from('profiles').select().eq('username', u).maybeSingle();
    if (!mounted) return;
    if (r == null || r['id'] == widget.me) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Username tidak ditemukan.')));
      return;
    }
    open(r['id'], r['username']);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Obrol'), actions: [
          IconButton(icon: const Icon(Icons.donut_large), onPressed: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => StatusPage(me: widget.me)))),
          IconButton(icon: const Icon(Icons.logout), onPressed: () => db.auth.signOut()),
        ]),
        floatingActionButton: FloatingActionButton(backgroundColor: green, onPressed: newChat,
            child: const Icon(Icons.chat, color: Colors.white)),
        body: StreamBuilder(
          stream: stream,
          builder: (_, s) {
            if (s.hasError) return Center(child: Text('${s.error}'));
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            final last = <String, Msg>{};
            final unread = <String, int>{};
            for (final m in s.data!.where((m) => m['group_id'] == null)) {
              final other = (m['sender'] == widget.me ? m['receiver'] : m['sender']) as String;
              last.putIfAbsent(other, () => m);
              if (m['receiver'] == widget.me && m['read_at'] == null) unread[other] = (unread[other] ?? 0) + 1;
            }
            loadNames(last.keys);
            return ListView(children: [
              for (final e in last.entries)
                ListTile(
                  leading: CircleAvatar(child: Text((names[e.key] ?? '?')[0].toUpperCase())),
                  title: Text(names[e.key] ?? '...'),
                  subtitle: Text(label(e.value), maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(clock(e.value)),
                    if (unread[e.key] != null) Badge(label: Text('${unread[e.key]}'), backgroundColor: green),
                  ]),
                  onTap: () => open(e.key, names[e.key] ?? '...'),
                ),
            ]);
          },
        ),
      );
}

class ChatPage extends StatefulWidget {
  final String me, peer, name;
  const ChatPage({super.key, required this.me, required this.peer, required this.name});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final stream = inbox();
  final input = TextEditingController();
  final urls = <String, Future<String>>{};
  bool marking = false, recording = false;
  final recorder = AudioRecorder();
  final player = AudioPlayer();

  @override
  void initState() {
    super.initState();
    openPeer = widget.peer;
  }

  @override
  void dispose() {
    openPeer = null;
    recorder.dispose();
    player.dispose();
    super.dispose();
  }

  Future<void> voice() async {
    if (!recording) {
      if (!await recorder.hasPermission()) return;
      await recorder.start(const RecordConfig(),
          path: '${Directory.systemTemp.path}/${DateTime.now().microsecondsSinceEpoch}.m4a');
      if (mounted) setState(() => recording = true);
      return;
    }
    final file = await recorder.stop();
    if (mounted) setState(() => recording = false);
    if (file != null) await sendFile(File(file), 'audio', 'audio/mp4');
  }

  Future<void> play(String path) async =>
      player.play(UrlSource(await db.storage.from('media').createSignedUrl(path, 3600)));

  void call(bool video) => Navigator.push(context, MaterialPageRoute(builder: (_) => CallPage(
      peer: widget.peer, peerName: widget.name, video: video,
      myName: '${db.auth.currentUser?.userMetadata?['username'] ?? 'Teman'}')));

  Future<void> markRead() async {
    if (marking) return;
    marking = true;
    try {
      await db.from('messages').update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('sender', widget.peer).eq('receiver', widget.me).isFilter('read_at', null);
    } finally {
      marking = false;
    }
  }

  Future<void> send(String type, String body) async {
    try {
      await db.from('messages').insert({'receiver': widget.peer, 'type': type, 'body': body});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal mengirim: $e')));
    }
  }

  void sendText() {
    final t = input.text.trim();
    if (t.isEmpty) return;
    input.clear();
    send('text', t);
  }

  Future<void> sendPhoto() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1280, imageQuality: 75);
    if (f == null) return;
    await sendFile(File(f.path), 'image', 'image/jpeg');
  }

  Future<void> sendFile(File file, String type, String mime) async {
    final path = '${widget.me}/${widget.peer}/${DateTime.now().microsecondsSinceEpoch}';
    try {
      await db.storage.from('media').upload(path, file, fileOptions: FileOptions(contentType: mime));
      await send(type, path);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal mengunggah: $e')));
    }
  }

  Widget bubble(Msg m) {
    final mine = m['sender'] == widget.me;
    final read = m['read_at'] != null;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        padding: const EdgeInsets.all(8),
        constraints: const BoxConstraints(maxWidth: 290),
        decoration: BoxDecoration(color: mine ? const Color(0xFFD9FDD3) : Colors.white,
            borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (m['type'] == 'image')
            FutureBuilder(
              future: urls[m['body']] ??= db.storage.from('media').createSignedUrl(m['body'], 3600),
              builder: (_, s) => s.hasData ? Image.network(s.data!) : const Text('📷 Foto'),
            )
          else if (m['type'] == 'audio')
            TextButton.icon(onPressed: () => play(m['body']), icon: const Icon(Icons.play_arrow), label: const Text('Pesan suara'))
          else
            Text(label(m), style: const TextStyle(color: Colors.black, fontSize: 16)),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text(clock(m), style: const TextStyle(color: Colors.black45, fontSize: 11)),
            if (mine) Icon(read ? Icons.done_all : Icons.check, size: 14, color: read ? Colors.blue : Colors.black45),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFEFE7DE),
        appBar: AppBar(title: Text(widget.name), actions: [
          IconButton(icon: const Icon(Icons.videocam), onPressed: () => call(true)),
          IconButton(icon: const Icon(Icons.call), onPressed: () => call(false)),
        ]),
        body: SafeArea(
          child: Column(children: [
            Expanded(child: StreamBuilder(stream: stream, builder: (_, s) {
              final list = (s.data ?? <Msg>[]).where((m) => m['group_id'] == null &&
                  ((m['sender'] == widget.peer && m['receiver'] == widget.me) ||
                   (m['sender'] == widget.me && m['receiver'] == widget.peer))).toList();
              if (list.any((m) => m['receiver'] == widget.me && m['read_at'] == null)) markRead();
              return ListView.builder(reverse: true, itemCount: list.length, itemBuilder: (_, i) => bubble(list[i]));
            })),
            Container(
              color: Colors.white,
              child: Row(children: [
                IconButton(icon: const Icon(Icons.photo, color: green), onPressed: sendPhoto),
                Expanded(child: TextField(controller: input, style: const TextStyle(color: Colors.black),
                    onSubmitted: (_) => sendText(),
                    decoration: const InputDecoration(hintText: 'Ketik pesan', border: InputBorder.none))),
                IconButton(icon: Icon(recording ? Icons.stop_circle : Icons.mic, color: recording ? Colors.red : green),
                    onPressed: voice),
                IconButton(icon: const Icon(Icons.send, color: green), onPressed: sendText),
              ]),
            ),
          ]),
        ),
      );
}
