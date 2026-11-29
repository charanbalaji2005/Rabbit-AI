import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/perf.dart';
import '../core/theme.dart';

/// iOS-style glass appearance: Clear (most transparent), Tinted (more frosted),
/// or Off (Reduce Transparency: solid surfaces, no blur).
enum GlassMode { clear, tinted, off }

class GlassModeController extends Notifier<GlassMode> {
  static const _key = 'glass_mode';
  @override
  GlassMode build() {
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_key);
      if (v != null) state = GlassMode.values.firstWhere((m) => m.name == v, orElse: () => GlassMode.clear);
    });
    return GlassMode.clear;
  }

  Future<void> set(GlassMode m) async {
    state = m;
    (await SharedPreferences.getInstance()).setString(_key, m.name);
  }
}

final glassModeProvider = NotifierProvider<GlassModeController, GlassMode>(GlassModeController.new);

/// App background: plain white (default), or "Mist", a cool grey gradient that lets the
/// glass read like a real frosted slab (as in the Liquid Glass reference).
enum Backdrop { offWhite, mist }

class BackdropController extends Notifier<Backdrop> {
  // v2: Mist became the default (the Liquid Glass look), so earlier saved values reset once.
  static const _key = 'backdrop_v2';
  @override
  Backdrop build() {
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_key);
      if (v != null) state = Backdrop.values.firstWhere((m) => m.name == v, orElse: () => Backdrop.mist);
    });
    return Backdrop.mist;
  }

  Future<void> set(Backdrop b) async {
    state = b;
    (await SharedPreferences.getInstance()).setString(_key, b.name);
  }
}

final backdropProvider = NotifierProvider<BackdropController, Backdrop>(BackdropController.new);

/// Saturation boost applied to what's behind the glass (iOS glass makes colors richer).
ui.ColorFilter _saturate(double s) {
  const r = 0.2126, g = 0.7152, b = 0.0722;
  final i = 1 - s;
  return ui.ColorFilter.matrix(<double>[
    r * i + s, g * i, b * i, 0, 0,
    r * i, g * i + s, b * i, 0, 0,
    r * i, g * i, b * i + s, 0, 0,
    0, 0, 0, 1, 0,
  ]);
}

/// Liquid Glass material: backdrop blur + saturation, a barely-there tint, a specular rim
/// that catches light (and follows the pointer), an inner meniscus highlight along the top
/// edge, and a soft contact shadow.
class LiquidGlass extends ConsumerStatefulWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 26,
    this.padding = EdgeInsets.zero,
    this.blur = 22,
    this.tint,
    this.shadow = true,
    this.interactive = false,
    this.overlay = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;

  /// Floats over other content (menus, panels): denser frost so its text stays readable
  /// where there is no live blur.
  final bool overlay;

  /// Optional tint (e.g. black for prominent buttons). Null = clear glass.
  final Color? tint;
  final bool shadow;

  /// When true the specular highlight follows the pointer.
  final bool interactive;

  @override
  ConsumerState<LiquidGlass> createState() => _LiquidGlassState();
}

class _LiquidGlassState extends ConsumerState<LiquidGlass> {
  final _light = ValueNotifier<Offset>(const Offset(-0.6, -0.9));

