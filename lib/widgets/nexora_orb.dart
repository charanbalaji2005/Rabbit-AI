import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// The glass orb used on the Get Started and auth pages: a dark sphere with
/// iridescent teal/cyan/violet light drifting inside, a specular highlight and a glowing rim.
class NexoraOrb extends StatefulWidget {
  const NexoraOrb({super.key, this.size = 200, this.active = false, this.glow = true});
  final double size;
  final bool active;
  final bool glow;

  @override
  State<NexoraOrb> createState() => _NexoraOrbState();
}

class _NexoraOrbState extends State<NexoraOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 14));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.square(widget.size),
            painter: _OrbPainter(_c, widget.active, widget.glow),
          ),
        ),
      );
}

class _OrbPainter extends CustomPainter {
  _OrbPainter(this.anim, this.active, this.glow) : super(repaint: anim);
  final Animation<double> anim;
  final bool active;
  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.value * math.pi * 2 * (active ? 2.2 : 1);
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.38;
    final sphere = Rect.fromCircle(center: c, radius: r);
    final p = Paint()..isAntiAlias = true;

    if (glow) {
      p
        ..color = NxColors.orbTeal.withValues(alpha: active ? 0.42 : 0.28)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.28);
      canvas.drawCircle(c, r * 1.02, p);
      p.maskFilter = null;
    }

    p.shader = const RadialGradient(
      center: Alignment(-0.35, -0.45),
      colors: [Color(0xFF1C2A3C), Color(0xFF070B14)],
    ).createShader(sphere);
    canvas.drawCircle(c, r, p);

    canvas.save();
    canvas.clipPath(Path()..addOval(sphere));
    void blob(Color color, double phase, double dist, double size) {
      final pos = c + Offset(math.cos(t + phase) * r * dist, math.sin(t * 0.8 + phase) * r * dist * 0.7);
      p.shader = RadialGradient(colors: [color.withValues(alpha: 0.85), color.withValues(alpha: 0)])
          .createShader(Rect.fromCircle(center: pos, radius: r * size));
      p.blendMode = BlendMode.plus;
      canvas.drawCircle(pos, r * size, p);
    }

    blob(NxColors.orbTeal, 0, 0.45, 0.85);
    blob(NxColors.orbViolet, 2.1, 0.5, 0.8);
    blob(NxColors.orbCyan, 4.2, 0.35, 0.6);
    blob(const Color(0xFFF2A9E2), 1.2 + t * 0.3, 0.55, 0.45);
    p.blendMode = BlendMode.srcOver;

    // Horizontal band of light, like a reflection on glass.
    final band = Rect.fromCenter(center: c + Offset(0, r * 0.08 * math.sin(t)), width: r * 2.1, height: r * 0.55);
    p.shader = LinearGradient(colors: [
      Colors.white.withValues(alpha: 0),
      const Color(0xFFBFD8FF).withValues(alpha: 0.35),
      const Color(0xFFF5C6EC).withValues(alpha: 0.4),
      Colors.white.withValues(alpha: 0),
    ]).createShader(band);
    canvas.drawOval(band, p);
    canvas.restore();

    // Specular highlight.
    final hl = Rect.fromCenter(center: c + Offset(-r * 0.32, -r * 0.48), width: r * 0.9, height: r * 0.42);
    p.shader = RadialGradient(colors: [Colors.white.withValues(alpha: 0.75), Colors.white.withValues(alpha: 0)]).createShader(hl);
    canvas.drawOval(hl, p);

    // Rim.
    p
      ..shader = SweepGradient(
        transform: GradientRotation(t * 0.5),
        colors: const [NxColors.orbTeal, NxColors.orbViolet, Color(0xFFF2A9E2), NxColors.orbCyan, NxColors.orbTeal],
      ).createShader(sphere)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.035;
    canvas.drawCircle(c, r, p);
  }

  @override
  bool shouldRepaint(_OrbPainter old) => old.active != active || old.glow != glow;
}

/// The glowing dome that peeks above the white auth panel inside the phone.
class OrbDome extends StatelessWidget {
  const OrbDome({super.key, this.height = 170});
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _DomePainter()),
        ),
      );
}

class _DomePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final r = size.height * 0.95;
    final c = Offset(size.width * 0.55, size.height + r * 0.25);
    final rect = Rect.fromCircle(center: c, radius: r);
    final p = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0, -0.6),
        colors: [Color(0xFF0F2A2A), Color(0xFF050707)],
      ).createShader(rect);
    canvas.drawCircle(c, r, p);
    p
      ..shader = const SweepGradient(
        startAngle: math.pi,
        endAngle: math.pi * 2,
        colors: [Color(0x002EE6C9), NxColors.orbTeal, Color(0xFF7FE8D2), NxColors.orbViolet, Color(0x009B6BFF)],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawCircle(c, r, p);
    p
      ..maskFilter = null
      ..strokeWidth = 1.2;
    canvas.drawCircle(c, r, p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
