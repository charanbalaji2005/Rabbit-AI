import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/theme.dart';

/// What the assistant is doing. Drives the face's expression.
enum FaceMood { idle, listening, thinking, speaking, happy, error }

/// 3D avatar shapes. All share the same expressive face and moods.
enum AvatarStyle {
  sphere('Sphere'),
  cube('Cube'),
  blob('Blob'),
  saturn('Saturn'),
  bunny('Bunny'),
  capsule('Capsule'),
  crystal('Crystal');

  const AvatarStyle(this.label);
  final String label;
  static AvatarStyle of(String? name) => AvatarStyle.values.firstWhere((s) => s.name == name, orElse: () => AvatarStyle.sphere);
}

/// Agent color themes. Each agent picks one; it tints its face everywhere.
class DotPalette {
  const DotPalette(this.a, this.b, this.c);
  final Color a, b, c;

  static const aurora = DotPalette(Color(0xFF22D3C5), Color(0xFF8B5CF6), Color(0xFFF472B6));
  static const ember = DotPalette(Color(0xFFFB923C), Color(0xFFF43F5E), Color(0xFFFACC15));
  static const lagoon = DotPalette(Color(0xFF38BDF8), Color(0xFF2563EB), Color(0xFF2DD4BF));
  static const orchid = DotPalette(Color(0xFFC084FC), Color(0xFFDB2777), Color(0xFF818CF8));
  static const graphite = DotPalette(Color(0xFF9CA3AF), Color(0xFF4B5563), Color(0xFFD1D5DB));
  static const mint = DotPalette(Color(0xFF34D399), Color(0xFF059669), Color(0xFFA7F3D0));
  static const sunset = DotPalette(Color(0xFFF97316), Color(0xFFDB2777), Color(0xFFFDE047));
  static const midnight = DotPalette(Color(0xFF6366F1), Color(0xFF1E3A8A), Color(0xFF22D3EE));
  static const candy = DotPalette(Color(0xFFF9A8D4), Color(0xFFA78BFA), Color(0xFF67E8F9));
  static const gold = DotPalette(Color(0xFFFBBF24), Color(0xFFB45309), Color(0xFFFDE68A));

  static const byName = {
    'aurora': aurora, 'ember': ember, 'lagoon': lagoon, 'orchid': orchid, 'graphite': graphite,
    'mint': mint, 'sunset': sunset, 'midnight': midnight, 'candy': candy, 'gold': gold,
  };
  static DotPalette of(String? name) => byName[name] ?? aurora;
}

/// A 3D face made of dots: a breathing sphere shell with eyes and a mouth that
/// turn with the head. Thinking makes the shell ripple and spin while the eyes
/// look up and away, an orbit ring appears and thought dots pulse; speaking
/// animates the mouth. Respects reduced motion.
class DotFace extends StatefulWidget {
  const DotFace({
    super.key,
    this.size = 160,
    this.mood = FaceMood.idle,
    this.palette = DotPalette.aurora,
    this.followPointer = true,
    this.semanticLabel,
    this.style = AvatarStyle.sphere,
    this.animate = true,
    this.pose = 0,
  });

  final double size;
  final FaceMood mood;
  final DotPalette palette;
  final AvatarStyle style;
  final bool followPointer;
  final String? semanticLabel;

  /// False renders one still frame (no ticker): used for small avatars and lists, where
  /// dozens of live faces would otherwise redraw every frame.
  final bool animate;

  /// Head pose for still frames (seconds into the idle drift), so still avatars vary.
  final double pose;

  @override
  State<DotFace> createState() => _DotFaceState();
}

class _MoodBlend {
  double thinking = 0, speaking = 0, happy = 0, error = 0, listening = 0, squish = 0;
  Offset look = Offset.zero;
  Offset lookTarget = Offset.zero;

  /// True while a finger is held on the face: it smiles, squishes and watches the finger.
  bool held = false;