  @override
  void dispose() {
    _light.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(glassModeProvider);
    final mist = ref.watch(backdropProvider) == Backdrop.mist;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = BorderRadius.circular(widget.radius);
    final tint = widget.tint;

    final Color fillTop, fillBottom;
    if (tint != null) {
      fillTop = tint.withValues(alpha: math.min(1, tint.a * (mode == GlassMode.off ? 1 : 0.92)));
      fillBottom = tint.withValues(alpha: math.min(1, tint.a * (mode == GlassMode.off ? 1 : 0.78)));
    } else if (mode == GlassMode.off) {
      fillTop = fillBottom = dark ? const Color(0xFF17171A) : Colors.white;
    } else if (mist && !(widget.overlay && lowFx)) {
      // Liquid Glass morphism on the Mist gradient: a clear, slightly milky slab that lets the
      // background through; the rim, bevel and bottom refraction line give it its shape. On a
      // smooth gradient this reads identically with or without a live blur.
      final k = mode == GlassMode.tinted ? 1.7 : 1.0;
      fillTop = Colors.white.withValues(alpha: (dark ? 0.10 : 0.26) * k);
      fillBottom = Colors.white.withValues(alpha: (dark ? 0.06 : 0.20) * k);
    } else {
      // On phones there is no live blur, so the frost is a little denser to keep text readable.
      final k = (mode == GlassMode.tinted ? 1.8 : 1.0) * (lowFx ? 1.9 : 1.0);
      // Frosted slab: brighter at the top, a little milkier toward the bottom.
      fillTop = dark ? Colors.white.withValues(alpha: math.min(0.2, 0.09 * k)) : Colors.white.withValues(alpha: math.min(0.82, 0.34 * k));
      fillBottom = dark ? Colors.white.withValues(alpha: math.min(0.14, 0.045 * k)) : Colors.white.withValues(alpha: math.min(0.7, 0.20 * k));
    }

    Widget surface = CustomPaint(
      foregroundPainter: _SpecularPainter(radius: widget.radius, dark: dark, light: _light, tinted: tint != null, strength: mode == GlassMode.off ? 0.35 : 1, hairline: !mist),
      child: Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          borderRadius: r,
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [fillTop, fillBottom]),
        ),
        child: widget.child,
      ),
    );
    // Live backdrop blur is the single most expensive effect on mobile GPUs: skip it there.
    if (mode != GlassMode.off && !lowFx) {
      final sigma = mode == GlassMode.tinted ? widget.blur * 1.4 : widget.blur;
      surface = BackdropFilter(
        filter: ui.ImageFilter.compose(outer: _saturate(dark ? 1.5 : 1.8), inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror)),
        child: surface,
      );
    }
    surface = RepaintBoundary(child: ClipRRect(borderRadius: r, child: surface));
    if (widget.interactive && !lowFx) {
      surface = MouseRegion(
        onHover: (e) {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          _light.value = Offset(e.localPosition.dx / box.size.width * 2 - 1, e.localPosition.dy / box.size.height * 2 - 1);
        },
        onExit: (_) => _light.value = const Offset(-0.6, -0.9),
        child: surface,
      );
    }
    if (mist && widget.shadow) {
      return CustomPaint(painter: _OuterShadowPainter(radius: widget.radius, dark: dark), child: surface);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: widget.shadow
            ? [
                // Wide soft shadow under the slab, plus a tight contact shadow for thickness.
                BoxShadow(color: const Color(0xFF1E2A33).withValues(alpha: dark ? 0.55 : (mist ? 0.22 : 0.16)), blurRadius: mist ? 46 : 40, offset: const Offset(0, 18), spreadRadius: -10),
                BoxShadow(color: const Color(0xFF1E2A33).withValues(alpha: dark ? 0.35 : 0.10), blurRadius: 4, offset: const Offset(0, 2), spreadRadius: -1),
              ]
            : null,
      ),
      child: surface,
    );
  }
}

class _SpecularPainter extends CustomPainter {
  _SpecularPainter({required this.radius, required this.dark, required this.light, required this.tinted, required this.strength, this.hairline = true}) : super(repaint: light);
  final double radius;
  final bool dark, tinted, hairline;
  final ValueNotifier<Offset> light;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = Radius.circular(radius);
    final outer = RRect.fromRectAndRadius(rect.deflate(0.75), r);
    final l = light.value;
    final angle = math.atan2(l.dy, l.dx);
    final hi = (dark || tinted ? 0.6 : 1.0) * strength;

    // 0. On a light background, a faint dark hairline defines the slab's edge against white.
    if (!dark && !tinted && hairline) {
      canvas.drawRRect(outer.inflate(0.4), Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0xFF1E2A33).withValues(alpha: 0.09 * strength));
    }
    // 1. Outer rim: bright where light hits (top-left), dimmer elsewhere: the slab's polished edge.
    canvas.drawRRect(
      outer,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = SweepGradient(
          transform: GradientRotation(angle),
          colors: [
            Colors.white.withValues(alpha: 0.95 * hi),
            Colors.white.withValues(alpha: 0.35 * hi),
            Colors.white.withValues(alpha: 0.55 * hi),
            Colors.white.withValues(alpha: 0.35 * hi),
            Colors.white.withValues(alpha: 0.95 * hi),
          ],
          stops: const [0, 0.25, 0.5, 0.75, 1],
        ).createShader(rect),
    );

    canvas.save();
    canvas.clipRRect(outer);
    // 2. Bevel: a soft inner glow all around the edge, so the glass has thickness.
    canvas.drawRRect(
      outer.deflate(3),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5)
        ..color = Colors.white.withValues(alpha: (dark ? 0.10 : 0.38) * hi),
    );
    // 3. Inner edge line just inside the rim (the far face of the slab).
    canvas.drawRRect(
      outer.deflate(2.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Colors.white.withValues(alpha: (dark ? 0.12 : 0.45) * hi),
    );
    // 4. Bright refraction line along the bottom edge, like light caught in the glass.
    final bottom = Rect.fromLTWH(radius * 0.6, size.height - 3.2, size.width - radius * 1.2, 1.6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bottom, const Radius.circular(2)),
      Paint()
        ..shader = LinearGradient(colors: [
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: (dark ? 0.35 : 0.95) * hi),
          Colors.white.withValues(alpha: (dark ? 0.35 : 0.95) * hi),
          Colors.white.withValues(alpha: 0),
        ], stops: const [0, 0.15, 0.85, 1])
            .createShader(bottom),
    );
    // 5. Top sheen band, fading down (on Mist a much softer, taller wash, no visible edge).
    final band = hairline ? math.min(26.0, size.height * 0.4) : size.height * 0.55;
    final sheen = hairline ? 0.28 : 0.10;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, band),
      Paint()
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withValues(alpha: (dark ? 0.08 : sheen) * hi), Colors.white.withValues(alpha: 0)])
            .createShader(Rect.fromLTWH(0, 0, size.width, band)),
    );
    // 6. Moving glint following the light source.
    final glint = Offset(size.width * (0.5 + l.dx * 0.42), size.height * (0.5 + l.dy * 0.42));
    final gr = math.max(size.width, size.height) * 0.45;
    canvas.drawCircle(
      glint,
      gr,
      Paint()..shader = RadialGradient(colors: [Colors.white.withValues(alpha: (tinted ? 0.08 : 0.14) * strength), Colors.white.withValues(alpha: 0)]).createShader(Rect.fromCircle(center: glint, radius: gr)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SpecularPainter old) => old.dark != dark || old.radius != radius || old.tinted != tinted || old.strength != strength || old.hairline != hairline;
}

