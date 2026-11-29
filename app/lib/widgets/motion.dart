import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../core/perf.dart';
import '../core/theme.dart';

bool _reduced(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;

/// Entrance: fade + rise + un-blur + settle, staggered by [index]. Plays once per widget.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child, this.index = 0, this.offset = 16, this.delay = Duration.zero});
  final Widget child;
  final int index;
  final double offset;
  final Duration delay;
  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 620));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.isCompleted || _timer != null) return;
    if (_reduced(context)) {
      _c.value = 1;
      return;
    }
    _timer = Timer(widget.delay + Duration(milliseconds: 45 * widget.index.clamp(0, 12)), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        builder: (context, child) {
          final v = _t.value;
          if (v >= 1) return child!;
          final blur = lowFx ? 0.0 : (1 - v) * 6;
          return Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(0, widget.offset * (1 - v)),
              child: Transform.scale(
                scale: 0.97 + 0.03 * v,
                child: blur > 0.3 ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: child) : child,
              ),
            ),
          );
        },
        child: widget.child,
      );
}

/// Counts up to [value] whenever it changes.
class AnimatedCount extends StatelessWidget {
  const AnimatedCount(this.value, {super.key, this.style, this.suffix = '', this.decimals = 0});
  final num value;
  final TextStyle? style;
  final String suffix;
  final int decimals;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: value.toDouble()),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => Text('${v.toStringAsFixed(decimals)}$suffix', style: style),
      );
}

/// Progress bar that animates to its value.
class AnimatedBar extends StatelessWidget {
  const AnimatedBar({super.key, required this.value, this.color, this.height = 6});
  final double value;
  final Color? color;
  final double height;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: value.clamp(0, 1)),
          duration: const Duration(milliseconds: 1000),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => LinearProgressIndicator(value: v, minHeight: height, color: color, backgroundColor: context.nx.raised.withValues(alpha: 0.6)),
        ),
      );
}

/// Shimmering skeleton used for every loading state.
class ShimmerBars extends StatefulWidget {
  const ShimmerBars({super.key, this.lines = 3});
  final int lines;
  @override
  State<ShimmerBars> createState() => _ShimmerBarsState();
}

class _ShimmerBarsState extends State<ShimmerBars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment(-1.5 + 3 * _c.value, 0),
          end: Alignment(-0.5 + 3 * _c.value, 0),
          colors: [nx.raised, Colors.white.withValues(alpha: 0.9), nx.raised],
        ).createShader(r),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < widget.lines; i++)
            Container(
              margin: const EdgeInsets.symmetric(vertical: 6),
              height: 14,
              width: i == widget.lines - 1 ? 180 : double.infinity,
              decoration: BoxDecoration(color: nx.raised, borderRadius: BorderRadius.circular(8)),
            ),
        ]),
      ),
    );
  }
}

/// Drop-in replacement for showDialog: blurred, dimmed backdrop and a springy scale-in.
Future<T?> showLiquidDialog<T>({required BuildContext context, required WidgetBuilder builder, bool barrierDismissible = true}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 420),
    pageBuilder: (ctx, _, __) => builder(ctx),
    transitionBuilder: (ctx, a, _, child) {
      final curve = CurvedAnimation(parent: a, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
      return Stack(children: [
        Positioned.fill(
          child: lowFx
              ? ColoredBox(color: Colors.black.withValues(alpha: 0.32 * a.value))
              : BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 10 * a.value, sigmaY: 10 * a.value),
                  child: ColoredBox(color: Colors.black.withValues(alpha: 0.22 * a.value)),
                ),
        ),
        FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.88, end: 1.0).animate(curve), child: child)),
      ]);
    },
  );
}

