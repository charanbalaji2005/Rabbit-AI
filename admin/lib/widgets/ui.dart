import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/keys.dart';
import '../core/theme.dart';

bool reducedMotion(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;

/* ───────────────────────── Motion ───────────────────────── */

/// Entrance: fade + rise + un-blur, staggered by [index]. Plays once.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child, this.index = 0, this.offset = 16});
  final Widget child;
  final int index;
  final double offset;
  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 560));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  Timer? _timer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (reducedMotion(context)) {
      _c.value = 1;
      return;
    }
    _timer = Timer(Duration(milliseconds: 40 * widget.index.clamp(0, 14)), () {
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
        child: widget.child,
        builder: (context, child) {
          final v = _t.value;
          if (v >= 1) return child!;
          final blur = (1 - v) * 5;
          return Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(0, widget.offset * (1 - v)),
              child: blur > 0.3 ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: child) : child,
            ),
          );
        },
      );
}

/// Grows a little on hover and squashes on press.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;
  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _hover = false, _down = false;
  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return MouseRegion(
      cursor: on ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: on ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: on ? (_) => setState(() => _down = false) : null,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: !on ? 1 : (_down ? 0.97 : (_hover ? 1.015 : 1)),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutBack,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Counts up to [value].
class AnimatedCount extends StatelessWidget {
  const AnimatedCount(this.value, {super.key, this.style});
  final num value;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.toDouble()),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => Text(fmtInt(v.round()), style: style),
      );
}

/// Shimmering skeleton for loading states.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, this.lines = 6});
  final int lines;
  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1300))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ac = context.ac;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment(-1.6 + 3.2 * _c.value, 0),
          end: Alignment(-0.6 + 3.2 * _c.value, 0),
          colors: [ac.raised, ac.surface, ac.raised],
        ).createShader(r),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < widget.lines; i++)
            Container(
              margin: const EdgeInsets.symmetric(vertical: 7),
              height: i == 0 ? 26 : 16,
              width: i == widget.lines - 1 ? 200 : double.infinity,
              decoration: BoxDecoration(color: ac.raised, borderRadius: BorderRadius.circular(8)),
            ),
        ]),
      ),
    );
  }
}

/* ───────────────────────── Surfaces ───────────────────────── */

/// Liquid Glass surface: backdrop blur + saturation, a translucent white (light) or smoked
/// (dark) fill that is brighter at the top, a specular highlight along the top edge, a hairline
/// rim and a soft contact shadow. [tint] replaces the fill (e.g. solid ink for a selected pill).
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({super.key, required this.child, this.radius = 22, this.padding = EdgeInsets.zero, this.blur = 22, this.tint, this.shadow = true});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final Color? tint;
  final bool shadow;

  static ui.ColorFilter _saturate(double s) {
    const r = 0.2126, g = 0.7152, b = 0.0722;
    final i = 1 - s;
    return ui.ColorFilter.matrix(<double>[r * i + s, g * i, b * i, 0, 0, r * i, g * i + s, b * i, 0, 0, r * i, g * i, b * i + s, 0, 0, 0, 0, 0, 1, 0]);
  }

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    final r = BorderRadius.circular(radius);
    final top = tint ?? (dark ? Colors.white.withValues(alpha: 0.09) : Colors.white.withValues(alpha: 0.72));
    final bottom = tint?.withValues(alpha: tint!.a * 0.92) ?? (dark ? Colors.white.withValues(alpha: 0.035) : Colors.white.withValues(alpha: 0.5));
    Widget surface = DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, bottom])),
      position: DecorationPosition.background,
      child: CustomPaint(
        foregroundPainter: _SpecularPainter(radius: radius, dark: dark, tinted: tint != null),
        child: Padding(padding: padding, child: Material(type: MaterialType.transparency, child: child)),
      ),
    );
    if (blur > 0) {
      surface = BackdropFilter(filter: ui.ImageFilter.compose(outer: _saturate(dark ? 1.4 : 1.7), inner: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur)), child: surface);
    }
    surface = ClipRRect(borderRadius: r, child: surface);
    if (!shadow) return surface;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.55 : 0.1), blurRadius: 34, offset: const Offset(0, 14), spreadRadius: -8),
          BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.35 : 0.06), blurRadius: 3, offset: const Offset(0, 1)),
        ],
      ),
      child: surface,
    );
  }
}