/// Kept for compatibility: every panel in the app is Liquid Glass.
class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child, this.radius = 24, this.padding = EdgeInsets.zero, this.blur = 22, this.opacity, this.shadow = true, this.overlay = false});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final double? opacity;
  final bool shadow;
  final bool overlay;

  @override
  Widget build(BuildContext context) => LiquidGlass(radius: radius, padding: padding, blur: blur, shadow: shadow, interactive: true, overlay: overlay, child: child);
}

/// Jelly press with liquid effects: squashes on touch (wider + shorter) and springs back,
/// a liquid splash spreads from the touch point, and a light sheen sweeps across on hover.
class LiquidPressable extends StatefulWidget {
  const LiquidPressable({super.key, required this.child, this.onTap, this.enabled = true, this.squash = 1, this.radius = 24, this.effects = true});
  final Widget child;
  final VoidCallback? onTap;
  final bool enabled;
  final double squash;
  final double radius;
  final bool effects;
  @override
  State<LiquidPressable> createState() => _LiquidPressableState();
}

class _LiquidPressableState extends State<LiquidPressable> with TickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(vsync: this, value: 0);
  late final AnimationController _splash = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  late final AnimationController _sheen = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  Offset _at = Offset.zero;
  bool _hover = false;
  static const _spring = SpringDescription(mass: 1, stiffness: 520, damping: 18);

  // Hold-and-drag: while a finger is down the control is pulled toward it (rubber band),
  // then it springs back with a soft jelly bounce on release. Uses raw pointer events so it
  // never competes with scrolling or other gestures.
  final _drag = ValueNotifier<Offset>(Offset.zero);
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 520))
    ..addListener(() => _drag.value = _releaseFrom * (1 - Curves.elasticOut.transform(_back.value)));
  Offset _releaseFrom = Offset.zero;
  Offset? _origin;

  static double _rubber(double d) => d.sign * 14 * (1 - 1 / (d.abs() / 46 + 1));

  void _pointerDown(PointerDownEvent e) {
    _back.stop();
    _origin = e.localPosition;
  }

  void _pointerMove(PointerMoveEvent e) {
    final o = _origin;
    if (o == null || _reduce) return;
    final d = e.localPosition - o;
    _drag.value = Offset(_rubber(d.dx), _rubber(d.dy));
  }

  void _pointerUp(PointerEvent _) {
    _origin = null;
    if (_drag.value == Offset.zero) return;
    _releaseFrom = _drag.value;
    _back.forward(from: 0);
  }

  bool get _reduce => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  void _to(double target) {
    if (_reduce) {
      _c.value = target;
      return;
    }
    _c.animateWith(SpringSimulation(_spring, _c.value, target, _c.velocity));
  }

  @override
  void dispose() {
    _c.dispose();
    _splash.dispose();
    _sheen.dispose();
    _back.dispose();
    _drag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.enabled && widget.onTap != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget content = widget.child;
    if (widget.effects && on) {
      content = Stack(children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(widget.radius),
              child: CustomPaint(painter: _LiquidFxPainter(_splash, _sheen, () => _at, dark)),
            ),
          ),
        ),
      ]);
    }
    return MouseRegion(
      cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) {
        setState(() => _hover = true);
        if (on && !_reduce) _sheen.forward(from: 0);
      },
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on
            ? (d) {
                _at = d.localPosition;
                if (!_reduce) _splash.forward(from: 0);
                _to(1);
              }
            : null,
        onTapCancel: () => _to(0),
        onTapUp: on
            ? (_) {
                _to(0);
                HapticFeedback.selectionClick();
                widget.onTap!();
              }
            : null,
        child: Listener(
          onPointerDown: on ? _pointerDown : null,
          onPointerMove: on ? _pointerMove : null,
          onPointerUp: on ? _pointerUp : null,
          onPointerCancel: on ? _pointerUp : null,
          child: AnimatedBuilder(
            animation: Listenable.merge([_c, _drag]),
            builder: (context, child) {
              final p = _c.value * widget.squash;
              final lift = _hover && on ? 1.015 : 1.0;
              final d = _drag.value;
              return Transform.translate(
                offset: d,
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.diagonal3Values(lift * (1 + 0.045 * p), lift * (1 - 0.07 * p), 1)..rotateZ(d.dx * 0.0035),
                  child: child,
                ),
              );
            },
            child: content,
          ),
        ),
      ),
    );
  }
}

