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
import 'presence.dart';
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

class _ChatListState extends State<ChatList> with WidgetsBindingObserver {
  late final stream = inbox();
  final names = <String, String>{};
  final groups = <String, String>{};
  final asked = <String>{};
  StreamSubscription? watcher;
  Set<dynamic>? seen;
  Timer? heartbeat;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Signal.listen(widget.me);
    Hadir.start(widget.me);
    heartbeat = Timer.periodic(const Duration(minutes: 1), (_) => db.rpc('touch_seen').then((_) {}, onError: (_) {}));
    loadGroups();
    watcher = inbox().listen((list) async {
      final old = seen;
      seen = {...?old, for (final m in list) m['id']};
      if (old == null) return;
      for (final m in list) {
        if (old.contains(m['id']) || m['sender'] == widget.me) continue;
        if (m['group_id'] != null && !groups.containsKey('${m['group_id']}')) await loadGroups();
        final id = chatId(m);
        if (id == openPeer) continue;
        await loadNames(['${m['sender']}']);
        notify(groups[id] ?? names[id] ?? 'Obrol', label(m));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) => Hadir.visible(s == AppLifecycleState.resumed);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    heartbeat?.cancel();
    watcher?.cancel();
    Hadir.stop();
    Signal.stop();
    super.dispose();
  }

  String chatId(Msg m) => '${m['group_id'] ?? (m['sender'] == widget.me ? m['receiver'] : m['sender'])}';

  Future<void> loadGroups() async {
    final rows = await db.from('groups').select();
    if (!mounted) return;
    setState(() {
      for (final g in rows) {
        groups['${g['id']}'] = '${g['name']}';
      }
    });
    Hadir.groups = groups.keys.toSet();
  }

  Future<void> loadNames(Iterable<String> ids) async {
    final missing = ids.where(asked.add).toList();
    if (missing.isEmpty) return;
    final rows = await db.from('profiles').select().inFilter('id', missing);
    if (mounted) {
      setState(() {
        for (final r in rows) {
          names['${r['id']}'] = '${r['username']}';
        }
      });
    }
  }

  void open(String id, String name) => Navigator.push(context, MaterialPageRoute(builder: (_) =>
      ChatPage(me: widget.me, peer: id, name: name, group: groups.containsKey(id), names: names)));

  Future<String?> ask(String title, String hint) {
    final c = TextEditingController();
    return showDialog<String>(context: context, builder: (d) => AlertDialog(
          title: Text(title),
          content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint)),
          actions: [TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('OK'))],
        ));
  }

  void toast(Object t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$t')));
  }

  Future<void> newChat() async {
    final u = (await ask('Chat baru', 'Username teman'))?.toLowerCase();
    if (u == null || u.isEmpty) return;
    final r = await db.from('profiles').select().eq('username', u).maybeSingle();
    if (r == null || r['id'] == widget.me) return toast('Username tidak ditemukan.');
    names['${r['id']}'] = '${r['username']}';
    if (mounted) open('${r['id']}', '${r['username']}');
  }

  Future<void> newGroup() async {
    final gname = await ask('Grup baru', 'Nama grup');
    if (gname == null || gname.isEmpty || !mounted) return;
    final members = await ask('Anggota', 'username1, username2');
    if (members == null || members.isEmpty) return;
    try {
      final id = await db.rpc('create_group', params: {
        'gname': gname,
        'unames': members.toLowerCase().split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
      });
      await loadGroups();
      if (mounted) open('$id', gname);
    } catch (e) {
      toast('Gagal membuat grup: $e');
    }
  }

  Widget chats(List<Msg> all) {
    final last = <String, Msg>{};
    final unread = <String, int>{};
    for (final m in all) {
      final id = chatId(m);
      last.putIfAbsent(id, () => m);
      if (m['receiver'] == widget.me && m['read_at'] == null) unread[id] = (unread[id] ?? 0) + 1;
    }
    loadNames(last.entries.where((e) => e.value['group_id'] == null).map((e) => e.key));
    final ids = [...last.keys, ...groups.keys.where((g) => !last.containsKey(g))];
    return ListenableBuilder(
      listenable: Listenable.merge([Hadir.online, Hadir.typing]),
      builder: (_, __) => ListView(children: [
        for (final id in ids)
          ListTile(
            leading: Badge(
              isLabelVisible: Hadir.online.value.contains(id), backgroundColor: Colors.green, smallSize: 12,
              child: CircleAvatar(radius: 24, child: groups.containsKey(id)
                  ? const Icon(Icons.group) : Text((names[id] ?? '?')[0].toUpperCase())),
            ),
            title: Text(groups[id] ?? names[id] ?? '...'),
            subtitle: Hadir.typing.value[id] != null
                ? Text(Hadir.typing.value[id]!, style: const TextStyle(color: green, fontStyle: FontStyle.italic))
                : Text(last[id] == null ? 'Grup baru' : label(last[id]!), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (last[id] != null) Text(clock(last[id]!)),
              if (unread[id] != null) Badge(label: Text('${unread[id]}'), backgroundColor: green),
            ]),
            onTap: () => open(id, groups[id] ?? names[id] ?? '...'),
          ),
      ]),
    );
  }

  void call(String id, bool video) => Navigator.push(context, MaterialPageRoute(builder: (_) => CallPage(
      peer: id, peerName: names[id] ?? '...', video: video,
      myName: '${db.auth.currentUser?.userMetadata?['username'] ?? 'Teman'}')));

  Widget calls() => ListView(children: [
        for (final e in names.entries.where((e) => e.key != widget.me))
          ListTile(
            leading: CircleAvatar(child: Text(e.value[0].toUpperCase())),
            title: Text(e.value),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(icon: const Icon(Icons.call, color: green), onPressed: () => call(e.key, false)),
              IconButton(icon: const Icon(Icons.videocam, color: green), onPressed: () => call(e.key, true)),
            ]),
          ),
      ]);

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Obrol'),
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) => v == 'grup' ? newGroup() : db.auth.signOut(),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'grup', child: Text('Grup baru')),
                  PopupMenuItem(value: 'keluar', child: Text('Keluar')),
                ],
              ),
            ],
            bottom: const TabBar(
              labelColor: Colors.white, unselectedLabelColor: Colors.white70, indicatorColor: Colors.white,
              tabs: [Tab(text: 'Chat'), Tab(text: 'Status'), Tab(text: 'Panggilan')],
            ),
          ),
          floatingActionButton: FloatingActionButton(backgroundColor: green, onPressed: newChat,
              child: const Icon(Icons.chat, color: Colors.white)),
          body: TabBarView(children: [
            StreamBuilder(stream: stream, builder: (_, s) {
              if (s.hasError) return Center(child: Text('${s.error}'));
              return s.hasData ? chats(s.data!) : const Center(child: CircularProgressIndicator());
            }),
            StatusPage(me: widget.me),
            calls(),
          ]),
        ),
      );
}

