import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';

/// What the mascot is doing. Each onboarding page has its own pose and prop.
enum BunnyPose { juggle, idea, lock }

/// Rabbit AI's mascot: a soft 3D "clay" bunny drawn in code (crisp at any size, no assets).
/// It bobs, wiggles its ears, plays its pose's animation (juggling orbs, a glowing idea bulb,
/// hugging a padlock), shows a speech bubble, and hops when tapped.
class BunnyMascot extends StatefulWidget {
  const BunnyMascot({super.key, required this.size, this.pose = BunnyPose.juggle, this.bubble, this.active = true});
  final double size;
  final BunnyPose pose;
  final String? bubble;

  /// False pauses the animation (e.g. pages that are off-screen).
  final bool active;

  @override
  State<BunnyMascot> createState() => _BunnyMascotState();
}

class _BunnyMascotState extends State<BunnyMascot> with TickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final AnimationController _hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
  late final AnimationController _bubble = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(BunnyMascot old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active || old.pose != widget.pose) _sync();
  }

  void _sync() {
    if (widget.active && !_reduced) {
      if (!_loop.isAnimating) _loop.repeat();
      _bubble.forward(from: 0);
    } else {
      _loop.stop();
      _bubble.value = 1;
    }
  }

  void _tap() {
    if (_reduced) return;
    HapticFeedback.lightImpact();
    _hop.forward(from: 0);
  }

  @override
  void dispose() {
    _loop.dispose();
    _hop.dispose();
    _bubble.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: _tap,
      child: SizedBox(
        width: s,
        height: s,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: _BunnyPainter(loop: _loop, hop: _hop, pose: widget.pose, dark: dark)),
            ),
          ),
          if (widget.bubble != null)
            Positioned(
              left: 0,
              top: s * 0.06,
              child: AnimatedBuilder(
                animation: Listenable.merge([_bubble, _loop]),
                builder: (context, child) {
                  final v = Curves.elasticOut.transform(_bubble.value);
                  final bob = math.sin(_loop.value * math.pi * 2) * 2;
                  return Opacity(
                    opacity: _bubble.value.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, bob),
                      child: Transform.rotate(angle: -0.06, child: Transform.scale(scale: 0.6 + 0.4 * v, alignment: Alignment.bottomRight, child: child)),
                    ),
                  );
                },
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: s * 0.92),
                  child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _Bubble(text: widget.bubble!, size: s, dark: dark)),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.size, required this.dark});
  final String text;
  final double size;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: size * 0.06, vertical: size * 0.03),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF1C1C22) : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: dark ? Colors.white12 : const Color(0xFFE9E6F2)),
          boxShadow: [BoxShadow(color: const Color(0xFF3B2A6B).withValues(alpha: dark ? 0.4 : 0.12), blurRadius: 18, offset: const Offset(0, 6))],
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: (size * 0.058).clamp(12.0, 17.0), fontWeight: FontWeight.w700, letterSpacing: -0.2, color: dark ? Colors.white : const Color(0xFF121214)),
        ),
      );
}

class _BunnyPainter extends CustomPainter {
  _BunnyPainter({required this.loop, required this.hop, required this.pose, required this.dark}) : super(repaint: Listenable.merge([loop, hop]));
  final Animation<double> loop, hop;
  final BunnyPose pose;
  final bool dark;

  static const _ink = Color(0xFF2A2438);
  static const _pinkHi = Color(0xFFFFC2D4);
  static const _pink = Color(0xFFF58AAE);
  static const _lavender = Color(0xFFD9CFF6);
  static const _lavenderDeep = Color(0xFFC3B6EE);
  static const _orbs = [NxColors.purple, NxColors.indigo, NxColors.teal];