/// Page transition. The incoming page rises from slightly below, un-tilts in 3D perspective,
/// zooms in and un-blurs; the outgoing page recedes (shrinks, blurs and fades) at the same time,
/// so every navigation feels like one card settling on top of another.
Widget liquidTransition(BuildContext context, Animation<double> a, Animation<double> secondary, Widget child) {
  if (_reduced(context)) return FadeTransition(opacity: a, child: child);
  if (lowFx) {
    // Phones: fade + a short rise for the incoming page, a gentle fade-back for the outgoing
    // one. Transforms and opacity only, so it holds 60/120 fps on any device.
    final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final s = CurvedAnimation(parent: secondary, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: t,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.025), end: Offset.zero).animate(t),
        child: FadeTransition(
          opacity: Tween(begin: 1.0, end: 0.0).animate(s),
          child: ScaleTransition(scale: Tween(begin: 1.0, end: 0.985).animate(s), child: RepaintBoundary(child: child)),
        ),
      ),
    );
  }
  final t = CurvedAnimation(parent: a, curve: Curves.easeOutQuart, reverseCurve: Curves.easeInCubic);
  final s = CurvedAnimation(parent: secondary, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  return AnimatedBuilder(
    animation: Listenable.merge([t, s]),
    builder: (context, c) {
      final v = t.value;
      final out = s.value;
      final blur = (1 - v) * 10 + out * 4;
      Widget w = Transform.scale(scale: 0.94 + 0.06 * v - 0.06 * out, child: c);
      w = Transform(
        alignment: Alignment.bottomCenter,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.0009)
          ..rotateX(0.10 * (1 - v)),
        child: w,
      );
      w = Transform.translate(offset: Offset(0, 40 * (1 - v) - 18 * out), child: w);
      if (blur > 0.4) w = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: w);
      return Opacity(opacity: (v * (1 - out)).clamp(0.0, 1.0), child: w);
    },
    child: child,
  );
}

/// Like [Reveal], but waits until the widget scrolls into view, then plays a fade + rise +
/// un-blur + 3D un-tilt. Works inside any scrollable; plays once.
class InViewReveal extends StatefulWidget {
  const InViewReveal({super.key, required this.child, this.offset = 34, this.delay = Duration.zero});
  final Widget child;
  final double offset;
  final Duration delay;
  @override
  State<InViewReveal> createState() => _InViewRevealState();
}

class _InViewRevealState extends State<InViewReveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 760));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  ScrollPosition? _pos;
  bool _fired = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced(context)) {
      _c.value = 1;
      return;
    }
    _pos?.removeListener(_check);
    _pos = Scrollable.maybeOf(context)?.position;
    _pos?.addListener(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _check() {
    if (_fired || !mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    if (top < MediaQuery.sizeOf(context).height * 0.94) {
      _fired = true;
      _pos?.removeListener(_check);
      Future.delayed(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _pos?.removeListener(_check);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        builder: (context, child) {
          final v = _t.value;
          if (v >= 1) return child!;
          final blur = lowFx ? 0.0 : (1 - v) * 7;
          return Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(0, widget.offset * (1 - v)),
              child: Transform(
                alignment: Alignment.topCenter,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0012)
                  ..rotateX(0.22 * (1 - v)),
                child: blur > 0.3 ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: child) : child,
              ),
            ),
          );
        },
        child: widget.child,
      );
}

/// AnimatedSwitcher that knows direction: with [forward] the new child slides in from the
/// right while the old one leaves to the left (and the reverse when going back). Both
/// fade, scale and blur, so swapping login ⇄ register or two documents feels physical.
class DirectionalSwitcher extends StatelessWidget {
  const DirectionalSwitcher({super.key, required this.forward, required this.child, this.duration = const Duration(milliseconds: 460), this.alignment = Alignment.topCenter});
  final bool forward;
  final Widget child;
  final Duration duration;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    if (_reduced(context)) return AnimatedSwitcher(duration: const Duration(milliseconds: 150), child: child);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(alignment: alignment, children: [...previous, if (current != null) current]),
      transitionBuilder: (c, a) {
        final incoming = c.key == child.key;
        final dir = (forward ? 1.0 : -1.0) * (incoming ? 1 : -1);
        return AnimatedBuilder(
          animation: a,
          child: c,
          builder: (context, w) {
            final v = a.value;
            final blur = lowFx ? 0.0 : (1 - v) * 6;
            return Opacity(
              opacity: v.clamp(0.0, 1.0),
              child: FractionalTranslation(
                translation: Offset(dir * 0.22 * (1 - v), 0),
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.001)
                    ..rotateY(-dir * 0.35 * (1 - v)),
                  child: Transform.scale(
                    scale: 0.92 + 0.08 * v,
                    child: blur > 0.3 ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: w) : w,
                  ),
                ),
              ),
            );
          },
        );
      },
      child: child,
    );
  }
}