  void step(FaceMood mood, double dt) {
    double toward(double v, bool on) => v + ((on ? 1.0 : 0.0) - v) * math.min(1, dt * 6);
    thinking = toward(thinking, mood == FaceMood.thinking);
    speaking = toward(speaking, mood == FaceMood.speaking);
    happy = toward(happy, mood == FaceMood.happy || held);
    squish = squish + ((held ? 1.0 : 0.0) - squish) * math.min(1, dt * 10);
    error = toward(error, mood == FaceMood.error);
    listening = toward(listening, mood == FaceMood.listening);
    look = Offset.lerp(look, lookTarget, math.min(1, dt * 4))!;
  }
}

class _DotFaceState extends State<DotFace> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _time = ValueNotifier<double>(0);
  final _blend = _MoodBlend();
  double _last = 0;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final t = elapsed.inMicroseconds / 1e6;
      final dt = (t - _last).clamp(0.0, 0.05);
      _last = t;
      _blend.step(widget.mood, dt);
      _time.value = t;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) || !widget.animate;
    if (_reduceMotion) {
      if (_ticker.isActive) _ticker.stop();
      _blend.step(widget.mood, 1);
      _time.value = widget.pose + 0.0001;
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(DotFace old) {
    super.didUpdateWidget(old);
    if (old.animate != widget.animate) {
      _reduceMotion = (MediaQuery.maybeDisableAnimationsOf(context) ?? false) || !widget.animate;
      if (_reduceMotion && _ticker.isActive) _ticker.stop();
      if (!_reduceMotion && !_ticker.isActive) _ticker.start();
    }
    if (_reduceMotion) {
      _blend.step(widget.mood, 1);
      _time.value = _time.value + 0.0001;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  void _hover(PointerEvent e) {
    final half = widget.size / 2;
    _blend.lookTarget = Offset(
      ((e.localPosition.dx - half) / half).clamp(-1.0, 1.0),
      ((e.localPosition.dy - half) / half).clamp(-1.0, 1.0),
    );
  }

  void _down(PointerDownEvent e) {
    _blend.held = true;
    _hover(e);
  }

  void _up(PointerEvent _) {
    _blend.held = false;
    _blend.lookTarget = Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    final painter = CustomPaint(
      size: Size.square(widget.size),
      painter: DotFacePainter(
        time: _time,
        blend: _blend,
        palette: widget.palette,
        feature: context.nx.faceFeature,
        style: widget.style,
      ),
    );
    return Semantics(
      label: widget.semanticLabel ?? 'Rabbit AI assistant, ${widget.mood.name}',
      image: true,
      child: RepaintBoundary(
        child: widget.followPointer && !_reduceMotion
            // Mouse: the eyes follow the cursor. Touch: hold to make it smile and squish;
            // drag and it keeps watching your finger.
            ? Listener(
                onPointerHover: _hover,
                onPointerDown: _down,
                onPointerMove: _hover,
                onPointerUp: _up,
                onPointerCancel: _up,
                child: MouseRegion(onExit: (_) => _blend.lookTarget = Offset.zero, child: painter),
              )
            : painter,
      ),
    );
  }
}

class _V {
  const _V(this.x, this.y, this.z);
  final double x, y, z;
}

class _Dot {
  _Dot(this.pos, this.z, this.radius, this.color);
  final Offset pos;
  final double z, radius;
  final Color color;
}

class DotFacePainter extends CustomPainter {
  DotFacePainter({required this.time, required _MoodBlend blend, required this.palette, required this.feature, this.style = AvatarStyle.sphere})
      : _b = blend,
        super(repaint: time);

  final ValueNotifier<double> time;
  final _MoodBlend _b;
  final DotPalette palette;
  final Color feature;
  final AvatarStyle style;

  static final List<_V> _sphere = _fibonacciSphere(340);
  static final List<_V> _small = _fibonacciSphere(230);
  static final List<_V> _cube = _cubeSurface(7, 0.8);
  static final List<_V> _ear = _fibonacciSphere(70).map((p) => _V(p.x * 0.19, 0.5 + p.y * 0.5, p.z * 0.12)).toList();
  static final List<_V> _capsule = _capsuleSurface();
  static final List<_V> _crystal = _fibonacciSphere(300).map((p) {
        final k = 1.1 / (p.x.abs() + p.y.abs() / 1.15 + p.z.abs());
        return _V(p.x * k, p.y * k, p.z * k);
      }).toList();

  /// Pill: two hemispherical caps joined by a cylinder (radius 0.62, half-length 0.38).
  static List<_V> _capsuleSurface() {
    const r = 0.62, h = 0.38;
    final out = <_V>[for (final p in _fibonacciSphere(220)) _V(p.x * r, p.y * r + (p.y >= 0 ? h : -h), p.z * r)];
    for (var i = 0; i <= 8; i++) {
      final y = -h + 2 * h * i / 8;
      for (var k = 0; k < 24; k++) {
        final a = (k + (i.isOdd ? 0.5 : 0)) / 24 * math.pi * 2;
        out.add(_V(math.cos(a) * r, y, math.sin(a) * r));
      }
    }
    return out;
  }

  static List<_V> _cubeSurface(int n, double h) {
    final out = <_V>[];
    for (var i = 0; i < n; i++) {
      for (var j = 0; j < n; j++) {
        final a = -h + 2 * h * i / (n - 1), b = -h + 2 * h * j / (n - 1);
        out
          ..add(_V(a, b, h))
          ..add(_V(a, b, -h));
        if (i > 0 && i < n - 1) {
          out
            ..add(_V(h, a, b))
            ..add(_V(-h, a, b));
        }
        if (i > 0 && i < n - 1 && j > 0 && j < n - 1) {
          out
            ..add(_V(a, h, b))
            ..add(_V(a, -h, b));
        }
      }
    }
    return out;
  }

  /// Where a face-space point (eye or mouth dot) sits on this shape's front surface.
  _V _feature(double x, double y) => switch (style) {
        AvatarStyle.cube => _V(x * 0.95, y * 0.95, 0.84),
        AvatarStyle.bunny => () {
            final v = _onFace(x, y);
            return _V(v.x * 0.8, v.y * 0.8, v.z * 0.8);
          }(),
        AvatarStyle.capsule => _V(x * 0.95, y, math.sqrt(math.max(0, 0.3844 - x * x * 0.9)) * 1.06),
        AvatarStyle.crystal => _V(x, y, 1.1 - x.abs() - y.abs() / 1.15 + 0.05),
        AvatarStyle.saturn => () {
            final v = _onFace(x * 1.05, y * 1.05);
            return _V(v.x * 0.74, v.y * 0.74, v.z * 0.74);
          }(),
        _ => _onFace(x, y),
      };
  final Paint _paint = Paint()..isAntiAlias = true;

  static List<_V> _fibonacciSphere(int n) {
    final golden = math.pi * (3 - math.sqrt(5));
    return List.generate(n, (i) {
      final y = 1 - (i / (n - 1)) * 2;
      final r = math.sqrt(1 - y * y);
      final th = golden * i;
      return _V(math.cos(th) * r, y, math.sin(th) * r);
    });
  }

  static _V _rot(_V p, double yaw, double pitch) {
    final cy = math.cos(yaw), sy = math.sin(yaw);
    final x1 = p.x * cy + p.z * sy;
    final z1 = -p.x * sy + p.z * cy;
    final cp = math.cos(pitch), sp = math.sin(pitch);
    final y2 = p.y * cp - z1 * sp;
    final z2 = p.y * sp + z1 * cp;
    return _V(x1, y2, z2);
  }

  /// Puts a 2D face-space point onto the front of the sphere.
  static _V _onFace(double x, double y, [double lift = 1.04]) {
    final z = math.sqrt(math.max(0, 1 - x * x - y * y));
    return _V(x * lift, y * lift, z * lift);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final b = _b;
    // The bunny is taller (head + ears), so it is drawn a bit smaller and shifted down.
    final radius = size.shortestSide * (style == AvatarStyle.bunny ? 0.31 : 0.34);
    final yOff = style == AvatarStyle.bunny ? -0.44 : 0.0;
    final center = size.center(Offset.zero);
    const camera = 3.4;

    Offset project(_V p) {
      final s = camera / (camera - p.z);
      return center + Offset(p.x * radius * s, -(p.y + yOff) * radius * s);
    }

    // Soft halo, stronger while thinking.
    final glow = 0.16 + 0.22 * b.thinking + 0.1 * b.speaking;
    _paint.shader = RadialGradient(colors: [
      palette.b.withValues(alpha: glow),
      palette.a.withValues(alpha: glow * 0.4),
      palette.a.withValues(alpha: 0),
    ], stops: const [0, 0.55, 1])
        .createShader(Rect.fromCircle(center: center, radius: radius * 1.55));
    canvas.drawCircle(center, radius * 1.55, _paint);
    _paint.shader = null;

    // Head orientation: idle drift + pointer; thinking turns up and to the side.
    final idleYaw = math.sin(t * 0.55) * 0.22 + b.look.dx * 0.45;
    final idlePitch = math.sin(t * 0.4) * 0.07 - b.look.dy * 0.3;
    final yaw = idleYaw * (1 - b.thinking) + (0.38 + math.sin(t * 0.8) * 0.08) * b.thinking;
    final pitch = idlePitch * (1 - b.thinking) - 0.22 * b.thinking + 0.06 * b.listening;
    final spin = t * 1.4 * b.thinking;
    final breathe = (1 + math.sin(t * 1.7) * 0.014 + b.speaking * math.sin(t * 8) * 0.008) * (1 - 0.06 * b.squish);

    final dots = <_Dot>[];

    // Shell.
    final shell = switch (style) {
      AvatarStyle.cube => _cube,
      AvatarStyle.saturn => _small,
      AvatarStyle.capsule => _capsule,
      AvatarStyle.crystal => _crystal,
      _ => _sphere,
    };
    final shellScale = switch (style) { AvatarStyle.saturn => 0.72, AvatarStyle.bunny => 0.8, _ => 1.0 };
    for (final p in shell) {
      var r = breathe * shellScale;
      if (style == AvatarStyle.blob) {
        r *= 1 + 0.11 * math.sin(p.x * 3 + t * 1.3) * math.cos(p.y * 2.5 - t * 0.9) + 0.05 * math.sin(p.z * 5 + t * 2);
      }
      r += b.thinking * 0.07 * math.sin(p.y * 7 - t * 5 + p.x * 2);
      r += b.listening * 0.03 * math.sin(t * 6 + p.y * 10);
      r += b.error * 0.025 * math.sin(t * 28 + p.x * 12);
      final q = _rot(_V(p.x * r, p.y * r, p.z * r), yaw + spin, pitch);
      final depth = (q.z + 1) / 2;
      final hue = Color.lerp(palette.a, palette.b, (q.x + 1) / 2)!;
      final col = Color.lerp(hue, palette.c, ((q.y + 1) / 2) * 0.55)!;
      dots.add(_Dot(project(q), q.z, size.shortestSide * (0.006 + 0.008 * depth), col.withValues(alpha: 0.18 + 0.5 * depth)));
    }

    // Bunny ears: two soft ellipsoids on pivots above the head that wiggle and perk up.
    if (style == AvatarStyle.bunny) {
      for (final side in const [-1.0, 1.0]) {
        final roll = side * (0.3 + 0.07 * math.sin(t * 2.1 + side) - 0.12 * b.happy - 0.08 * b.listening) + 0.25 * b.thinking;
        final cr = math.cos(roll), sr = math.sin(roll);
        for (final e in _ear) {
          final ex = e.x * cr - e.y * sr, ey = e.x * sr + e.y * cr;
          final q = _rot(_V((side * 0.3 + ex) * breathe, (0.68 + ey) * breathe, e.z - 0.04), yaw + spin, pitch);
          final depth = (q.z + 1) / 2;
          final inner = e.z > 0.03 && e.x.abs() < 0.09 && e.y > 0.12 && e.y < 0.85;
          final col = inner ? palette.c : Color.lerp(palette.a, palette.b, (q.x + 1) / 2)!;
          dots.add(_Dot(project(q), q.z, size.shortestSide * (0.006 + 0.008 * depth), col.withValues(alpha: (inner ? 0.35 : 0.18) + 0.5 * depth)));
        }
      }
    }

    // Eyes.
    final blinkPhase = t % 4.3;
    var open = blinkPhase < 0.16 ? ((blinkPhase - 0.08).abs() / 0.08) : 1.0;
    open = math.max(0.12, open) * (1 - 0.55 * b.happy) * (1 - 0.15 * b.thinking);
    final eyeShiftX = 0.07 * b.thinking + b.look.dx * 0.04;
    final eyeShiftY = 0.07 * b.thinking + 0.03 * b.happy - b.look.dy * 0.03;
    for (final side in const [-1.0, 1.0]) {
      for (var i = -2; i <= 2; i++) {
        for (var j = -3; j <= 3; j++) {
          if ((i * i) / 5.8 + (j * j) / 11.6 > 1) continue;
          final x = side * 0.33 + i * 0.03 + eyeShiftX;
          var y = 0.17 + j * 0.034 * open + eyeShiftY;
          if (b.happy > 0) y += b.happy * (-0.03 * (i * i) / 4);
          final q = _rot(_feature(x, y), yaw, pitch);
          if (q.z > -0.1) dots.add(_Dot(project(q), q.z + 0.05, size.shortestSide * 0.019, feature));
        }
      }
    }

    // Mouth.
    final w = 0.19 + 0.06 * b.happy - 0.07 * b.thinking;
    final curve = 1.6 + 2.2 * b.happy - 1.4 * b.thinking - 3.6 * b.error;
    final mouthX = 0.07 * b.thinking;
    final talk = b.speaking * (0.035 + 0.05 * (0.5 + 0.5 * math.sin(t * 11)) * (0.6 + 0.4 * math.sin(t * 3.1)));
    const n = 11;
    for (var k = 0; k < n; k++) {
      final x = -w + (2 * w) * k / (n - 1);
      final edge = 1 - (x / w) * (x / w);
      final y = -0.27 - curve * (w * w - x * x) * 0.9 + b.thinking * 0.012 * math.sin(t * 4 + k);
      final q = _rot(_feature(x + mouthX, y), yaw, pitch);
      dots.add(_Dot(project(q), q.z + 0.05, size.shortestSide * 0.016, feature));
      if (talk > 0.004 && k > 0 && k < n - 1) {
        final q2 = _rot(_feature(x + mouthX, y - talk * edge * 2.2), yaw, pitch);
        dots.add(_Dot(project(q2), q2.z + 0.05, size.shortestSide * 0.014, feature.withValues(alpha: 0.85)));
      }
    }

    // Saturn's rings: three tilted bands that spin with the head.
    if (style == AvatarStyle.saturn) {
      for (final (radiusK, ringCount, alpha) in const [(1.08, 46, 0.55), (1.2, 54, 0.4), (1.32, 60, 0.28)]) {
        for (var k = 0; k < ringCount; k++) {
          final a = (k / ringCount) * math.pi * 2 + t * (0.5 + b.thinking * 1.8);
          final q = _rot(_rot(_V(math.cos(a) * radiusK, 0, math.sin(a) * radiusK), 0, 0.38), yaw * 0.6, pitch * 0.6);
          final depth = (q.z + radiusK) / (2 * radiusK);
          final col = Color.lerp(palette.a, palette.c, k / ringCount)!;
          dots.add(_Dot(project(q), q.z, size.shortestSide * (0.005 + 0.007 * depth), col.withValues(alpha: alpha * (0.4 + 0.6 * depth))));
        }
      }
    }

    // Orbit ring while thinking.
    if (b.thinking > 0.02) {
      const ringN = 22;
      for (var k = 0; k < ringN; k++) {
        final a = (k / ringN) * math.pi * 2 + t * 2.4;
        final ring = _rot(_V(math.cos(a) * 1.32, 0, math.sin(a) * 1.32), 0, 0.42);
        final q = _rot(ring, 0.2, 0);
        final depth = (q.z + 1.32) / 2.64;
        final col = Color.lerp(palette.a, palette.c, k / ringN)!;
        dots.add(_Dot(project(q), q.z, size.shortestSide * (0.007 + 0.009 * depth),
            col.withValues(alpha: b.thinking * (0.3 + 0.6 * depth))));
      }
    }

    dots.sort((a, c) => a.z.compareTo(c.z));
    for (final d in dots) {
      _paint.color = d.color;
      canvas.drawCircle(d.pos, d.radius, _paint);
    }

    // Thought dots rising to the upper right.
    if (b.thinking > 0.02) {
      for (var k = 0; k < 3; k++) {
        final pulse = 0.5 + 0.5 * math.sin(t * 5 - k * 0.9);
        final pos = center + Offset(radius * (0.95 + k * 0.22), -radius * (0.95 + k * 0.2));
        _paint.color = palette.b.withValues(alpha: b.thinking * (0.35 + 0.65 * pulse));
        canvas.drawCircle(pos, size.shortestSide * (0.012 + k * 0.006) * (0.8 + 0.3 * pulse), _paint);
      }
    }
  }

  @override
  bool shouldRepaint(DotFacePainter old) => old.palette != palette || old.feature != feature || old.style != style;
}

/// Tiny face used for message avatars and lists.
class DotFaceAvatar extends StatelessWidget {
  const DotFaceAvatar({super.key, this.mood = FaceMood.idle, this.palette = DotPalette.aurora, this.size = 36, this.style = AvatarStyle.sphere});
  final FaceMood mood;
  final DotPalette palette;
  final double size;
  final AvatarStyle style;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        // Only animate while there is something to show (thinking, speaking, error).
        child: DotFace(size: size, mood: mood, palette: palette, followPointer: false, style: style, animate: mood != FaceMood.idle && mood != FaceMood.happy),
      );
}

/// A built-in 3D AI-agent avatar (shape + colour theme), stored on the profile as
/// "agent:<style>:<palette>". Users without a photo get a random one, stable per account.
class AgentAvatarSpec {
  const AgentAvatarSpec(this.style, this.palette);
  final AvatarStyle style;
  final String palette;

  String get value => 'agent:${style.name}:$palette';
  DotPalette get colors => DotPalette.of(palette);

  static AgentAvatarSpec? parse(String? v) {
    if (v == null || !v.startsWith('agent:')) return null;
    final parts = v.split(':');
    if (parts.length != 3) return null;
    return AgentAvatarSpec(AvatarStyle.of(parts[1]), DotPalette.byName.containsKey(parts[2]) ? parts[2] : 'aurora');
  }

  /// Every shape in every colour theme except graphite.
  static final List<AgentAvatarSpec> gallery = [
    for (final p in DotPalette.byName.keys.where((k) => k != 'graphite'))
      for (final st in AvatarStyle.values) AgentAvatarSpec(st, p),
  ];

  /// Deterministic pick from any string (user id or email), so it never changes on its own.
  static AgentAvatarSpec fromSeed(String seed) {
    var h = 0;
    for (final c in seed.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return gallery[h % gallery.length];
  }

  static AgentAvatarSpec random([AgentAvatarSpec? notThis]) {
    final r = math.Random();
    AgentAvatarSpec s;
    do {
      s = gallery[r.nextInt(gallery.length)];
    } while (notThis != null && s.value == notThis.value);
    return s;
  }
}

/// Round still render of an [AgentAvatarSpec] (no ticker, cheap enough for lists and bars).
class AgentAvatar extends StatelessWidget {
  const AgentAvatar({super.key, required this.spec, this.size = 36, this.animate = false});
  final AgentAvatarSpec spec;
  final double size;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final c = spec.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          center: const Alignment(-0.3, -0.4),
          colors: dark
              ? [Color.lerp(const Color(0xFF1C1C22), c.a, 0.35)!, const Color(0xFF121216)]
              : [Color.lerp(Colors.white, c.c, 0.45)!, Color.lerp(Colors.white, c.a, 0.25)!],
        ),
      ),
      child: OverflowBox(
        maxWidth: size * 1.18,
        maxHeight: size * 1.18,
        child: DotFace(
          size: size * 1.18,
          style: spec.style,
          palette: c,
          followPointer: animate,
          animate: animate,
          pose: (spec.value.hashCode % 50) / 5,
          mood: FaceMood.happy,
        ),
      ),
    );
  }
}