class _LiquidFxPainter extends CustomPainter {
  _LiquidFxPainter(this.splash, this.sheen, this.at, this.dark) : super(repaint: Listenable.merge([splash, sheen]));
  final Animation<double> splash, sheen;
  final Offset Function() at;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final s = splash.value;
    if (s > 0 && s < 1) {
      final r = (size.longestSide * 1.2) * Curves.easeOutCubic.transform(s);
      final o = at();
      canvas.drawCircle(
        o,
        r,
        Paint()
          ..shader = RadialGradient(colors: [
            Colors.white.withValues(alpha: (dark ? 0.18 : 0.42) * (1 - s)),
            Colors.white.withValues(alpha: (dark ? 0.08 : 0.18) * (1 - s)),
            Colors.white.withValues(alpha: 0),
          ], stops: const [0, 0.7, 1])
              .createShader(Rect.fromCircle(center: o, radius: math.max(r, 1))),
      );
      // A thin bright ring at the wave front, like a liquid ripple.
      canvas.drawCircle(o, r * 0.92, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: (dark ? 0.25 : 0.55) * (1 - s)));
    }
    final h = sheen.value;
    if (h > 0 && h < 1) {
      final x = -size.width * 0.6 + (size.width * 2.2) * Curves.easeInOutCubic.transform(h);
      final rect = Rect.fromLTWH(x - size.width * 0.35, 0, size.width * 0.35, size.height);
      canvas.save();
      canvas.translate(0, 0);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: dark ? 0.12 : 0.38),
            Colors.white.withValues(alpha: 0),
          ], transform: const GradientRotation(0.35))
              .createShader(rect),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_LiquidFxPainter old) => old.dark != dark;
}

/// Animated icon: springs and tilts on hover and tap, glows when [active].
class LiquidIcon extends StatefulWidget {
  const LiquidIcon(this.icon, {super.key, this.size = 22, this.color, this.active = false, this.tilt = -0.14});
  final IconData icon;
  final double size;
  final Color? color;
  final bool active;
  final double tilt;
  @override
  State<LiquidIcon> createState() => _LiquidIconState();
}

class _LiquidIconState extends State<LiquidIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(vsync: this, value: 0);
  static const _spring = SpringDescription(mass: 1, stiffness: 420, damping: 12);

  void _kick(double to) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    _c.animateWith(SpringSimulation(_spring, _c.value, to, _c.velocity));
  }

  @override
  void didUpdateWidget(LiquidIcon old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      _c.value = 0.9;
      _kick(0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? IconTheme.of(context).color;
    return MouseRegion(
      onEnter: (_) => _kick(1),
      onExit: (_) => _kick(0),
      child: Listener(
        onPointerDown: (_) {
          _c.value = 1.3;
          _kick(0);
        },
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) => Transform.rotate(
            angle: widget.tilt * _c.value,
            child: Transform.scale(scale: 1 + 0.16 * _c.value, child: child),
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: widget.active ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.35), blurRadius: 14)] : const [],
            ),
            child: Icon(widget.icon, size: widget.size, color: widget.active ? NxColors.indigo : color),
          ),
        ),
      ),
    );
  }
}

/// Icon button with glass hover halo, liquid press and an animated icon.
class LiquidIconButton extends StatefulWidget {
  const LiquidIconButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.active = false, this.color, this.size = 40});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;
  final Color? color;
  final double size;
  @override
  State<LiquidIconButton> createState() => _LiquidIconButtonState();
}

