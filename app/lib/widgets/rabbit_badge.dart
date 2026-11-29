import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'common.dart';

/// Small animated Rabbit AI badge (used in the composer's model chip).
/// Idle: the rabbit bobs and tilts inside a slowly turning brand-gradient ring, with a
/// twinkling sparkle. [busy] (a reply is streaming): it hops and the ring spins faster.
/// [hopKey]: change it to make the rabbit do a single happy hop (e.g. on tap).
class RabbitBadge extends StatefulWidget {
  const RabbitBadge({super.key, this.size = 22, this.busy = false, this.hopKey = 0});
  final double size;
  final bool busy;
  final int hopKey;
  @override
  State<RabbitBadge> createState() => _RabbitBadgeState();
}

class _RabbitBadgeState extends State<RabbitBadge> with TickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  late final AnimationController _hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  double _spin = 0;
  double _last = 0;

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void initState() {
    super.initState();
    _loop.addListener(() {
      // Ring angle accumulates so a speed change never makes it jump.
      final v = _loop.value;
      final dv = v >= _last ? v - _last : v + 1 - _last;
      _last = v;
      _spin += dv * math.pi * 2 * (widget.busy ? 2.2 : 0.5);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced) {
      _loop.stop();
    } else if (!_loop.isAnimating) {
      _loop.repeat();
    }
  }

  @override
  void didUpdateWidget(RabbitBadge old) {
    super.didUpdateWidget(old);
    if (old.hopKey != widget.hopKey && !_reduced) _hop.forward(from: 0);
  }

  @override
  void dispose() {
    _loop.dispose();
    _hop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final ink = context.nx.ink;
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: s,
        child: AnimatedBuilder(
          animation: Listenable.merge([_loop, _hop]),
          builder: (context, _) {
            final tau = _loop.value * math.pi * 2;
            final busy = widget.busy;
            // Idle: soft bob. Busy: quick hops (twice per loop). Tap: one bigger hop.
            final bob = busy ? (math.sin(tau * 4).abs()) * s * 0.14 : (0.5 + 0.5 * math.sin(tau)) * s * 0.05;
            final tap = math.sin(_hop.value * math.pi) * s * 0.28;
            final tilt = math.sin(tau * (busy ? 4 : 1) + 0.6) * (busy ? 0.12 : 0.07);
            final squash = busy ? 1 - 0.08 * (1 - math.sin(tau * 4).abs()) : 1.0;
            final twinkle = 0.5 + 0.5 * math.sin(tau * 2 + 1);
            return Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
              // Glow + turning gradient ring.
              CustomPaint(size: Size.square(s), painter: _RingPainter(_spin, busy ? 1 : 0.65)),
              // The rabbit.
              Transform.translate(
                offset: Offset(0, -bob - tap),
                child: Transform.rotate(
                  angle: tilt,
                  child: Transform.scale(scaleX: 2 - squash, scaleY: squash, alignment: Alignment.bottomCenter, child: RabbitMark(size: s * 0.74, color: ink, sparkle: false)),
                ),
              ),
              // Twinkling sparkle.
              Positioned(
                right: -s * 0.14,
                top: -s * 0.12,
                child: Transform.scale(
                  scale: 0.35 + 0.65 * twinkle,
                  child: CustomPaint(size: Size.square(s * 0.34), painter: _SparklePainter(Color.lerp(NxColors.purple, NxColors.teal, twinkle)!)),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.angle, this.strength);
  final double angle, strength;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    canvas.drawCircle(c, r * 1.25, Paint()
      ..shader = RadialGradient(colors: [NxColors.purple.withValues(alpha: 0.22 * strength), NxColors.teal.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: c, radius: r * 1.25)));
    canvas.drawCircle(c, r - 1, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..shader = SweepGradient(
        transform: GradientRotation(angle),
        colors: [NxColors.indigo, NxColors.purple, NxColors.teal, NxColors.indigo.withValues(alpha: 0.1), NxColors.indigo],
        stops: const [0, 0.3, 0.6, 0.85, 1],
      ).createShader(Rect.fromCircle(center: c, radius: r)));
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.angle != angle || old.strength != strength;
}

class _SparklePainter extends CustomPainter {
  _SparklePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = size.center(Offset.zero);
    final k = size.shortestSide / 2;
    final path = Path()
      ..moveTo(p.dx, p.dy - k)
      ..quadraticBezierTo(p.dx + k * 0.15, p.dy - k * 0.15, p.dx + k, p.dy)
      ..quadraticBezierTo(p.dx + k * 0.15, p.dy + k * 0.15, p.dx, p.dy + k)
      ..quadraticBezierTo(p.dx - k * 0.15, p.dy + k * 0.15, p.dx - k, p.dy)
      ..quadraticBezierTo(p.dx - k * 0.15, p.dy - k * 0.15, p.dx, p.dy - k)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparklePainter old) => old.color != color;
}