class _SpecularPainter extends CustomPainter {
  _SpecularPainter({required this.radius, required this.dark, required this.tinted});
  final double radius;
  final bool dark, tinted;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.5);
    // Hairline rim.
    canvas.drawRRect(rrect, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.14 : 0.07));
    // Specular highlight that fades down from the top edge.
    canvas.drawRRect(rrect, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white.withValues(alpha: tinted ? 0.35 : (dark ? 0.32 : 0.95)), Colors.white.withValues(alpha: 0)],
        stops: const [0, 0.45],
      ).createShader(Offset.zero & size));
  }

  @override
  bool shouldRepaint(_SpecularPainter old) => old.dark != dark || old.radius != radius || old.tinted != tinted;
}

/// Slowly drifting grey blobs on the white / black backdrop, so glass has something to refract.
class GlassBackdrop extends StatefulWidget {
  const GlassBackdrop({super.key});
  @override
  State<GlassBackdrop> createState() => _GlassBackdropState();
}

class _GlassBackdropState extends State<GlassBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 28));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reducedMotion(context)) {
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
  Widget build(BuildContext context) {
    final ac = context.ac;
    final dark = context.isDark;
    return ColoredBox(
      color: ac.bg,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value * math.pi * 2;
            Widget blob(double size, double ax, double ay, double ph, double a) => Align(
                  alignment: Alignment(ax * math.cos(t + ph), ay * math.sin(t * 0.8 + ph)),
                  child: Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [
                        (dark ? Colors.white : Colors.black).withValues(alpha: a),
                        (dark ? Colors.white : Colors.black).withValues(alpha: 0),
                      ]),
                    ),
                  ),
                );
            return Stack(children: [
              blob(520, 0.9, 0.7, 0, dark ? 0.07 : 0.06),
              blob(420, 0.7, 0.9, 2.1, dark ? 0.05 : 0.045),
              blob(360, 0.95, 0.6, 4.2, dark ? 0.06 : 0.05),
            ]);
          },
        ),
      ),
    );
  }
}

/// Light / dark / system switch (in memory).
class ThemeToggle extends StatelessWidget {
  const ThemeToggle({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: themeModeNotifier,
        builder: (context, mode, _) {
          final dark = context.isDark;
          return IconButton(
            tooltip: dark ? 'Switch to light mode' : 'Switch to dark mode',
            onPressed: () => themeModeNotifier.value = dark ? ThemeMode.light : ThemeMode.dark,
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              transitionBuilder: (c, a) => RotationTransition(turns: Tween(begin: -0.3, end: 0.0).animate(a), child: ScaleTransition(scale: a, child: c)),
              child: Icon(dark ? Icons.dark_mode_rounded : Icons.light_mode_rounded, key: ValueKey(dark), size: 20),
            ),
          );
        },
      );
}

/// Rounded Liquid Glass card.
class GlassCard extends StatelessWidget {
  const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.onTap});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final card = LiquidGlass(radius: 22, blur: 18, padding: padding, child: child);
    return onTap == null ? card : PressScale(onTap: onTap, child: card);
  }
}

/// Bold ink-coloured title text (kept for API compatibility; the admin UI is monochrome).
class GradientText extends StatelessWidget {
  const GradientText(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;
  @override
  Widget build(BuildContext context) => Text(text, style: style.copyWith(color: context.ac.ink));
}

/// Ink-filled rounded tile with a white/black glyph (logo marks, avatars).
class InkTile extends StatelessWidget {
  const InkTile({super.key, required this.icon, this.size = 40, this.radius = 12});
  final IconData icon;
  final double size, radius;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: context.ac.ink,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: context.isDark ? 0.5 : 0.2), blurRadius: 12, offset: const Offset(0, 4))],
        ),
        child: Icon(icon, color: context.ac.inverse, size: size * 0.5),
      );
}

