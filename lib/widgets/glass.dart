import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const _key = 'backdrop';
  @override
  Backdrop build() {
    SharedPreferences.getInstance().then((p) {
      final v = p.getString(_key);
      if (v != null) state = Backdrop.values.firstWhere((m) => m.name == v, orElse: () => Backdrop.offWhite);
    });
    return Backdrop.offWhite;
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
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;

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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = BorderRadius.circular(widget.radius);
    final tint = widget.tint;

    final Color fillTop, fillBottom;
    if (tint != null) {
      fillTop = tint.withValues(alpha: math.min(1, tint.a * (mode == GlassMode.off ? 1 : 0.92)));
      fillBottom = tint.withValues(alpha: math.min(1, tint.a * (mode == GlassMode.off ? 1 : 0.78)));
    } else if (mode == GlassMode.off) {
      fillTop = fillBottom = dark ? const Color(0xFF17171A) : Colors.white;
    } else {
      final k = mode == GlassMode.tinted ? 1.8 : 1.0;
      // Frosted slab: brighter at the top, a little milkier toward the bottom.
      fillTop = dark ? Colors.white.withValues(alpha: 0.09 * k) : Colors.white.withValues(alpha: 0.34 * k);
      fillBottom = dark ? Colors.white.withValues(alpha: 0.045 * k) : Colors.white.withValues(alpha: 0.20 * k);
    }

    Widget surface = CustomPaint(
      foregroundPainter: _SpecularPainter(radius: widget.radius, dark: dark, light: _light, tinted: tint != null, strength: mode == GlassMode.off ? 0.35 : 1),
      child: Container(
        padding: widget.padding,
        decoration: BoxDecoration(
          borderRadius: r,
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [fillTop, fillBottom]),
        ),
        child: widget.child,
      ),
    );
    if (mode != GlassMode.off) {
      final sigma = mode == GlassMode.tinted ? widget.blur * 1.4 : widget.blur;
      surface = BackdropFilter(
        filter: ui.ImageFilter.compose(outer: _saturate(dark ? 1.5 : 1.8), inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror)),
        child: surface,
      );
    }
    surface = ClipRRect(borderRadius: r, child: surface);
    if (widget.interactive) {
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
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: widget.shadow
            ? [
                // Wide soft shadow under the slab, plus a tight contact shadow for thickness.
                BoxShadow(color: const Color(0xFF1E2A33).withValues(alpha: dark ? 0.55 : 0.16), blurRadius: 40, offset: const Offset(0, 18), spreadRadius: -10),
                BoxShadow(color: const Color(0xFF1E2A33).withValues(alpha: dark ? 0.35 : 0.10), blurRadius: 4, offset: const Offset(0, 2), spreadRadius: -1),
              ]
            : null,
      ),
      child: surface,
    );
  }
}

class _SpecularPainter extends CustomPainter {
  _SpecularPainter({required this.radius, required this.dark, required this.light, required this.tinted, required this.strength}) : super(repaint: light);
  final double radius;
  final bool dark, tinted;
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
    if (!dark && !tinted) {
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
    // 5. Top sheen band, fading down.
    final band = math.min(26.0, size.height * 0.4);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, band),
      Paint()
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white.withValues(alpha: (dark ? 0.08 : 0.28) * hi), Colors.white.withValues(alpha: 0)])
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
  bool shouldRepaint(_SpecularPainter old) => old.dark != dark || old.radius != radius || old.tinted != tinted || old.strength != strength;
}

/// Kept for compatibility: every panel in the app is Liquid Glass.
class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child, this.radius = 24, this.padding = EdgeInsets.zero, this.blur = 22, this.opacity, this.shadow = true});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final double? opacity;
  final bool shadow;

  @override
  Widget build(BuildContext context) => LiquidGlass(radius: radius, padding: padding, blur: blur, shadow: shadow, interactive: true, child: child);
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
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            final p = _c.value * widget.squash;
            final lift = _hover && on ? 1.015 : 1.0;
            return Transform(
              alignment: Alignment.center,
              transform: Matrix4.diagonal3Values(lift * (1 + 0.045 * p), lift * (1 - 0.07 * p), 1),
              child: child,
            );
          },
          child: content,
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
              colors: dark ? const [Color(0xFF2A3138), Color(0xFF151A1F), Color(0xFF0A0D10)] : const [Color(0xFFEEF2F4), Color(0xFFD3DBE0), Color(0xFFAEB9C0)],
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