class _LiquidIconButtonState extends State<LiquidIconButton> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: LiquidPressable(
            onTap: widget.onPressed,
            radius: widget.size / 2,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: widget.size,
              height: widget.size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (_hover || widget.active) ? (dark ? Colors.white.withValues(alpha: 0.08) : Colors.white.withValues(alpha: 0.7)) : Colors.transparent,
                border: Border.all(color: (_hover || widget.active) ? Colors.white.withValues(alpha: dark ? 0.15 : 0.9) : Colors.transparent),
              ),
              child: Opacity(
                opacity: widget.onPressed == null ? 0.4 : 1,
                child: LiquidIcon(widget.icon, size: 22, active: widget.active, color: widget.color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The send button: a gradient liquid orb with an always-visible white arrow; while a
/// reply streams it becomes a stop square inside a spinning ring.
class SendOrb extends StatefulWidget {
  const SendOrb({super.key, required this.streaming, required this.enabled, required this.onSend, required this.onStop});
  final bool streaming, enabled;
  final VoidCallback onSend, onStop;
  @override
  State<SendOrb> createState() => _SendOrbState();
}

class _SendOrbState extends State<SendOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didUpdateWidget(SendOrb old) {
    super.didUpdateWidget(old);
    if (widget.streaming && !_spin.isAnimating) _spin.repeat();
    if (!widget.streaming && _spin.isAnimating) _spin.stop();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.streaming || widget.enabled;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: widget.streaming ? 'Stop generating' : 'Send',
      child: Semantics(
        button: true,
        label: widget.streaming ? 'Stop generating' : 'Send',
        child: LiquidPressable(
          onTap: widget.streaming ? widget.onStop : (widget.enabled ? widget.onSend : null),
          radius: 22,
          child: SizedBox.square(
            dimension: 42,
            child: Stack(alignment: Alignment.center, children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: active
                      ? const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple, NxColors.teal])
                      : LinearGradient(colors: dark ? [const Color(0xFF2A2A30), const Color(0xFF202026)] : [const Color(0xFFE7E6EA), const Color(0xFFDCDBE0)]),
                  boxShadow: active ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.4), blurRadius: 16, offset: const Offset(0, 6))] : const [],
                  border: Border.all(color: Colors.white.withValues(alpha: active ? 0.55 : (dark ? 0.12 : 0.9)), width: 1.2),
                ),
              ),
              // Specular top highlight for the glass-orb look.
              Positioned(
                top: 4,
                child: Container(
                  width: 24,
                  height: 10,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withValues(alpha: 0.55), Colors.white.withValues(alpha: 0)])),
                ),
              ),
              if (widget.streaming)
                RotationTransition(
                  turns: _spin,
                  child: const SizedBox.square(dimension: 40, child: CircularProgressIndicator(strokeWidth: 2, value: 0.28, color: Colors.white)),
                ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                transitionBuilder: (c, a) => ScaleTransition(scale: a, child: RotationTransition(turns: Tween(begin: 0.25, end: 0.0).animate(a), child: c)),
                child: widget.streaming
                    ? Container(key: const ValueKey('stop'), width: 13, height: 13, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(3)))
                    : Icon(Icons.arrow_upward_rounded, key: const ValueKey('send'), size: 22, color: active ? Colors.white : (dark ? Colors.white54 : const Color(0xFF8A8890))),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

enum DepthVariant { dark, light, glass, danger }

/// Liquid Glass button. `dark` is the prominent tinted style; `light`/`glass` are clear glass.
class DepthButton extends StatelessWidget {
  const DepthButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.variant = DepthVariant.dark,
    this.height = 50,
    this.radius,
    this.expand = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 22),
    this.tooltip,
    this.semanticLabel,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final DepthVariant variant;
  final double height;
  final double? radius;
  final bool expand;
  final EdgeInsets padding;
  final String? tooltip;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final enabled = onPressed != null;
    final (Color? tint, Color fg) = switch (variant) {
      DepthVariant.dark => dark ? (Colors.white.withValues(alpha: 0.92), Colors.black) : (const Color(0xFF0A0A0C).withValues(alpha: 0.86), Colors.white),
      DepthVariant.danger => (const Color(0xFFD9443A).withValues(alpha: 0.88), Colors.white),
      _ => (null, dark ? Colors.white : Colors.black),
    };
    Widget w = AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: enabled ? 1 : 0.45,
      child: SizedBox(
        height: height,
        width: expand ? double.infinity : null,
        child: LiquidGlass(
          radius: radius ?? height / 2,
          tint: tint,
          blur: 16,
          interactive: true,
          child: Padding(
            padding: padding,
            child: Center(
              widthFactor: 1,
              child: DefaultTextStyle.merge(
                style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 15, letterSpacing: -0.1),
                child: IconTheme.merge(data: IconThemeData(color: fg, size: 20), child: child),
              ),
            ),
          ),
        ),
      ),
    );
    w = LiquidPressable(onTap: onPressed, radius: radius ?? height / 2, child: w);
    w = Semantics(button: true, enabled: enabled, label: semanticLabel, child: w);
    return tooltip != null ? Tooltip(message: tooltip!, child: w) : w;
  }
}

/// Hero call-to-action: a living brand-gradient pill. The gradient flows continuously, a light
/// sheen sweeps across every few seconds, a soft glow breathes underneath, the trailing arrow
/// nudges forward in its own glass bubble, the label slides when it changes, and the whole
/// pill squashes like jelly on press (via [LiquidPressable]).
class GlowCta extends StatefulWidget {
  const GlowCta({
    super.key,
    required this.onPressed,
    required this.label,
    this.height = 56,
    this.loading = false,
    this.icon = Icons.arrow_forward_rounded,
    this.leading,
    this.expand = true,
  });
  final VoidCallback? onPressed;
  final String label;
  final double height;
  final bool loading;
  final IconData? icon;
  final Widget? leading;
  final bool expand;
  @override
  State<GlowCta> createState() => _GlowCtaState();
}

