import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart';
import 'notify.dart';

/// Sinyal WebRTC lewat Supabase Realtime Broadcast.
class Signal {
  static final events = StreamController<(String, Map<String, dynamic>)>.broadcast();
  static RealtimeChannel? _inbox;
  static String me = '';
  static bool busy = false;

  static void listen(String uid) {
    me = uid;
    var ch = Supabase.instance.client.channel('u_$uid');
    for (final e in ['offer', 'answer', 'end']) {
      ch = ch.onBroadcast(event: e, callback: (p) {
        if (e == 'offer') {
          if (busy) {
            send(p['from'], 'end', {'id': p['id']});
            return;
          }
          notify('${p['name']}', 'Panggilan masuk');
          nav.currentState?.push(MaterialPageRoute(
              builder: (_) => CallPage(peer: p['from'], peerName: p['name'],
                  myName: '', video: p['video'], offer: p)));
        }
        events.add((e, p));
      });
    }
    _inbox = ch..subscribe();
  }

  static void stop() {
    if (_inbox != null) Supabase.instance.client.removeChannel(_inbox!);
  }

  static Future<void> send(String to, String event, Map<String, dynamic> data) async {
    final sb = Supabase.instance.client;
    final ch = sb.channel('u_$to');
    final ready = Completer<void>();
    ch.subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed && !ready.isCompleted) ready.complete();
    });
    try {
      await ready.future.timeout(const Duration(seconds: 10));
      await ch.sendBroadcastMessage(event: event, payload: data);
    } finally {
      await sb.removeChannel(ch);
    }
  }
}

class CallPage extends StatefulWidget {
  final String peer, peerName, myName;
  final String? me;
  final bool video;
  final Map<String, dynamic>? offer;
  const CallPage({super.key, required this.peer, required this.peerName, required this.myName,
      required this.video, this.offer, this.me});
  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  final local = RTCVideoRenderer(), remote = RTCVideoRenderer();
  late final String id = widget.offer?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString();
  RTCPeerConnection? pc;
  MediaStream? media;
  StreamSubscription? sub;
  Timer? timer;
  int seconds = 0;
  late String status = widget.offer == null ? 'Memanggil...' : 'Panggilan masuk';
  bool accepted = false, ready = false, closed = false, muted = false, camera = true;
  late bool speaker = widget.video;

  @override
  void initState() {
    super.initState();
    Signal.busy = true;
    sub = Signal.events.stream.listen((e) async {
      final (type, p) = e;
      if (p['id'] != id) return;
      if (type == 'end') close(notify: false);
      if (type == 'answer') await pc?.setRemoteDescription(RTCSessionDescription(p['sdp'], 'answer'));
    });
    init();
  }

  Future<void> init() async {
    await local.initialize();
    await remote.initialize();
    if (!mounted) return;
    setState(() => ready = true);
    if (widget.offer == null) await start();
  }