/// Text filled with the brand gradient that slowly flows through it.
class ShimmerText extends StatefulWidget {
  const ShimmerText(this.text, {super.key, required this.style, this.textAlign, this.colors = const [NxColors.indigo, NxColors.purple, NxColors.teal]});
  final String text;
  final TextStyle style;
  final TextAlign? textAlign;
  final List<Color> colors;
  @override
  State<ShimmerText> createState() => _ShimmerTextState();
}

class _ShimmerTextState extends State<ShimmerText> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 5));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced(context)) {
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
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (r) => LinearGradient(
            colors: widget.colors,
            begin: Alignment(-1 - 4 * _c.value, 0),
            end: Alignment(1 - 4 * _c.value, 0),
            tileMode: TileMode.mirror,
          ).createShader(r),
          child: child,
        ),
        child: Text(widget.text, style: widget.style, textAlign: widget.textAlign),
      );
}

/// Segmented control whose selection is a pill that springs between options (with a slight
/// overshoot), while the labels cross-fade colour. Used for Login ⇄ Register and Privacy ⇄ Terms.
class SlidingSegments<T> extends StatelessWidget {
  const SlidingSegments({super.key, required this.values, required this.labels, required this.selected, required this.onChanged, this.icons, this.accent = false, this.height = 44});
  final List<T> values;
  final List<String> labels;
  final List<IconData>? icons;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Brand-gradient pill instead of the ink pill.
  final bool accent;
  final double height;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final index = values.indexOf(selected);
    final n = values.length;
    final reduced = _reduced(context);
    return Container(
      height: height + 8,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: nx.raised.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: nx.border.withValues(alpha: 0.6)),
      ),
      child: Stack(children: [
        AnimatedAlign(
          duration: reduced ? Duration.zero : const Duration(milliseconds: 520),
          curve: Curves.easeOutBack,
          alignment: Alignment(n == 1 ? 0 : -1 + 2 * index / (n - 1), 0),
          child: FractionallySizedBox(
            widthFactor: 1 / n,
            heightFactor: 1,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: accent ? null : nx.inverse,
                gradient: accent ? const LinearGradient(colors: [NxColors.indigo, NxColors.purple, NxColors.teal]) : null,
                boxShadow: [BoxShadow(color: (accent ? NxColors.purple : Colors.black).withValues(alpha: accent ? 0.35 : 0.18), blurRadius: 14, offset: const Offset(0, 5))],
              ),
            ),
          ),
        ),
        Row(children: [
          for (var i = 0; i < n; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                label: labels[i],
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (i == index) return;
                    HapticFeedback.selectionClick();
                    onChanged(values[i]);
                  },
                  child: Center(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: i == index ? 1 : 0),
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                      builder: (context, v, _) {
                        final color = Color.lerp(nx.muted, accent ? Colors.white : nx.onInverse, v)!;
                        return Transform.scale(
                          scale: 0.96 + 0.04 * v,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (icons != null) ...[Icon(icons![i], size: 17, color: color), const SizedBox(width: 6)],
                            Text(labels[i], style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: color)),
                          ]),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// Text link with an underline that draws in from the left on hover/press, a colour shift
/// to the brand gradient and a springy press.
class HoverLink extends StatefulWidget {
  const HoverLink(this.text, {super.key, required this.onTap, this.style, this.underline = false});
  final String text;
  final VoidCallback onTap;
  final TextStyle? style;

  /// Keep a faint underline at rest (for inline legal links).
  final bool underline;
  @override
  State<HoverLink> createState() => _HoverLinkState();
}

class _HoverLinkState extends State<HoverLink> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    // Merge with the inherited style: AnimatedDefaultTextStyle replaces it rather than merging.
    final base = DefaultTextStyle.of(context).style.merge(widget.style).copyWith(color: widget.style?.color ?? nx.ink);
    final on = _hover || _down;
    return Semantics(
      link: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTap: () {
            setState(() => _down = false);
            HapticFeedback.selectionClick();
            widget.onTap();
          },
          child: AnimatedScale(
            scale: _down ? 0.94 : 1,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutBack,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Stack(clipBehavior: Clip.none, children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    style: base.copyWith(color: on ? NxColors.purple : base.color),
                    child: Text(widget.text),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AnimatedFractionallySizedBox(
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                      widthFactor: on ? 1 : (widget.underline ? 1 : 0),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        height: on ? 1.8 : 1,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          color: on ? null : (base.color ?? nx.ink).withValues(alpha: 0.45),
                          gradient: on ? const LinearGradient(colors: [NxColors.indigo, NxColors.purple, NxColors.teal]) : null,
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shakes its child horizontally (like a "no") whenever [trigger] changes to a new non-null value.
class Shake extends StatelessWidget {
  const Shake({super.key, required this.trigger, required this.child});
  final Object? trigger;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (trigger == null || _reduced(context)) return child;
    return TweenAnimationBuilder<double>(
      key: ValueKey(trigger),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 520),
      builder: (context, v, c) => Transform.translate(offset: Offset(math.sin(v * math.pi * 6) * 9 * (1 - v), 0), child: c),
      child: child,
    );
  }
}

/// iOS 26-style switch: glass track, thumb that stretches into a lens while pressed.
class LiquidSwitch extends StatefulWidget {
  const LiquidSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  State<LiquidSwitch> createState() => _LiquidSwitchState();
}

class _LiquidSwitchState extends State<LiquidSwitch> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(vsync: this, value: widget.value ? 1 : 0);
  bool _down = false;
  static const _spring = SpringDescription(mass: 1, stiffness: 400, damping: 22);

  @override
  void didUpdateWidget(LiquidSwitch old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _c.animateWith(SpringSimulation(_spring, _c.value, widget.value ? 1 : 0, _c.velocity));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final enabled = widget.onChanged != null;
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      child: GestureDetector(
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: enabled
            ? (_) {
                setState(() => _down = false);
                widget.onChanged!(!widget.value);
              }
            : null,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final v = _c.value.clamp(-0.1, 1.1);
            final track = Color.lerp(nx.raised, const Color(0xFF34C759), v.clamp(0, 1))!;
            final thumbW = _down ? 34.0 : 26.0;
            return Opacity(
              opacity: enabled ? 1 : 0.5,
              child: Container(
                width: 52,
                height: 32,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(16), border: Border.all(color: nx.border.withValues(alpha: 0.6))),
                child: Stack(children: [
                  Positioned(
                    left: (52 - 6 - thumbW) * v,
                    top: 0,
                    bottom: 0,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: thumbW,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        color: Colors.white.withValues(alpha: _down ? 0.75 : 1),
                        border: _down ? Border.all(color: Colors.white, width: 1.2) : null,
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 6, offset: const Offset(0, 2))],
                      ),
                    ),
                  ),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Cycles through hints with a soft vertical slide (used as the composer placeholder).
class RotatingHint extends StatefulWidget {
  const RotatingHint({super.key, required this.hints, this.style});
  final List<String> hints;
  final TextStyle? style;
  @override
  State<RotatingHint> createState() => _RotatingHintState();
}

class _RotatingHintState extends State<RotatingHint> {
  int _i = 0;
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 3800), (_) => setState(() => _i = (_i + 1) % widget.hints.length));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 450),
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, if (current != null) current]),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.5), end: Offset.zero).animate(a), child: child),
        ),
        child: Text(widget.hints[_i], key: ValueKey(_i), style: widget.style, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
}