  // Clay shading: bright spot up-left, soft lavender toward the edges.
  Paint _clay(Rect r, {double light = 1}) => Paint()
    ..shader = RadialGradient(
      center: const Alignment(-0.35, -0.45),
      radius: 0.95,
      colors: [Colors.white, Color.lerp(Colors.white, _lavender, 0.35 * light)!, Color.lerp(_lavender, _lavenderDeep, 0.6)!],
      stops: const [0, 0.55, 1],
    ).createShader(r);

  void _oval(Canvas c, Offset center, double w, double h, Paint p) => c.drawOval(Rect.fromCenter(center: center, width: w, height: h), p);

  void _sphere(Canvas c, Offset o, double r, Color color, {double glow = 0.35}) {
    c.drawCircle(o, r * 2.1, Paint()..shader = RadialGradient(colors: [color.withValues(alpha: glow), color.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: o, radius: r * 2.1)));
    final rect = Rect.fromCircle(center: o, radius: r);
    c.drawCircle(o, r, Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.4, -0.45),
        radius: 1.0,
        colors: [Color.lerp(Colors.white, color, 0.35)!, color, Color.lerp(color, Colors.black, 0.35)!],
        stops: const [0, 0.5, 1],
      ).createShader(rect));
    _oval(c, o + Offset(-r * 0.32, -r * 0.38), r * 0.55, r * 0.32, Paint()..color = Colors.white.withValues(alpha: 0.75));
  }

  void _star(Canvas c, Offset p, double k, Color color) {
    final path = Path()
      ..moveTo(p.dx, p.dy - k)
      ..quadraticBezierTo(p.dx + k * 0.15, p.dy - k * 0.15, p.dx + k, p.dy)
      ..quadraticBezierTo(p.dx + k * 0.15, p.dy + k * 0.15, p.dx, p.dy + k)
      ..quadraticBezierTo(p.dx - k * 0.15, p.dy + k * 0.15, p.dx - k, p.dy)
      ..quadraticBezierTo(p.dx - k * 0.15, p.dy - k * 0.15, p.dx, p.dy - k)
      ..close();
    c.drawPath(path, Paint()..color = color);
  }

  /// Arm: a soft capsule from shoulder to paw, with a round paw and two toe lines.
  void _arm(Canvas c, Offset shoulder, Offset paw, double u) {
    final w = u * 0.085;
    final rect = Rect.fromPoints(shoulder, paw).inflate(w);
    c.drawLine(shoulder, paw, Paint()
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(colors: [Colors.white, _lavender]).createShader(rect));
    c.drawCircle(paw, u * 0.048, _clay(Rect.fromCircle(center: paw, radius: u * 0.048)));
    final toe = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 0.006
      ..strokeCap = StrokeCap.round
      ..color = _lavenderDeep;
    final dir = (paw - shoulder) / (paw - shoulder).distance;
    final side = Offset(-dir.dy, dir.dx);
    for (final k in const [-0.35, 0.35]) {
      final a = paw + side * (u * 0.02 * k / 0.35 * 0.9) + dir * (u * 0.022);
      c.drawLine(a, a + dir * (u * 0.016), toe);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Draw the scene a little smaller, anchored at the feet, so the ears and the juggling arc
    // have headroom (and the speech bubble doesn't sit on the ears).
    canvas.save();
    canvas.translate(size.width * 0.5, size.width * 0.97);
    canvas.scale(0.86);
    canvas.translate(-size.width * 0.5, -size.width * 0.97);
    _scene(canvas, size);
    canvas.restore();
  }

  void _scene(Canvas canvas, Size size) {
    final u = size.width;
    final t = loop.value; // 0..1 over 2.4 s
    final tau = t * math.pi * 2;

    // Hop on tap: up and down with squash on landing.
    final h = hop.value;
    final jump = h == 0 ? 0.0 : math.sin(math.min(1, h / 0.75) * math.pi) * u * 0.09;
    final land = h > 0.75 ? math.sin((h - 0.75) / 0.25 * math.pi) : 0.0;
    final bob = math.sin(tau) * u * 0.012;
    final squash = 1 + 0.025 * math.sin(tau * 2) + 0.08 * land;

    Offset P(double x, double y) => Offset(x * u, y * u);

    // Ground shadow: tighter and lighter when the bunny is up.
    final lift = (jump + bob.abs()) / (u * 0.1);
    _oval(canvas, P(0.5, 0.955), u * (0.42 - 0.08 * lift), u * 0.05, Paint()
      ..shader = RadialGradient(colors: [const Color(0xFF3B2A6B).withValues(alpha: (dark ? 0.45 : 0.16) * (1 - 0.4 * lift)), const Color(0xFF3B2A6B).withValues(alpha: 0)])
          .createShader(Rect.fromCenter(center: P(0.5, 0.955), width: u * 0.42, height: u * 0.05)));

    // Halo behind the character.
    canvas.drawCircle(P(0.5, 0.5), u * 0.46, Paint()
      ..shader = RadialGradient(colors: [const Color(0xFFBFE6FF).withValues(alpha: dark ? 0.18 : 0.5), const Color(0xFFDCD3FF).withValues(alpha: dark ? 0.08 : 0.25), Colors.white.withValues(alpha: 0)])
          .createShader(Rect.fromCircle(center: P(0.5, 0.5), radius: u * 0.46)));

    // Sparkles.
    final sparkle = dark ? Colors.white : _ink;
    _star(canvas, P(0.2, 0.52), u * 0.026 * (0.7 + 0.3 * math.sin(tau * 1.5)), sparkle);
    _star(canvas, P(0.83, 0.66), u * 0.016 * (0.6 + 0.4 * math.sin(tau * 1.5 + 2)), NxColors.indigo);
    _star(canvas, P(0.86, 0.3), u * 0.012 * (0.5 + 0.5 * math.sin(tau * 1.5 + 4)), NxColors.purple);

    canvas.save();
    // Everything that is "the bunny" moves together: bob + hop, squash from the feet.
    canvas.translate(0, -bob - jump);
    canvas.translate(u * 0.5, u * 0.94);
    canvas.scale(1 / squash, squash);
    canvas.translate(-u * 0.5, -u * 0.94);

    // Tail.
    canvas.drawCircle(P(0.665, 0.83), u * 0.045, _clay(Rect.fromCircle(center: P(0.665, 0.83), radius: u * 0.045)));

    // Feet.
    for (final x in const [0.42, 0.58]) {
      _oval(canvas, P(x, 0.925), u * 0.13, u * 0.065, _clay(Rect.fromCenter(center: P(x, 0.925), width: u * 0.13, height: u * 0.065)));
      _oval(canvas, P(x, 0.935), u * 0.05, u * 0.022, Paint()..color = _pink.withValues(alpha: 0.85));
    }

    // Body + belly.
    final bodyRect = Rect.fromCenter(center: P(0.5, 0.775), width: u * 0.36, height: u * 0.32);
    canvas.drawOval(bodyRect, _clay(bodyRect));
    _oval(canvas, P(0.5, 0.8), u * 0.2, u * 0.19, Paint()
      ..shader = RadialGradient(colors: [Colors.white, Colors.white.withValues(alpha: 0.6)]).createShader(Rect.fromCenter(center: P(0.5, 0.8), width: u * 0.2, height: u * 0.19)));

    // Ears (behind the head), wiggling.
    for (final side in const [-1.0, 1.0]) {
      final wiggle = 0.06 * math.sin(tau + (side > 0 ? 1.4 : 0)) + (pose == BunnyPose.idea ? 0.04 * side : 0);
      canvas.save();
      canvas.translate(u * (0.5 + side * 0.1), u * 0.36);
      canvas.rotate(side * 0.2 + wiggle);
      final ear = Rect.fromCenter(center: Offset(0, -u * 0.16), width: u * 0.14, height: u * 0.36);
      canvas.drawOval(ear, _clay(ear));
      final inner = Rect.fromCenter(center: Offset(0, -u * 0.15), width: u * 0.07, height: u * 0.27);
      canvas.drawOval(inner, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [_pink, _pinkHi]).createShader(inner));
      canvas.restore();
    }

    // Head.
    final headRect = Rect.fromCenter(center: P(0.5, 0.5), width: u * 0.5, height: u * 0.44);
    canvas.drawOval(headRect, _clay(headRect, light: 0.8));

    // Face: happy closed eyes, blush, nose, open smile.
    final eye = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 0.016
      ..strokeCap = StrokeCap.round
      ..color = _ink;
    for (final x in const [0.405, 0.595]) {
      canvas.drawArc(Rect.fromCenter(center: P(x, 0.495), width: u * 0.085, height: u * 0.07), math.pi * 1.1, math.pi * 0.8, false, eye);
    }
    for (final x in const [0.36, 0.64]) {
      final b = Rect.fromCenter(center: P(x, 0.55), width: u * 0.09, height: u * 0.05);
      canvas.drawOval(b, Paint()..shader = RadialGradient(colors: [_pink.withValues(alpha: 0.75), _pink.withValues(alpha: 0)]).createShader(b));
    }
    _oval(canvas, P(0.5, 0.535), u * 0.03, u * 0.02, Paint()..color = _pink);
    final talk = 0.85 + 0.15 * math.sin(tau * 2);
    final mouth = Path()
      ..moveTo(u * 0.455, u * 0.565)
      ..quadraticBezierTo(u * 0.5, u * 0.565 - u * 0.004, u * 0.545, u * 0.565)
      ..quadraticBezierTo(u * 0.545, u * (0.565 + 0.065 * talk), u * 0.5, u * (0.565 + 0.068 * talk))
      ..quadraticBezierTo(u * 0.455, u * (0.565 + 0.065 * talk), u * 0.455, u * 0.565)
      ..close();
    canvas.drawPath(mouth, Paint()..color = _ink);
    canvas.save();
    canvas.clipPath(mouth);
    _oval(canvas, P(0.5, 0.565 + 0.062 * talk), u * 0.06, u * 0.04, Paint()..color = _pink);
    canvas.restore();

    // Pose: arms + prop.
    switch (pose) {
      case BunnyPose.juggle:
        final reach = 0.02 * math.sin(tau * 3);
        final lp = P(0.3, 0.62 - reach), rp = P(0.7, 0.62 + reach);
        _arm(canvas, P(0.39, 0.7), lp, u);
        _arm(canvas, P(0.61, 0.7), rp, u);
        canvas.restore(); // orbs fly free of the squash
        // Dotted arc + three orbs on a juggling loop.
        final dots = Paint()..color = NxColors.purple.withValues(alpha: 0.35);
        for (var k = 0; k < 9; k++) {
          final q = 0.15 + k * 0.08;
          canvas.drawCircle(_juggle(q, u) - Offset(0, bob + jump), u * 0.005, dots);
        }
        for (var i = 0; i < 3; i++) {
          final q = (t + i / 3) % 1;
          _sphere(canvas, _juggle(q, u) - Offset(0, bob + jump), u * 0.045, _orbs[i]);
        }
        // Motion lines.
        final lines = Paint()
          ..strokeWidth = u * 0.012
          ..strokeCap = StrokeCap.round
          ..color = NxColors.indigo.withValues(alpha: 0.55 + 0.25 * math.sin(tau * 2));
        for (final (y, a) in const [(0.44, -0.5), (0.5, 0.0), (0.56, 0.5)]) {
          final s0 = P(0.8, y), dir = Offset(math.cos(a), math.sin(a));
          canvas.drawLine(s0, s0 + dir * (u * 0.05), lines);
        }
        return;
      case BunnyPose.idea:
        final wave = 0.12 * math.sin(tau * 2);
        _arm(canvas, P(0.39, 0.72), P(0.33, 0.8), u);
        canvas.save();
        canvas.translate(u * 0.61, u * 0.7);
        canvas.rotate(wave);
        _arm(canvas, Offset.zero, Offset(u * 0.12, -u * 0.12), u);
        canvas.restore();
        canvas.restore();
        // Glowing bulb above the head.
        final glow = 0.6 + 0.4 * math.sin(tau * 2);
        final b = P(0.76, 0.17) - Offset(0, bob + jump + u * 0.01 * math.sin(tau));
        canvas.drawCircle(b, u * 0.13, Paint()..shader = RadialGradient(colors: [const Color(0xFFFDE68A).withValues(alpha: 0.55 * glow), const Color(0xFFFDE68A).withValues(alpha: 0)]).createShader(Rect.fromCircle(center: b, radius: u * 0.13)));
        canvas.drawCircle(b, u * 0.05, Paint()
          ..shader = const RadialGradient(center: Alignment(-0.3, -0.4), colors: [Color(0xFFFFFBEB), Color(0xFFFCD34D), Color(0xFFF59E0B)]).createShader(Rect.fromCircle(center: b, radius: u * 0.05)));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: b + Offset(0, u * 0.058), width: u * 0.04, height: u * 0.026), Radius.circular(u * 0.008)), Paint()..color = const Color(0xFF9CA3AF));
        final ray = Paint()
          ..strokeWidth = u * 0.008
          ..strokeCap = StrokeCap.round
          ..color = const Color(0xFFF59E0B).withValues(alpha: 0.4 + 0.5 * glow);
        for (var k = 0; k < 5; k++) {
          final a = -math.pi / 2 + (k - 2) * 0.5;
          final d = Offset(math.cos(a), math.sin(a));
          canvas.drawLine(b + d * (u * 0.075), b + d * (u * 0.1), ray);
        }
        return;
      case BunnyPose.lock:
        // Padlock hugged in front of the belly.
        final l = P(0.5, 0.76);
        final shackle = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = u * 0.02
          ..color = const Color(0xFF9CA3AF);
        canvas.drawArc(Rect.fromCenter(center: l + Offset(0, -u * 0.06), width: u * 0.1, height: u * 0.1), math.pi, math.pi, false, shackle);
        final body = RRect.fromRectAndRadius(Rect.fromCenter(center: l, width: u * 0.17, height: u * 0.13), Radius.circular(u * 0.03));
        canvas.drawRRect(body, Paint()
          ..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFC4B5FD), NxColors.purple, NxColors.indigo]).createShader(body.outerRect));
        _oval(canvas, l + Offset(-u * 0.04, -u * 0.035), u * 0.05, u * 0.02, Paint()..color = Colors.white.withValues(alpha: 0.45));
        canvas.drawCircle(l + Offset(0, -u * 0.008), u * 0.014, Paint()..color = _ink.withValues(alpha: 0.8));
        canvas.drawRect(Rect.fromCenter(center: l + Offset(0, u * 0.014), width: u * 0.009, height: u * 0.026), Paint()..color = _ink.withValues(alpha: 0.8));
        _arm(canvas, P(0.38, 0.7), P(0.42, 0.79), u);
        _arm(canvas, P(0.62, 0.7), P(0.58, 0.79), u);
        canvas.restore();
        // A soft shield glint.
        final g = 0.5 + 0.5 * math.sin(tau);
        _star(canvas, P(0.6, 0.7) - Offset(0, bob + jump), u * 0.02 * g, Colors.white);
        return;
    }
  }

  /// Juggling path: an arc from the left paw over the head to the right paw (q: 0..1).
  static Offset _juggle(double q, double u) {
    final x = 0.28 + 0.44 * q;
    final y = 0.6 - 0.62 * math.sin(q * math.pi);
    return Offset(x * u, y * u);
  }

  @override
  bool shouldRepaint(_BunnyPainter old) => old.pose != pose || old.dark != dark;
}
