import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'ui.dart';

/// One point: an x label (e.g. "2026-11-02") and a value.
typedef ChartPoint = (String label, num value);

/// Animated bar chart drawn with CustomPaint. Bars grow in; hovering/tapping shows the value.
class BarChart extends StatefulWidget {
  const BarChart({super.key, required this.points, this.height = 180, this.color = Brand.indigo, this.secondary});
  final List<ChartPoint> points;
  final double height;
  final Color color;

  /// Optional overlay values (e.g. errors), drawn as a darker inner bar.
  final List<num>? secondary;
  @override
  State<BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<BarChart> {
  int? _hover;

  int? _indexAt(Offset p, double width) {
    if (widget.points.isEmpty) return null;
    final i = (p.dx / width * widget.points.length).floor();
    return i.clamp(0, widget.points.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final ac = context.ac;
    return SizedBox(
      height: widget.height + 40,
      child: Column(children: [
        SizedBox(
          height: 22,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: _hover == null
                ? const SizedBox.shrink()
                : Text(
                    '${widget.points[_hover!].$1}: ${fmtInt(widget.points[_hover!].$2)}${widget.secondary != null ? ' · ${fmtInt(widget.secondary![_hover!])} errors' : ''}',
                    key: ValueKey(_hover),
                    style: TextStyle(color: ac.muted, fontWeight: FontWeight.w700, fontSize: 12.5),
                  ),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) => MouseRegion(
              onHover: (e) => setState(() => _hover = _indexAt(e.localPosition, c.maxWidth)),
              onExit: (_) => setState(() => _hover = null),
              child: GestureDetector(
                onTapDown: (d) => setState(() => _hover = _indexAt(d.localPosition, c.maxWidth)),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 900),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, _) => CustomPaint(
                    size: Size(c.maxWidth, c.maxHeight),
                    painter: _BarPainter(widget.points, widget.secondary, t, _hover, widget.color, ac.border, ac.faint),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        if (widget.points.isNotEmpty)
          Row(children: [
            Text(_short(widget.points.first.$1), style: TextStyle(color: ac.faint, fontSize: 11)),
            const Spacer(),
            Text(_short(widget.points.last.$1), style: TextStyle(color: ac.faint, fontSize: 11)),
          ]),
      ]),
    );
  }
}

String _short(String day) => day.length >= 10 ? day.substring(5, 10) : day;

class _BarPainter extends CustomPainter {
  _BarPainter(this.points, this.secondary, this.t, this.hover, this.color, this.grid, this.faint);
  final List<ChartPoint> points;
  final List<num>? secondary;
  final double t;
  final int? hover;
  final Color color, grid, faint;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    if (points.isEmpty) return;
    final maxV = points.map((p) => p.$2).fold<num>(0, math.max).toDouble();
    if (maxV <= 0) return;
    final slot = size.width / points.length;
    final w = math.max(2.0, slot * 0.64);
    for (var i = 0; i < points.length; i++) {
      final v = points[i].$2.toDouble();
      final stagger = ((t * 1.4) - i / points.length * 0.4).clamp(0.0, 1.0);
      final h = size.height * (v / maxV) * Curves.easeOutBack.transform(stagger).clamp(0.0, 1.1);
      final x = slot * i + (slot - w) / 2;
      final r = RRect.fromRectAndCorners(Rect.fromLTWH(x, size.height - h, w, h), topLeft: const Radius.circular(5), topRight: const Radius.circular(5));
      final active = hover == i;
      canvas.drawRRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [color.withValues(alpha: active ? 1 : 0.75), Color.lerp(color, Brand.teal, 0.6)!.withValues(alpha: active ? 1 : 0.85)],
          ).createShader(r.outerRect),
      );
      final s = secondary;
      if (s != null && i < s.length && s[i] > 0) {
        final eh = size.height * (s[i].toDouble() / maxV) * stagger;
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, size.height - eh, w, eh), const Radius.circular(3)), Paint()..color = Brand.red.withValues(alpha: 0.85));
      }
    }
  }

  @override
  bool shouldRepaint(_BarPainter o) => o.t != t || o.hover != hover || o.points != points || o.color != color;
}

/// Animated line chart with gradient fill; the line draws itself in.
class LineChart extends StatelessWidget {
  const LineChart({super.key, required this.points, this.height = 180, this.color = Brand.purple});
  final List<ChartPoint> points;
  final double height;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final ac = context.ac;
    return SizedBox(
      height: height + 18,
      child: Column(children: [
        Expanded(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 1100),
            curve: Curves.easeInOutCubic,
            builder: (context, t, _) => CustomPaint(size: Size.infinite, painter: _LinePainter(points, t, color, ac.border)),
          ),
        ),
        const SizedBox(height: 4),
        if (points.isNotEmpty)
          Row(children: [
            Text(_short(points.first.$1), style: TextStyle(color: ac.faint, fontSize: 11)),
            const Spacer(),
            Text(_short(points.last.$1), style: TextStyle(color: ac.faint, fontSize: 11)),
          ]),
      ]),
    );
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.points, this.t, this.color, this.grid);
  final List<ChartPoint> points;
  final double t;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), gridPaint);
    }
    if (points.length < 2) return;
    final maxV = math.max(1.0, points.map((p) => p.$2).fold<num>(0, math.max).toDouble());
    Offset at(int i) => Offset(size.width * i / (points.length - 1), size.height - size.height * 0.92 * points[i].$2 / maxV);
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < points.length; i++) {
      final p0 = at(i - 1), p1 = at(i);
      final mx = (p0.dx + p1.dx) / 2;
      path.cubicTo(mx, p0.dy, mx, p1.dy, p1.dx, p1.dy);
    }
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * t, size.height));
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.32), color.withValues(alpha: 0)]).createShader(Offset.zero & size));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..shader = const LinearGradient(colors: [Brand.indigo, Brand.purple, Brand.teal]).createShader(Offset.zero & size),
    );
    canvas.restore();
    final end = at(((points.length - 1) * t).round());
    canvas.drawCircle(end, 4.5, Paint()..color = Colors.white);
    canvas.drawCircle(end, 4.5, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color);
  }

  @override
  bool shouldRepaint(_LinePainter o) => o.t != t || o.points != points;
}

/// Horizontal proportional bars for a ranked breakdown (provider, source…).
class BreakdownList extends StatelessWidget {
  const BreakdownList({super.key, required this.items, this.trailing});
  final List<(String, num)> items;
  final String Function(int index)? trailing;
  @override
  Widget build(BuildContext context) {
    final ac = context.ac;
    if (items.isEmpty) return const EmptyView('No data yet', icon: Icons.bar_chart_rounded);
    final maxV = items.map((e) => e.$2).fold<num>(0, math.max).toDouble();
    return Column(children: [
      for (final (i, (label, v)) in items.indexed)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
              Text(fmtInt(v), style: TextStyle(color: ac.muted, fontWeight: FontWeight.w700)),
              if (trailing != null) ...[const SizedBox(width: 8), Text(trailing!(i), style: TextStyle(color: ac.faint, fontSize: 12))],
            ]),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: maxV <= 0 ? 0 : v / maxV),
                duration: Duration(milliseconds: 700 + i * 80),
                curve: Curves.easeOutCubic,
                builder: (context, f, _) => Stack(children: [
                  Container(height: 7, color: ac.raised),
                  FractionallySizedBox(widthFactor: f, child: Container(height: 7, decoration: BoxDecoration(color: context.ac.ink, borderRadius: BorderRadius.circular(4)))),
                ]),
              ),
            ),
          ]),
        ),
    ]);
  }
}