double _seg(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _expoOut(double t) => t >= 1 ? 1 : 1 - math.pow(2, -10 * t).toDouble();

/// One-time "new conversation" sequence (about 1.8 s), played when [trigger] increases:
///  1. Charge: light and particles converge into a glowing core.
///  2. Release: a soft bloom, then three staggered shockwave rings.
///  3. Flow: aurora ribbons sweep the background while light rays turn.
///  4. Settle: particles bloom outward with trails, sparkles twinkle, everything fades.
/// The content underneath dips, blurs slightly and settles back as the wave passes.
class CinematicStage extends StatefulWidget {
  const CinematicStage({super.key, required this.trigger, required this.child, this.originAt = const Alignment(0, -0.4)});
  final int trigger;
  final Widget child;
  final Alignment originAt;
  @override
  State<CinematicStage> createState() => _CinematicStageState();
}

class _CinematicStageState extends State<CinematicStage> with SingleTickerProviderStateMixin {
  // Shorter on phones: the same beats, less time spent drawing full-screen effects.
  late final AnimationController _c = AnimationController(vsync: this, duration: Duration(milliseconds: lowFx ? 1300 : 1850));
  bool _haptic = false;

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      if (!_haptic && _c.value > 0.27) {
        _haptic = true;
        HapticFeedback.mediumImpact();
      }
    });
  }

  @override
  void didUpdateWidget(CinematicStage old) {
    super.didUpdateWidget(old);
    if (widget.trigger > old.trigger && !_reduced(context)) {
      _haptic = false;
      // Start on the next frame, not the same frame that swaps the welcome screen for the
      // conversation (that frame is already the busiest one).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _c.forward(from: 0);
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final origin = widget.originAt.alongSize(size);
      return AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final t = _c.value;
          final running = _c.isAnimating;
          Widget content = child!;
          if (running) {
            // Content dips and blurs as the wave passes, then settles.
            final dip = math.sin(_seg(t, 0.22, 0.75) * math.pi);
            content = Transform.scale(
              scale: 1 - 0.022 * dip,
              origin: origin - size.center(Offset.zero),
              child: dip > 0.05 && !lowFx ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: 2.6 * dip, sigmaY: 2.6 * dip), child: content) : content,
            );
          }
          return Stack(children: [
            Positioned.fill(child: content),
            if (running)
              Positioned.fill(
                child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _StagePainter(t, origin, dark)))),
              ),
          ]);
        },
      );
    });
  }
}