class _GlowCtaState extends State<GlowCta> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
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

  static double _seg(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null && !widget.loading;
    final h = widget.height;
    final label = AnimatedSwitcher(
      duration: const Duration(milliseconds: 380),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (c, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.6), end: Offset.zero).animate(a), child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(a), child: c)),
      ),
      child: widget.loading
          ? const SizedBox.square(key: ValueKey('loading'), dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
          : Row(key: ValueKey(widget.label), mainAxisSize: MainAxisSize.min, children: [
              if (widget.leading != null) ...[widget.leading!, const SizedBox(width: 10)],
              // Long labels on narrow screens shrink with an ellipsis instead of overflowing.
              Flexible(
                child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16.5, letterSpacing: -0.1)),
              ),
            ]),
    );

    final pill = AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        final breathe = 0.5 + 0.5 * math.sin(t * math.pi * 2);
        final sweep = Curves.easeInOutCubic.transform(_seg(t, 0.55, 0.95));
        final nudge = math.sin(_seg(t, 0.0, 0.3) * math.pi * 2) * 5;
        return Container(
          height: h,
          width: widget.expand ? double.infinity : null,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(h / 2),
            gradient: LinearGradient(
              colors: const [NxColors.indigo, NxColors.purple, NxColors.teal],
              begin: Alignment(-1 - 4 * t, -0.3),
              end: Alignment(1 - 4 * t, 0.3),
              tileMode: TileMode.mirror,
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.38), width: 1.2),
            boxShadow: enabled
                ? [
                    BoxShadow(color: NxColors.purple.withValues(alpha: 0.26 + 0.16 * breathe), blurRadius: 18 + 12 * breathe, spreadRadius: -2, offset: const Offset(0, 10)),
                    BoxShadow(color: NxColors.teal.withValues(alpha: 0.12 * breathe), blurRadius: 30, spreadRadius: -6, offset: const Offset(0, 16)),
                  ]
                : const [],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(h / 2),
            child: Stack(children: [
              // Glossy top highlight.
              Positioned(
                left: h * 0.4,
                right: h * 0.4,
                top: 2,
                height: h * 0.42,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(h),
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withValues(alpha: 0.32), Colors.white.withValues(alpha: 0)]),
                  ),
                ),
              ),
              // Sweeping sheen.
              if (enabled && sweep > 0 && sweep < 1)
                Positioned.fill(
                  child: FractionalTranslation(
                    translation: Offset(-1 + 2.2 * sweep, 0),
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.skewX(-0.4),
                      child: FractionallySizedBox(
                        widthFactor: 0.28,
                        alignment: Alignment.center,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: 0.42), Colors.white.withValues(alpha: 0)]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: widget.expand ? h * 0.5 : h * 0.42),
                child: Row(mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min, children: [
                  if (widget.expand && widget.icon != null) SizedBox(width: h - 18),
                  if (widget.expand) Expanded(child: Center(child: label)) else label,
                  if (widget.icon != null && !widget.loading) ...[
                    if (!widget.expand) const SizedBox(width: 12),
                    Transform.translate(
                      offset: Offset(enabled ? nudge : 0, 0),
                      child: Container(
                        width: h - 18,
                        height: h - 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.22),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.45)),
                        ),
                        child: Icon(widget.icon, color: Colors.white, size: 20),
                      ),
                    ),
                  ] else if (widget.expand && widget.icon != null)
                    SizedBox(width: h - 18),
                ]),
              ),
            ]),
          ),
        );
      },
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 220),
        opacity: widget.onPressed == null ? 0.5 : 1,
        child: LiquidPressable(onTap: enabled ? widget.onPressed : null, radius: h / 2, squash: 0.8, child: pill),
      ),
    );
  }
}

/// Round clear-glass control (menu, avatar, theme toggle, scroll-to-bottom).
class DepthCircle extends StatelessWidget {
  const DepthCircle({super.key, required this.child, required this.onTap, required this.tooltip, this.size = 48});
  final Widget child;
  final VoidCallback onTap;
  final String tooltip;
  final double size;

  @override
  Widget build(BuildContext context) => DepthButton(
        onPressed: onTap,
        variant: DepthVariant.glass,
        height: size,
        radius: size / 2,
        padding: EdgeInsets.zero,
        tooltip: tooltip,
        semanticLabel: tooltip,
        child: SizedBox(width: size, child: Center(child: child)),
      );
}

/// App background. Off-white is the plain original; Mist is a cool grey gradient with a
/// soft top highlight (like the Liquid Glass reference) so glass edges and frost are visible.
class AmbientBackground extends ConsumerWidget {
  const AmbientBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mist = ref.watch(backdropProvider) == Backdrop.mist;
    final decoration = !mist
        ? BoxDecoration(color: context.nx.bg)
        : BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.1, -1.05),
              radius: 1.5,
              colors: dark ? const [Color(0xFF2A3138), Color(0xFF151A1F), Color(0xFF0A0D10)] : const [Color(0xFFDCE4E8), Color(0xFFBAC5CB), Color(0xFF97A4AC)],
              stops: const [0, 0.55, 1],
            ),
          );
    return AnimatedContainer(duration: const Duration(milliseconds: 520), curve: Curves.easeInOutCubic, decoration: decoration, child: child);
  }
}