  Future<void> start() async {
    setState(() {
      accepted = true;
      if (widget.offer != null) status = 'Menyambungkan...';
    });
    try {
      media = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': widget.video});
      local.srcObject = media;
      await Helper.setSpeakerphoneOn(speaker);
      const turn = String.fromEnvironment('TURN_URL');
      pc = await createPeerConnection({
        'sdpSemantics': 'unified-plan',
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          if (turn.isNotEmpty)
            {'urls': turn, 'username': const String.fromEnvironment('TURN_USER'),
             'credential': const String.fromEnvironment('TURN_PASS')},
        ],
      });
      final gathered = Completer<void>();
      pc!.onIceGatheringState = (s) {
        if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !gathered.isCompleted) gathered.complete();
      };
      pc!.onTrack = (e) {
        if (mounted) setState(() => remote.srcObject = e.streams.first);
      };
      pc!.onConnectionState = (s) {
        if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected && timer == null && mounted) {
          timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => seconds++));
        }
      };
      for (final t in media!.getTracks()) {
        await pc!.addTrack(t, media!);
      }
      final offer = widget.offer;
      if (offer != null) await pc!.setRemoteDescription(RTCSessionDescription(offer['sdp'], 'offer'));
      await pc!.setLocalDescription(offer == null ? await pc!.createOffer() : await pc!.createAnswer());
      await gathered.future.timeout(const Duration(seconds: 3), onTimeout: () {});
      if (!mounted || closed) return;
      final sdp = (await pc!.getLocalDescription())!.sdp;
      await Signal.send(widget.peer, offer == null ? 'offer' : 'answer',
          {'id': id, 'sdp': sdp, 'from': Signal.me, 'name': widget.myName, 'video': widget.video});
    } catch (e) {
      if (mounted) setState(() => status = 'Gagal: $e');
    }
  }

  void close({bool notify = true}) {
    if (closed || !mounted) return;
    closed = true;
    if (notify) Signal.send(widget.peer, 'end', {'id': id});
    Navigator.pop(context);
  }

  @override
  void dispose() {
    Signal.busy = false;
    timer?.cancel();
    sub?.cancel();
    media?.getTracks().forEach((t) => t.stop());
    media?.dispose();
    pc?.close();
    local.dispose();
    remote.dispose();
    super.dispose();
  }

  Widget button(IconData icon, VoidCallback onTap, {bool on = false, Color? color}) => IconButton(
        iconSize: 30,
        padding: const EdgeInsets.all(14),
        style: IconButton.styleFrom(backgroundColor: color ?? (on ? Colors.white : Colors.white12)),
        icon: Icon(icon, color: on ? Colors.black : Colors.white),
        onPressed: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final incoming = widget.offer != null && !accepted;
    final time = '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    final showVideo = ready && widget.video && remote.srcObject != null;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B141A),
        body: Stack(children: [
          if (showVideo)
            Positioned.fill(child: RTCVideoView(remote, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
          Positioned(top: 60, left: 0, right: 0, child: Column(children: [
            Text(widget.peerName, style: const TextStyle(color: Colors.white, fontSize: 26)),
            const SizedBox(height: 6),
            Text(timer != null ? time : status, style: const TextStyle(color: Colors.white70)),
          ])),
          if (!showVideo) Center(child: CircleAvatar(radius: 80, child: Text(widget.peerName[0].toUpperCase(), style: const TextStyle(fontSize: 60)))),
          if (ready && widget.video && accepted && camera)
            Positioned(right: 16, bottom: 150, width: 110, height: 160,
                child: RTCVideoView(local, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
          Positioned(
            bottom: 0, left: 0, right: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 20, 8, 40),
              decoration: const BoxDecoration(color: Color(0xFF1F2C34),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                if (incoming) ...[
                  button(Icons.call_end, close, color: Colors.red),
                  button(widget.video ? Icons.videocam : Icons.call, () {
                    if (ready) start();
                  }, color: Colors.green),
                ] else ...[
                  button(speaker ? Icons.volume_up : Icons.volume_down, () {
                    setState(() => speaker = !speaker);
                    Helper.setSpeakerphoneOn(speaker);
                  }, on: speaker),
                  if (widget.video) ...[
                    button(Icons.cameraswitch, () {
                      final v = media?.getVideoTracks();
                      if (v != null && v.isNotEmpty) Helper.switchCamera(v.first);
                    }),
                    button(camera ? Icons.videocam : Icons.videocam_off, () {
                      setState(() => camera = !camera);
                      media?.getVideoTracks().forEach((t) => t.enabled = camera);
                    }, on: !camera),
                  ],
                  button(muted ? Icons.mic_off : Icons.mic, () {
                    setState(() => muted = !muted);
                    media?.getAudioTracks().forEach((t) => t.enabled = !muted);
                  }, on: muted),
                  button(Icons.call_end, close, color: Colors.red),
                ],
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