class _StagePainter extends CustomPainter {
  _StagePainter(this.t, this.origin, this.dark);
  final double t;
  final Offset origin;
  final bool dark;

  static final _r = math.Random(11);
  static final List<(double, double, double, double)> _particles =
      List.generate(64, (_) => (_r.nextDouble() * math.pi * 2, 0.3 + _r.nextDouble() * 0.7, 1.2 + _r.nextDouble() * 2.6, _r.nextDouble()));
  static final List<(double, double, double)> _sparkles = List.generate(9, (_) => (_r.nextDouble(), _r.nextDouble(), _r.nextDouble()));
  static const _brand = [NxColors.indigo, NxColors.purple, NxColors.teal];

  @override
  void paint(Canvas canvas, Size size) {
    final maxR = size.longestSide * 1.15;
    final env = _seg(t, 0, 0.12) * (1 - _seg(t, 0.7, 1));
    final k = dark ? 0.7 : 1.0;

    // Ambient mesh wash: three brand blobs drifting around the origin.
    final grow = Curves.easeOutCubic.transform(_seg(t, 0.1, 0.9));
    for (var i = 0; i < 3; i++) {
      final ang = i * 2.1 + t * 1.6;
      final c = origin + Offset(math.cos(ang), math.sin(ang) * 0.6) * (size.shortestSide * 0.32 * grow);
      final rad = size.longestSide * (0.25 + 0.45 * grow);
      canvas.drawCircle(c, rad, Paint()..shader = RadialGradient(colors: [_brand[i].withValues(alpha: 0.22 * env * k), _brand[i].withValues(alpha: 0)]).createShader(Rect.fromCircle(center: c, radius: rad)));
    }

    // 1. Charge: converging particles + a glowing core.
    final p1 = _seg(t, 0, 0.3);
    final coreFade = 1 - _seg(t, 0.32, 0.55);
    if (coreFade > 0) {
      for (final (ang, sp, rad, ph) in _particles.take(28)) {
        final d = (170 + 90 * ph) * (1 - Curves.easeInCubic.transform(p1));
        final p = origin + Offset(math.cos(ang + p1 * 1.2), math.sin(ang + p1 * 1.2)) * d;
        canvas.drawCircle(p, rad * 0.9, Paint()..color = Color.lerp(NxColors.indigo, NxColors.teal, sp)!.withValues(alpha: 0.8 * p1 * coreFade));
      }
      final coreR = 24 + 46 * Curves.easeOutBack.transform(p1);
      canvas.drawCircle(
        origin,
        coreR * 1.8,
        Paint()
          ..shader = RadialGradient(colors: [Colors.white.withValues(alpha: 0.95 * coreFade), NxColors.purple.withValues(alpha: 0.55 * coreFade), NxColors.indigo.withValues(alpha: 0)], stops: const [0, 0.35, 1])
              .createShader(Rect.fromCircle(center: origin, radius: coreR * 1.8)),
      );
    }

    // 2. Release: bloom flash, then three staggered shockwaves.
    final flash = math.sin(_seg(t, 0.26, 0.42) * math.pi);
    if (flash > 0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = (dark ? NxColors.purple : Colors.white).withValues(alpha: (dark ? 0.12 : 0.35) * flash));
    }
    for (var i = 0; i < 3; i++) {
      final p = _seg(t, 0.28 + i * 0.07, 0.92 + i * 0.03);
      if (p <= 0 || p >= 1) continue;
      final r = maxR * _expoOut(p) * (1 - i * 0.12);
      final a = (1 - p) * (1 - i * 0.25);
      if (lowFx) {
        final w = (30 - i * 8) * (1 - p) + 12;
        final outer = r + w;
        if (r > w) {
          final c = _brand[i % 3].withValues(alpha: 0.75 * a * k);
          canvas.drawCircle(origin, outer, Paint()
            ..shader = RadialGradient(colors: [c.withValues(alpha: 0), c.withValues(alpha: 0), c, c.withValues(alpha: 0)], stops: [0, (r - w) / outer, r / outer, 1])
                .createShader(Rect.fromCircle(center: origin, radius: outer)));
        }
        canvas.drawCircle(origin, r, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.white.withValues(alpha: (dark ? 0.3 : 0.7) * a));
        continue;
      }
      canvas.drawCircle(
        origin,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = (30 - i * 8) * (1 - p) + 2
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 10 + i * 4)
          ..shader = SweepGradient(colors: [..._brand, NxColors.indigo].map((c) => c.withValues(alpha: a * k)).toList(), transform: GradientRotation(t * 4 + i))
              .createShader(Rect.fromCircle(center: origin, radius: math.max(r, 1))),
      );
      // Thin crisp leading edge.
      canvas.drawCircle(origin, r, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: (dark ? 0.3 : 0.7) * a));
    }

    // 3. Flow: aurora ribbons + turning light rays.
    final p3 = _seg(t, 0.25, 1);
    final ribbonA = math.sin(p3 * math.pi);
    if (ribbonA > 0 && !lowFx) {
      for (var i = 0; i < 3; i++) {
        final path = Path();
        final baseY = origin.dy + (i - 1) * size.height * 0.11 + (1 - p3) * 40;
        for (var x = -20.0; x <= size.width + 20; x += 12) {
          final y = baseY + math.sin(x / size.width * math.pi * (2 + i * 0.6) + t * 7 + i * 1.7) * (26 + i * 10) * ribbonA;
          if (x == -20) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 34 - i * 8
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18)
            ..shader = LinearGradient(colors: [
              _brand[i].withValues(alpha: 0),
              _brand[i].withValues(alpha: 0.38 * ribbonA * k),
              _brand[(i + 1) % 3].withValues(alpha: 0.32 * ribbonA * k),
              _brand[(i + 1) % 3].withValues(alpha: 0),
            ]).createShader(Offset.zero & size),
        );
      }
    }
    final rayA = math.sin(_seg(t, 0.28, 0.85) * math.pi);
    if (rayA > 0) {
      for (var i = 0; i < 16; i++) {
        final ang = i / 16 * math.pi * 2 + t * 0.9;
        final inner = 40 + 120 * _expoOut(_seg(t, 0.28, 0.8));
        final len = 50 + 170 * rayA;
        final s = origin + Offset(math.cos(ang), math.sin(ang)) * inner;
        final e = s + Offset(math.cos(ang), math.sin(ang)) * len;
        canvas.drawLine(s, e, Paint()
          ..strokeWidth = i.isEven ? 2.2 : 1.2
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(colors: [Colors.white.withValues(alpha: (dark ? 0.4 : 0.85) * rayA), Colors.white.withValues(alpha: 0)]).createShader(Rect.fromPoints(s, e)));
      }
    }

    // 4. Settle: particles bloom outward with trails; sparkles twinkle.
    final p4 = _seg(t, 0.3, 1);
    if (p4 > 0) {
      final fade = 1 - _seg(t, 0.75, 1);
      for (final (ang, sp, rad, ph) in _particles) {
        final d = maxR * 0.5 * sp * _expoOut(p4);
        final dPrev = maxR * 0.5 * sp * _expoOut(math.max(0, p4 - 0.06));
        final dir = Offset(math.cos(ang), math.sin(ang));
        final col = Color.lerp(NxColors.purple, NxColors.teal, ph)!;
        canvas.drawLine(origin + dir * dPrev, origin + dir * d, Paint()
          ..strokeWidth = rad * 0.8
          ..strokeCap = StrokeCap.round
          ..color = col.withValues(alpha: 0.35 * fade));
        canvas.drawCircle(origin + dir * d, rad * (1 - p4 * 0.4), Paint()..color = col.withValues(alpha: 0.85 * fade));
      }
      for (final (x, y, ph) in _sparkles) {
        final tw = math.sin((_seg(t, 0.35 + ph * 0.3, 0.75 + ph * 0.25)) * math.pi);
        if (tw <= 0) continue;
        _star(canvas, Offset(size.width * x, size.height * (0.12 + y * 0.6)), 5 + 7 * tw, (dark ? Colors.white : NxColors.indigo).withValues(alpha: 0.85 * tw));
      }
    }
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

  @override
  bool shouldRepaint(_StagePainter old) => old.t != t || old.dark != dark;
}