class ChatPage extends StatefulWidget {
  final String me, peer, name;
  final bool group;
  final Map<String, String> names;
  const ChatPage({super.key, required this.me, required this.peer, required this.name, this.group = false, this.names = const {}});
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
    if (!widget.group) loadSeen();
  }

  @override
  void dispose() {
    openPeer = null;
    recorder.dispose();
    player.dispose();
    super.dispose();
  }

  String lastSeen = '';

  Future<void> loadSeen() async {
    final r = await db.from('last_seen').select().eq('user_id', widget.peer).maybeSingle();
    if (r == null || !mounted) return;
    final t = DateTime.parse(r['seen_at']).toLocal();
    setState(() => lastSeen = 'terakhir dilihat ${t.day}/${t.month} ${clock({'created_at': r['seen_at']})}');
  }

  Widget header() => ListenableBuilder(
        listenable: Listenable.merge([Hadir.online, Hadir.typing]),
        builder: (_, __) {
          final sub = Hadir.typing.value[widget.peer] ??
              (widget.group ? '' : Hadir.online.value.contains(widget.peer) ? 'online' : lastSeen);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.name),
            if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 12)),
          ]);
        },
      );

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
    if (marking || widget.group) return;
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
      await db.from('messages').insert({widget.group ? 'group_id' : 'receiver': widget.peer, 'type': type, 'body': body});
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

  Future<void> sendPhoto(ImageSource source) async {
    final f = await ImagePicker().pickImage(source: source, maxWidth: 1280, imageQuality: 75);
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
          if (widget.group && !mine)
            Text(widget.names['${m['sender']}'] ?? '?', style: const TextStyle(color: green, fontWeight: FontWeight.bold)),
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
            if (mine && !widget.group) Icon(read ? Icons.done_all : Icons.check, size: 14, color: read ? Colors.blue : Colors.black45),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFEFE7DE),
        appBar: AppBar(title: header(), actions: widget.group ? null : [
          IconButton(icon: const Icon(Icons.videocam), onPressed: () => call(true)),
          IconButton(icon: const Icon(Icons.call), onPressed: () => call(false)),
        ]),
        body: SafeArea(
          child: Column(children: [
            Expanded(child: StreamBuilder(stream: stream, builder: (_, s) {
              final list = (s.data ?? <Msg>[]).where((m) => widget.group
                  ? '${m['group_id']}' == widget.peer
                  : m['group_id'] == null && ((m['sender'] == widget.peer && m['receiver'] == widget.me) ||
                      (m['sender'] == widget.me && m['receiver'] == widget.peer))).toList();
              if (list.any((m) => m['receiver'] == widget.me && m['read_at'] == null)) markRead();
              return ListView.builder(reverse: true, itemCount: list.length, itemBuilder: (_, i) => bubble(list[i]));
            })),
            Container(
              color: Colors.white,
              child: Row(children: [
                IconButton(icon: const Icon(Icons.photo, color: green), onPressed: () => sendPhoto(ImageSource.gallery)),
                IconButton(icon: const Icon(Icons.camera_alt, color: green), onPressed: () => sendPhoto(ImageSource.camera)),
                Expanded(child: TextField(controller: input, style: const TextStyle(color: Colors.black),
                    onSubmitted: (_) => sendText(), onChanged: (_) => Hadir.type(widget.peer, widget.group),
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
