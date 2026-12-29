import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Geser pesan ke kanan untuk membalas, mengikuti jari lalu kembali ke tempatnya.
class SwipeReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final bool enabled;
  const SwipeReply({super.key, required this.child, required this.onReply, this.enabled = true});
  @override
  State<SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<SwipeReply> with SingleTickerProviderStateMixin {
  static const trigger = 60.0, limit = 90.0;
  late final x = AnimationController(vsync: this, upperBound: limit);
  bool armed = false;

  void move(DragUpdateDetails d) {
    // makin jauh makin berat, seperti karet
    final drag = d.delta.dx > 0 && x.value > trigger ? d.delta.dx * .35 : d.delta.dx;
    x.value = (x.value + drag).clamp(0.0, limit);
    if (!armed && x.value >= trigger) HapticFeedback.mediumImpact();
    armed = x.value >= trigger;
  }

  void release() {
    if (armed) widget.onReply();
    armed = false;
    x.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    x.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onHorizontalDragUpdate: widget.enabled ? move : null,
        onHorizontalDragEnd: widget.enabled ? (_) => release() : null,
        onHorizontalDragCancel: widget.enabled ? release : null,
        child: AnimatedBuilder(
          animation: x,
          child: widget.child,
          builder: (_, child) {
            final p = (x.value / trigger).clamp(0.0, 1.0);
            return Stack(alignment: Alignment.centerLeft, children: [
              if (x.value > 0)
                Positioned(
                  left: 10,
                  child: Opacity(opacity: p, child: Transform.scale(scale: .5 + p * .5,
                      child: const CircleAvatar(radius: 16, backgroundColor: Colors.black26,
                          child: Icon(Icons.reply, size: 18, color: Colors.white)))),
                ),
              Transform.translate(offset: Offset(x.value, 0), child: child),
            ]);
          },
        ),
      );
}