/// While a reply streams, the newest lines fade in from the bottom instead of popping.
class StreamingReveal extends StatelessWidget {
  const StreamingReveal({super.key, required this.active, required this.child});
  final bool active;
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: active ? 1 : 0),
        duration: const Duration(milliseconds: 400),
        builder: (context, v, child) => v <= 0.01
            ? child!
            : ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black, Colors.black, Colors.black.withValues(alpha: 1 - 0.85 * v)],
                  stops: [0, r.height <= 40 ? 0 : (r.height - 40) / r.height, 1],
                ).createShader(r),
                child: child,
              ),
        child: child,
      );
}

/// Subtle 3D tilt toward the pointer, with a light glare. Desktop/web hover only.
class TiltOnHover extends StatefulWidget {
  const TiltOnHover({super.key, required this.child, this.maxTilt = 0.06});
  final Widget child;
  final double maxTilt;
  @override
  State<TiltOnHover> createState() => _TiltOnHoverState();
}

class _TiltOnHoverState extends State<TiltOnHover> {
  Offset _p = Offset.zero;
  bool _on = false;
  @override
  Widget build(BuildContext context) {
    if (_reduced(context)) return widget.child;
    return MouseRegion(
      onHover: (e) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        setState(() {
          _on = true;
          _p = Offset(e.localPosition.dx / box.size.width * 2 - 1, e.localPosition.dy / box.size.height * 2 - 1);
        });
      },
      onExit: (_) => setState(() {
        _on = false;
        _p = Offset.zero;
      }),
      child: TweenAnimationBuilder<Offset>(
        tween: Tween(end: _on ? _p : Offset.zero),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        builder: (context, o, child) => Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateX(-o.dy * widget.maxTilt)
            ..rotateY(o.dx * widget.maxTilt),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// A rotating brand-gradient ring around [child] while [active] (e.g. focused composer).
class GlowBorder extends StatefulWidget {
  const GlowBorder({super.key, required this.active, required this.radius, required this.child});
  final bool active;
  final double radius;
  final Widget child;
  @override
  State<GlowBorder> createState() => _GlowBorderState();
}

class _GlowBorderState extends State<GlowBorder> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 4));