/// Page header with title, subtitle and actions.
class PageHeader extends StatelessWidget {
  const PageHeader(this.title, {super.key, this.subtitle, this.actions = const []});
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Reveal(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            runSpacing: 12,
            spacing: 12,
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: context.tt.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6)),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!, style: TextStyle(color: context.ac.muted)),
                ],
              ]),
              if (actions.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ),
        ),
      );
}

/// Small coloured pill (status, role, flags).
class StatusChip extends StatelessWidget {
  const StatusChip(this.label, {super.key, this.color, this.icon});
  final String label;
  final Color? color;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final c = color ?? context.ac.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999), border: Border.all(color: c.withValues(alpha: 0.35))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 13, color: c), const SizedBox(width: 4)],
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 230),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}

/// Better Auth account provider → readable label + icon (credential = email + password).
(String, IconData) signInMethod(String providerId) => switch (providerId) {
      'credential' => ('Email & password', Icons.alternate_email_rounded),
      'google' => ('Google', Icons.g_mobiledata_rounded),
      'github' => ('GitHub', Icons.code_rounded),
      _ => (providerId, Icons.login_rounded),
    };

/// Which client a session came from, by user agent: the Flutter app, the `rabbit` CLI, or a browser.
(String, IconData) sessionClient(String userAgent) {
  final u = userAgent.toLowerCase();
  if (u.startsWith('rabbit-cli') || u == 'node' || u.startsWith('undici') || u.contains('node-fetch')) return ('CLI', Icons.terminal_rounded);
  if (u.contains('dart')) return ('App', Icons.smartphone_rounded);
  if (u.contains('android') || u.contains('iphone') || u.contains('ipad')) return ('Mobile browser', Icons.phone_android_rounded);
  if (u.isEmpty) return ('Unknown', Icons.devices_other_rounded);
  return ('Browser', Icons.laptop_rounded);
}

Color roleColor(String role) => switch (role) { 'owner' => Brand.amber, 'admin' => Brand.indigo, _ => Colors.grey };

class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value, required this.icon, this.sub, this.color = Brand.indigo});
  final String label;
  final num value;
  final IconData icon;
  final String? sub;
  final Color color;
  @override
  Widget build(BuildContext context) => GlassCard(
        child: Row(children: [
          // Monochrome tile; a status colour (green/amber/red) still shows as a small dot.
          Stack(clipBehavior: Clip.none, children: [
            InkTile(icon: icon, size: 44, radius: 14),
            if (color == Brand.emerald || color == Brand.amber || color == Brand.red)
              Positioned(right: -2, top: -2, child: Container(width: 11, height: 11, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: context.ac.surface, width: 2)))),
          ]),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(color: context.ac.muted, fontSize: 13, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
              AnimatedCount(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
              if (sub != null) Text(sub!, style: TextStyle(color: context.ac.faint, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      );
}

/// Previous / next with a range label.
class Pager extends StatelessWidget {
  const Pager({super.key, required this.page, required this.pageSize, required this.total, required this.onPage});
  final int page, pageSize, total;
  final ValueChanged<int> onPage;
  @override
  Widget build(BuildContext context) {
    final from = total == 0 ? 0 : (page - 1) * pageSize + 1;
    final to = (page * pageSize).clamp(0, total);
    final last = (total / pageSize).ceil().clamp(1, 1 << 30);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Text('$from–$to of ${fmtInt(total)}', style: TextStyle(color: context.ac.muted)),
        const SizedBox(width: 8),
        IconButton(tooltip: 'Previous page', onPressed: page > 1 ? () => onPage(page - 1) : null, icon: const Icon(Icons.chevron_left_rounded)),
        IconButton(tooltip: 'Next page', onPressed: page < last ? () => onPage(page + 1) : null, icon: const Icon(Icons.chevron_right_rounded)),
      ]),
    );
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView(this.message, {super.key, this.icon = Icons.inbox_outlined});
  final String message;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(40),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 40, color: context.ac.faint),
            const SizedBox(height: 10),
            Text(message, textAlign: TextAlign.center, style: TextStyle(color: context.ac.muted)),
          ]),
        ),
      );
}