/// Animated sun ⇄ moon toggle in a glass circle.
class ThemeToggle extends ConsumerWidget {
  const ThemeToggle({super.key, required this.mode, required this.onChanged, this.size = 48});
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DepthCircle(
      size: size,
      tooltip: dark ? 'Switch to light mode' : 'Switch to dark mode',
      onTap: () => onChanged(dark ? ThemeMode.light : ThemeMode.dark),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 500),
        switchInCurve: Curves.easeOutBack,
        transitionBuilder: (child, a) => RotationTransition(
          turns: Tween(begin: -0.35, end: 0.0).animate(a),
          child: ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: child)),
        ),
        child: Icon(dark ? Icons.dark_mode_rounded : Icons.light_mode_rounded, key: ValueKey(dark), size: 22, color: dark ? const Color(0xFFE5E7FF) : const Color(0xFFF59E0B)),
      ),
    );
  }
}


/// Soft drop shadow painted only outside the rounded slab: under clear glass a regular
/// BoxShadow would show through and make the glass look darker than its surroundings.
class _OuterShadowPainter extends CustomPainter {
  _OuterShadowPainter({required this.radius, required this.dark});
  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius));
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect((Offset.zero & size).inflate(80)), Path()..addRRect(rrect)));
    canvas.drawRRect(
      rrect.shift(const Offset(0, 14)).deflate(6),
      Paint()
        ..color = const Color(0xFF1E2A33).withValues(alpha: dark ? 0.5 : 0.18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
    );
    canvas.drawRRect(
      rrect.shift(const Offset(0, 1.5)),
      Paint()
        ..color = const Color(0xFF1E2A33).withValues(alpha: dark ? 0.3 : 0.08)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterShadowPainter old) => old.radius != radius || old.dark != dark;
}

/// One option in a [GlassMenuButton].
class GlassMenuItem<T> {
  const GlassMenuItem({required this.value, required this.icon, required this.label, this.subtitle, this.destructive = false, this.accent = false, this.dividerBefore = false});
  final T value;
  final IconData icon;
  final String label;
  final String? subtitle;
  final bool destructive;

  /// Highlight with the brand gradient (e.g. new or featured actions).
  final bool accent;
  final bool dividerBefore;
}

/// More-options button that opens a Liquid Glass menu anchored to it: the page behind dims and
/// blurs, the panel springs out of the button corner, items cascade in, a glass highlight follows
/// the pointer, and it flips upward when there is no room below.
class GlassMenuButton<T> extends StatelessWidget {
  const GlassMenuButton({super.key, required this.items, required this.onSelected, this.tooltip = 'More options', this.icon = Icons.more_vert_rounded});
  final List<GlassMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final IconData icon;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    HapticFeedback.selectionClick();
    final v = await showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 380),
      pageBuilder: (ctx, a, _) => _GlassMenu<T>(items: items, anchor: anchor, animation: a),
    );
    if (v != null) onSelected(v);
  }

  @override
  Widget build(BuildContext context) => Builder(
        builder: (context) => LiquidIconButton(icon: icon, tooltip: tooltip, onPressed: () => _open(context)),
      );
}

class _GlassMenu<T> extends StatefulWidget {
  const _GlassMenu({required this.items, required this.anchor, required this.animation, this.width, this.selected});
  final List<GlassMenuItem<T>> items;
  final Rect anchor;
  final Animation<double> animation;

  /// Menu width; defaults to a compact 248. Select fields pass their own width.
  final double? width;

  /// Marks the current choice with a check (select fields).
  final T? selected;
  @override
  State<_GlassMenu<T>> createState() => _GlassMenuState<T>();
}