  @override
  void didUpdateWidget(GlowBorder old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating && !_reduced(context)) _c.repeat();
    if (!widget.active && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, child) => CustomPaint(
          foregroundPainter: _GlowPainter(widget.active ? 1 : 0, _c.value, widget.radius),
          child: child,
        ),
        child: RepaintBoundary(child: widget.child),
      );
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.on, this.t, this.radius);
  final double on, t, radius;
  @override
  void paint(Canvas canvas, Size size) {
    if (on == 0) return;
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(rect.deflate(0.8), Radius.circular(radius));
    final shader = SweepGradient(
      colors: const [NxColors.indigo, NxColors.purple, NxColors.teal, NxColors.indigo],
      transform: GradientRotation(t * math.pi * 2),
    ).createShader(rect);
    canvas.drawRRect(rr, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8)
      ..shader = shader
      ..color = Colors.white.withValues(alpha: 0.5));
    canvas.drawRRect(rr, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..shader = shader);
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.t != t || old.on != on;
}

/// Celebration burst (confetti + sparkles) over the whole screen, e.g. after connecting Claude.
void celebrate(BuildContext context) {
  if (_reduced(context)) return;
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return;
  late OverlayEntry entry;
  entry = OverlayEntry(builder: (_) => _Confetti(onDone: () => entry.remove()));
  overlay.insert(entry);
  HapticFeedback.lightImpact();
}