class ErrorPanel extends StatelessWidget {
  const ErrorPanel({super.key, required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline_rounded, size: 40, color: Brand.red),
            const SizedBox(height: 10),
            Text(error is ApiError ? (error as ApiError).friendly : '$error', textAlign: TextAlign.center),
            const SizedBox(height: 14),
            OutlinedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
          ]),
        ),
      );
}

/// Loads data and shows a shimmer, an error with retry, or [builder]. Change [deps] to reload.
class AsyncView<T> extends StatefulWidget {
  const AsyncView({super.key, required this.load, required this.builder, this.deps, this.skeletonLines = 6});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload) builder;
  final Object? deps;
  final int skeletonLines;
  @override
  State<AsyncView<T>> createState() => _AsyncViewState<T>();
}

class _AsyncViewState<T> extends State<AsyncView<T>> {
  late Future<T> _f = widget.load();
  T? _last;

  void _reload() => setState(() => _f = widget.load());

  @override
  void didUpdateWidget(AsyncView<T> old) {
    super.didUpdateWidget(old);
    if (old.deps != widget.deps) _f = widget.load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _f,
        builder: (context, s) {
          if (s.hasError) return ErrorPanel(error: s.error!, onRetry: _reload);
          if (s.hasData) _last = s.data;
          final data = s.hasData ? s.data as T : _last;
          if (data == null) return Shimmer(lines: widget.skeletonLines);
          return AnimatedOpacity(
            opacity: s.connectionState == ConnectionState.done ? 1 : 0.55,
            duration: const Duration(milliseconds: 200),
            child: widget.builder(context, data, _reload),
          );
        },
      );
}

/// Horizontally scrollable data table that fills the width when it can.
class GridTable extends StatelessWidget {
  const GridTable({super.key, required this.columns, required this.rows});
  final List<String> columns;
  final List<DataRow> rows;
  @override
  Widget build(BuildContext context) => GlassCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: c.maxWidth),
              child: DataTable(
                showCheckboxColumn: false,
                columnSpacing: 22,
                headingRowHeight: 44,
                dataRowMinHeight: 48,
                dataRowMaxHeight: 64,
                columns: [for (final c in columns) DataColumn(label: Text(c))],
                rows: rows,
              ),
            ),
          ),
        ),
      );
}

/* ───────────────────────── Dialogs & feedback ───────────────────────── */

void showOk(String message) => messengerKey.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Row(children: [const Icon(Icons.check_circle_rounded, color: Brand.emerald), const SizedBox(width: 10), Expanded(child: Text(message))])));

void showErr(Object error) => messengerKey.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(
    content: Row(children: [
      const Icon(Icons.error_rounded, color: Brand.red),
      const SizedBox(width: 10),
      Expanded(child: Text(error is ApiError ? error.friendly : '$error')),
    ]),
  ));

/// Runs [action]; shows [success] or the error. Returns true on success.
Future<bool> runAction(Future<void> Function() action, String success) async {
  try {
    await action();
    showOk(success);
    return true;
  } catch (e) {
    if (e is ApiError && e.elevationRequired) {
      showErr('Action cancelled: authenticator code not confirmed.');
    } else {
      showErr(e);
    }
    return false;
  }
}

/// Animated dialog route: scale + fade with a blurred backdrop.
Future<T?> showAdminDialog<T>(BuildContext context, WidgetBuilder builder, {bool dismissible = true}) => showGeneralDialog<T>(
      context: context,
      barrierDismissible: dismissible,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withValues(alpha: 0.22),
      transitionDuration: const Duration(milliseconds: 340),
      pageBuilder: (ctx, _, _) => builder(ctx),
      transitionBuilder: (ctx, a, _, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
        return BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14 * a.value, sigmaY: 14 * a.value),
          child: FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.9, end: 1.0).animate(c), child: child)),
        );
      },
    );