class _GlassMenuState<T> extends State<_GlassMenu<T>> {
  int? _hover;
  static const _itemH = 50.0;
  double get _width => widget.width ?? 248.0;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final screen = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final h = widget.items.length * _itemH + widget.items.where((i) => i.dividerBefore).length * 9 + 12;
    final below = screen.height - pad.bottom - widget.anchor.bottom - 12;
    final up = below < h && widget.anchor.top - pad.top > below;
    final left = (widget.anchor.right - _width).clamp(12.0, screen.width - _width - 12);
    final top = up ? (widget.anchor.top - h - 4).clamp(pad.top + 8, screen.height) : widget.anchor.bottom + 4;
    final a = CurvedAnimation(parent: widget.animation, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
    return Stack(children: [
      // Dim + blur behind the menu; tap to dismiss.
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).pop(),
          child: AnimatedBuilder(
            animation: widget.animation,
            builder: (context, _) => BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 6 * widget.animation.value, sigmaY: 6 * widget.animation.value),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.12 * widget.animation.value)),
            ),
          ),
        ),
      ),
      Positioned(
        left: left,
        top: top,
        width: _width,
        child: AnimatedBuilder(
          animation: a,
          builder: (context, child) => Opacity(
            opacity: widget.animation.value.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: 0.6 + 0.4 * a.value,
              alignment: up ? Alignment.bottomRight : Alignment.topRight,
              child: child,
            ),
          ),
          child: LiquidGlass(
            radius: 22,
            blur: 26,
            overlay: true,
            interactive: true,
            padding: const EdgeInsets.all(6),
            child: Material(
              type: MaterialType.transparency,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (i, item) in widget.items.indexed) ...[
                  if (item.dividerBefore) Padding(padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10), child: Divider(height: 1, color: nx.border.withValues(alpha: 0.7))),
                  _cascade(i, _item(context, i, item)),
                ],
              ]),
            ),
          ),
        ),
      ),
    ]);
  }

  /// Items slide in one after another as the panel opens.
  Widget _cascade(int i, Widget child) => AnimatedBuilder(
        animation: widget.animation,
        builder: (context, c) {
          final t = Curves.easeOutCubic.transform(((widget.animation.value - i * 0.06) / 0.6).clamp(0.0, 1.0));
          return Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 10 * (1 - t)), child: c));
        },
        child: child,
      );

  Widget _item(BuildContext context, int i, GlassMenuItem<T> item) {
    final nx = context.nx;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = item.destructive ? nx.danger : nx.ink;
    final on = _hover == i;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = i),
      onExit: (_) => setState(() => _hover = null),
      child: LiquidPressable(
        radius: 16,
        squash: 0.5,
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).pop(item.value);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: _itemH,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: on ? (item.destructive ? nx.danger.withValues(alpha: 0.1) : Colors.white.withValues(alpha: dark ? 0.1 : 0.6)) : Colors.transparent,
            border: Border.all(color: on ? Colors.white.withValues(alpha: dark ? 0.14 : 0.9) : Colors.transparent),
          ),
          child: Row(children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: item.accent ? const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple, NxColors.teal]) : null,
                color: item.accent ? null : (item.destructive ? nx.danger.withValues(alpha: 0.1) : nx.ink.withValues(alpha: 0.06)),
              ),
              child: Icon(item.icon, size: 17, color: item.accent ? Colors.white : color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: color)),
                if (item.subtitle != null)
                  Text(item.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: nx.muted)),
              ]),
            ),
            if (widget.selected != null && widget.selected == item.value)
              const Padding(padding: EdgeInsets.only(left: 8), child: Icon(Icons.check_circle_rounded, size: 20, color: NxColors.purple)),
          ]),
        ),
      ),
    );
  }
}

/// Glass replacement for DropdownButtonFormField: shows the current choice (icon, label, subtitle)
/// in a frosted field with a floating label; tapping opens the Liquid Glass menu at the field's
/// width with a check on the current option. The chevron flips while the menu is open.
class GlassSelectField<T> extends StatefulWidget {
  const GlassSelectField({super.key, required this.label, required this.items, required this.value, required this.onChanged});
  final String label;
  final List<GlassMenuItem<T>> items;
  final T value;
  final ValueChanged<T> onChanged;
  @override
  State<GlassSelectField<T>> createState() => _GlassSelectFieldState<T>();
}

class _GlassSelectFieldState<T> extends State<GlassSelectField<T>> {
  bool _open = false;

  Future<void> _pick() async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    HapticFeedback.selectionClick();
    setState(() => _open = true);
    final v = await showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 380),
      pageBuilder: (ctx, a, _) => _GlassMenu<T>(items: widget.items, anchor: anchor, animation: a, width: anchor.width, selected: widget.value),
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (v != null && v != widget.value) widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final current = widget.items.where((i) => i.value == widget.value).firstOrNull ?? widget.items.first;
    return Semantics(
      button: true,
      label: '${widget.label}: ${current.label}',
      child: LiquidPressable(
        onTap: _pick,
        radius: 18,
        squash: 0.4,
        child: Stack(clipBehavior: Clip.none, children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: nx.surface.withValues(alpha: 0.6),
              border: Border.all(color: _open ? NxColors.purple : nx.borderStrong, width: _open ? 1.6 : 1),
              boxShadow: _open ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.22), blurRadius: 16)] : const [],
            ),
            child: Row(children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: current.accent ? const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple, NxColors.teal]) : null,
                  color: current.accent ? null : nx.ink.withValues(alpha: 0.06),
                ),
                child: Icon(current.icon, size: 18, color: current.accent ? Colors.white : nx.ink),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  // Left-aligned next to the icon (the default layout centres the label).
                  layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, if (cur != null) cur]),
                  transitionBuilder: (c, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(a), child: c)),
                  child: Column(
                    key: ValueKey(current.value),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(current.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: nx.ink)),
                      if (current.subtitle != null)
                        Text(current.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: nx.muted)),
                    ],
                  ),
                ),
              ),
              AnimatedRotation(
                turns: _open ? 0.5 : 0,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutBack,
                child: Icon(Icons.keyboard_arrow_down_rounded, color: nx.muted),
              ),
            ]),
          ),
          // Floating label, like an outlined text field.
          Positioned(
            left: 14,
            top: -9,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(color: nx.bg, borderRadius: BorderRadius.circular(6)),
              child: Text(widget.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _open ? NxColors.purple : nx.muted)),
            ),
          ),
        ]),
      ),
    );
  }
}