class _Confetti extends StatefulWidget {
  const _Confetti({required this.onDone});
  final VoidCallback onDone;
  @override
  State<_Confetti> createState() => _ConfettiState();
}

class _ConfettiState extends State<_Confetti> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..forward().whenComplete(widget.onDone);
  static final _r = math.Random(5);
  final _bits = List.generate(70, (_) => (_r.nextDouble() * 2 - 1, -(0.6 + _r.nextDouble() * 0.9), _r.nextDouble() * math.pi * 2, [NxColors.indigo, NxColors.purple, NxColors.teal, NxColors.emerald, const Color(0xFFF59E0B)][_r.nextInt(5)]));
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(size: Size.infinite, painter: _ConfettiPainter(_c.value, _bits)),
        ),
      );
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.t, this.bits);
  final double t;
  final List<(double, double, double, Color)> bits;
  @override
  void paint(Canvas canvas, Size size) {
    final o = Offset(size.width / 2, size.height * 0.42);
    final fade = 1 - _seg(t, 0.6, 1);
    for (final (vx, vy, rot, color) in bits) {
      final p = o + Offset(vx * size.width * 0.55 * t, (vy * size.height * 0.55 * t) + size.height * 0.9 * t * t);
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(rot + t * 8);
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-4, -2, 8, 4), const Radius.circular(1.5)), Paint()..color = color.withValues(alpha: fade));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}