Future<bool> confirmAction(BuildContext context, {required String title, required String message, String confirm = 'Confirm', bool danger = false}) async {
  final r = await showAdminDialog<bool>(
    context,
    (ctx) => AlertDialog(
      icon: Icon(danger ? Icons.warning_amber_rounded : Icons.help_outline_rounded, color: danger ? Brand.red : context.ac.ink),
      title: Text(title),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: Text(message)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? dangerButtonStyle() : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Asks for free text (e.g. a ban reason). Returns null when cancelled.
Future<String?> promptText(BuildContext context, {required String title, required String label, String confirm = 'Save', String initial = '', bool required = true, bool danger = false}) =>
    showAdminDialog<String>(context, (ctx) => _PromptDialog(title: title, label: label, confirm: confirm, initial: initial, required: required, danger: danger));

class _PromptDialog extends StatefulWidget {
  const _PromptDialog({required this.title, required this.label, required this.confirm, required this.initial, required this.required, required this.danger});
  final String title, label, confirm, initial;
  final bool required, danger;
  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final _c = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 420,
          child: TextField(controller: _c, autofocus: true, maxLines: 3, minLines: 1, decoration: InputDecoration(labelText: widget.label), onChanged: (_) => setState(() {})),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            style: widget.danger ? dangerButtonStyle() : null,
            onPressed: widget.required && _c.text.trim().isEmpty ? null : () => Navigator.pop(context, _c.text.trim()),
            child: Text(widget.confirm),
          ),
        ],
      );
}

/// Destructive confirmation that requires typing [expected] exactly.
Future<bool> typeToConfirm(BuildContext context, {required String title, required String message, required String expected, String confirm = 'Delete'}) async =>
    await showAdminDialog<bool>(context, (ctx) => _TypeDialog(title: title, message: message, expected: expected, confirm: confirm)) ?? false;

class _TypeDialog extends StatefulWidget {
  const _TypeDialog({required this.title, required this.message, required this.expected, required this.confirm});
  final String title, message, expected, confirm;
  @override
  State<_TypeDialog> createState() => _TypeDialogState();
}

class _TypeDialogState extends State<_TypeDialog> {
  final _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: const Icon(Icons.delete_forever_rounded, color: Brand.red),
        title: Text(widget.title),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.message),
            const SizedBox(height: 14),
            Text.rich(TextSpan(children: [const TextSpan(text: 'Type '), TextSpan(text: widget.expected, style: const TextStyle(fontWeight: FontWeight.w800)), const TextSpan(text: ' to confirm.')])),
            const SizedBox(height: 8),
            TextField(controller: _c, autofocus: true, onChanged: (_) => setState(() {})),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: dangerButtonStyle(),
            onPressed: _c.text.trim() == widget.expected ? () => Navigator.pop(context, true) : null,
            child: Text(widget.confirm),
          ),
        ],
      );
}

/* ───────────────────────── Formatting ───────────────────────── */

String fmtInt(num n) {
  final s = n.round().abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return n < 0 ? '-$b' : '$b';
}

String fmtBytes(num? b) {
  if (b == null) return '—';
  const u = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < u.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i == 0 ? 0 : 1)} ${u[i]}';
}

DateTime? parseDate(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

String fmtDate(Object? v) {
  final d = parseDate(v);
  if (d == null) return '—';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String fmtAgo(Object? v) {
  final d = parseDate(v);
  if (d == null) return 'never';
  final diff = DateTime.now().difference(d);
  if (diff.isNegative) return 'in ${fmtDuration(-diff)}';
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 30) return '${diff.inDays}d ago';
  return fmtDate(v);
}

String fmtDuration(Duration d) {
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
  if (d.inMinutes > 0) return '${d.inMinutes}m ${d.inSeconds % 60}s';
  return '${d.inSeconds}s';
}

int asInt(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double asDouble(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
List<Map<String, dynamic>> asList(Object? v) => (v as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
