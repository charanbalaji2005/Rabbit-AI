import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/theme.dart';
import 'dot_face.dart';
import 'glass.dart';
import 'motion.dart';

/// Brand mark: the smiling rabbit (line art with halftone shading and a sparkle).
class RabbitMark extends StatelessWidget {
  const RabbitMark({super.key, this.size = 24, this.color, this.sparkle = true});
  final double size;
  final Color? color;
  final bool sparkle;
  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: RabbitMarkPainter(color ?? context.nx.ink, fill: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1C1C20) : Colors.white, sparkle: sparkle),
      );
}

class RabbitMarkPainter extends CustomPainter {
  RabbitMarkPainter(this.ink, {this.fill = Colors.white, this.sparkle = true});
  final Color ink, fill;
  final bool sparkle;

  @override
  void paint(Canvas canvas, Size s) {
    // Geometry matches branding/generate_icons.py so the launcher icon and in-app mark agree.
    final w = s.width;
    final sw = w * 0.055;
    final stroke = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = sw
      ..strokeCap = StrokeCap.round;
    final solid = Paint()..color = ink;
    final paper = Paint()..color = fill;

    // Ears, tilted outward, drawn behind the head.
    for (final (ex, rot) in [(0.385, -0.22), (0.615, 0.22)]) {
      final a = w * 0.085, b = w * 0.215;
      canvas.save();
      canvas.translate(w * ex, w * 0.30);
      canvas.rotate(rot);
      final ear = Rect.fromCenter(center: Offset.zero, width: a * 2, height: b * 2);
      canvas.drawOval(ear, paper);
      canvas.drawOval(ear, stroke);
      canvas.drawOval(Rect.fromCenter(center: Offset(0, b * 0.10), width: a * 0.80, height: b * 1.24), Paint()..color = ink.withValues(alpha: 0.12));
      canvas.restore();
    }

    // Head.
    final c = Offset(w * 0.5, w * 0.635);
    final r = w * 0.275;
    canvas.drawCircle(c, r, paper);
    // Halftone shading toward the lower right.
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r - sw / 2)));
    final dot = Paint()..color = ink.withValues(alpha: 0.85);
    final step = r * 0.17;
    for (var y = c.dy - r; y <= c.dy + r; y += step) {
      for (var x = c.dx - r; x <= c.dx + r; x += step) {
        final t = ((x - c.dx) + (y - c.dy)) / (2 * r) + 0.15;
        if (t <= 0.25) continue;
        canvas.drawCircle(Offset(x, y), step * 0.42 * (t - 0.25).clamp(0, 1), dot);
      }
    }
    canvas.restore();
    canvas.drawCircle(c, r, stroke);

    // Face: eyes, nose and a little "w" mouth.
    for (final dx in [-0.36, 0.36]) {
      canvas.drawOval(Rect.fromCenter(center: c + Offset(r * dx, -r * 0.10), width: r * 0.17, height: r * 0.26), solid);
    }
    final n = c + Offset(0, r * 0.12);
    canvas.drawPath(
        Path()
          ..moveTo(n.dx - r * 0.11, n.dy - r * 0.06)
          ..lineTo(n.dx + r * 0.11, n.dy - r * 0.06)
          ..lineTo(n.dx, n.dy + r * 0.07)
          ..close(),
        solid);
    canvas.drawOval(Rect.fromLTRB(n.dx - r * 0.11, n.dy - r * 0.09, n.dx + r * 0.11, n.dy), solid);
    final mouth = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.026
      ..strokeCap = StrokeCap.round;
    for (final side in [-1, 1]) {
      final mr = r * 0.11 - w * 0.013;
      canvas.drawArc(Rect.fromCircle(center: Offset(n.dx + side * r * 0.11, n.dy + r * 0.05), radius: mr), 20 * math.pi / 180, 140 * math.pi / 180, false, mouth);
    }

    if (sparkle) {
      final sp = Offset(w * 0.86, w * 0.17);
      final k = w * 0.085;
      final star = Path()
        ..moveTo(sp.dx, sp.dy - k)
        ..quadraticBezierTo(sp.dx + k * 0.15, sp.dy - k * 0.15, sp.dx + k, sp.dy)
        ..quadraticBezierTo(sp.dx + k * 0.15, sp.dy + k * 0.15, sp.dx, sp.dy + k)
        ..quadraticBezierTo(sp.dx - k * 0.15, sp.dy + k * 0.15, sp.dx - k, sp.dy)
        ..quadraticBezierTo(sp.dx - k * 0.15, sp.dy - k * 0.15, sp.dx, sp.dy - k)
        ..close();
      canvas.drawPath(star, solid);
      canvas.drawCircle(Offset(w * 0.93, w * 0.36), w * 0.018, solid);
      canvas.drawCircle(Offset(w * 0.74, w * 0.07), w * 0.014, solid);
    }
  }

  @override
  bool shouldRepaint(RabbitMarkPainter old) => old.ink != ink || old.fill != fill || old.sparkle != sparkle;
}

/// Brand mark + wordmark.
class RabbitLogo extends StatelessWidget {
  const RabbitLogo({super.key, this.size = 22, this.color, this.showWordmark = true});
  final double size;
  final Color? color;
  final bool showWordmark;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.nx.ink;
    return Semantics(
      label: 'Rabbit AI',
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        RabbitMark(size: size * 1.35, color: c, sparkle: false),
        if (showWordmark) ...[
          SizedBox(width: size * 0.35),
          Text('Rabbit AI', style: TextStyle(color: c, fontSize: size * 0.92, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
        ],
      ]),
    );
  }
}

/// Official multicolor Google "G" (Google sign-in branding paths, 48×48 viewBox).
class GoogleLogo extends StatelessWidget {
  const GoogleLogo({super.key, this.size = 20});
  final double size;

  static const _svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">'
      '<path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>'
      '<path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>'
      '<path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>'
      '<path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>'
      '</svg>';

  @override
  Widget build(BuildContext context) => SvgPicture.string(_svg, width: size, height: size, excludeFromSemantics: true);
}

/// GitHub Invertocat mark, drawn in [color] (defaults to near-black).
class GitHubLogo extends StatelessWidget {
  const GitHubLogo({super.key, this.size = 20, this.color = const Color(0xFF181717)});
  final double size;
  final Color color;

  static const _svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"/></svg>';

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        _svg,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        excludeFromSemantics: true,
      );
}

class NxAvatar extends StatelessWidget {
  const NxAvatar({super.key, required this.initial, this.dataUri, this.size = 36, this.color = const Color(0xFF4FA3FF), this.seed});
  final String initial;
  final String? dataUri;
  final double size;
  final Color color;

  /// With no photo, show a random 3D agent avatar picked from this (user id/email).
  final String? seed;

  @override
  Widget build(BuildContext context) {
    final agent = AgentAvatarSpec.parse(dataUri) ?? (dataUri == null && seed != null && seed!.isNotEmpty ? AgentAvatarSpec.fromSeed(seed!) : null);
    if (agent != null) return AgentAvatar(spec: agent, size: size);
    final bytes = _decode(dataUri);
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      alignment: Alignment.center,
      child: bytes != null
          ? Image.memory(bytes, fit: BoxFit.cover, width: size, height: size, gaplessPlayback: true)
          : Text(initial,
              style: TextStyle(fontSize: size * 0.46, fontWeight: FontWeight.w600, color: const Color(0xFF0B1B2E))),
    );
  }

  static Uint8List? _decode(String? uri) {
    if (uri == null) return null;
    final i = uri.indexOf('base64,');
    if (i < 0) return null;
    try {
      return base64Decode(uri.substring(i + 7));
    } catch (_) {
      return null;
    }
  }
}

/// Circular floating control (hamburger / close / avatar holder) with glass depth.
class CircleControl extends StatelessWidget {
  const CircleControl({super.key, required this.child, required this.onTap, required this.tooltip, this.size = 48});
  final Widget child;
  final VoidCallback onTap;
  final String tooltip;
  final double size;

  @override
  Widget build(BuildContext context) => DepthCircle(onTap: onTap, tooltip: tooltip, size: size, child: child);
}

/// Text painted with the iridescent accent gradient (used for the user's name).
class GradientText extends StatelessWidget {
  const GradientText(this.text, {super.key, required this.style, this.gradient = NxColors.accentGradient});
  final String text;
  final TextStyle style;
  final Gradient gradient;

  @override
  Widget build(BuildContext context) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (r) => gradient.createShader(r),
        child: Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
}

/// Rounded "pill" input from the auth reference.
class PillField extends StatefulWidget {
  const PillField({
    super.key,
    required this.controller,
    required this.hint,
    required this.icon,
    this.validator,
    this.obscure = false,
    this.keyboardType,
    this.autofillHints,
    this.textInputAction,
    this.onSubmitted,
    this.enabled = true,
    this.dense = false,
  });

  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final String? Function(String?)? validator;
  final bool obscure;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;
  final bool dense;

  @override
  State<PillField> createState() => _PillFieldState();
}

class _PillFieldState extends State<PillField> {
  late bool _hidden = widget.obscure;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final r = BorderRadius.circular(999);
    OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: r, borderSide: BorderSide(color: c, width: w));
    return TextFormField(
      controller: widget.controller,
      validator: widget.validator,
      obscureText: _hidden,
      enabled: widget.enabled,
      keyboardType: widget.keyboardType,
      autofillHints: widget.autofillHints,
      textInputAction: widget.textInputAction,
      onFieldSubmitted: widget.onSubmitted,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      style: TextStyle(color: nx.ink, fontSize: widget.dense ? 14 : 15),
      decoration: InputDecoration(
        hintText: widget.hint,
        filled: true,
        fillColor: nx.surface.withValues(alpha: 0.5),
        isDense: widget.dense,
        contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: widget.dense ? 13 : 16),
        prefixIcon: Padding(
          padding: const EdgeInsetsDirectional.only(start: 18, end: 10),
          child: Icon(widget.icon, size: 20, color: nx.ink),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        suffixIcon: widget.obscure
            ? IconButton(
                tooltip: _hidden ? 'Show password' : 'Hide password',
                icon: Icon(_hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20, color: nx.ink),
                onPressed: () => setState(() => _hidden = !_hidden),
              )
            : null,
        border: b(nx.border),
        enabledBorder: b(nx.border),
        focusedBorder: b(nx.ink, 1.3),
        errorBorder: b(nx.danger),
        focusedErrorBorder: b(nx.danger, 1.3),
        errorStyle: const TextStyle(fontSize: 12),
      ),
    );
  }
}

class LoadingButton extends StatelessWidget {
  const LoadingButton({super.key, required this.label, required this.onPressed, this.loading = false, this.icon, this.height = 50, this.variant = DepthVariant.dark});
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final Widget? icon;
  final double height;
  final DepthVariant variant;

  @override
  Widget build(BuildContext context) => variant == DepthVariant.dark
      ? GlowCta(onPressed: onPressed, label: label, loading: loading, height: height, leading: icon, icon: Icons.arrow_forward_rounded)
      : DepthButton(
        onPressed: loading ? null : onPressed,
        variant: variant,
        height: height,
        expand: true,
        semanticLabel: label,
        child: loading
            ? SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: variant == DepthVariant.light ? Colors.black : Colors.white))
            : Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[icon!, const SizedBox(width: 8)],
                Text(label),
              ]),
      );
}

class OrDivider extends StatelessWidget {
  const OrDivider({super.key});
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(children: [
        const Spacer(),
        Expanded(flex: 3, child: Divider(color: nx.border)),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('or', style: TextStyle(color: nx.muted))),
        Expanded(flex: 3, child: Divider(color: nx.border)),
        const Spacer(),
      ]),
    );
  }
}

/// Constrains page content and adds side padding that grows on wider screens.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.child, this.maxWidth = 820});
  final Widget child;
  final double maxWidth;
  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: child),
        ),
      );
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key, this.subtitle, this.onBack, this.trailing});
  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Reveal(child: Padding(
        padding: const EdgeInsets.only(top: 28, bottom: 20),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (onBack != null) ...[
            IconButton(onPressed: onBack, icon: const Icon(Icons.arrow_back), tooltip: 'Back'),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.text.headlineMedium),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(subtitle!, style: context.text.bodyMedium?.copyWith(color: context.nx.muted)),
              ],
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      ));
}

class SurfaceCard extends StatelessWidget {
  const SurfaceCard({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.onTap});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TiltOnHover(
        maxTilt: onTap == null ? 0.025 : 0.05,
        child: LiquidPressable(
        onTap: onTap,
        squash: 0.5,
        child: GlassPanel(
        radius: 22,
        blur: 12,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
      ),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, required this.message, this.action, this.mood = FaceMood.idle});
  final String title;
  final String message;
  final Widget? action;
  final FaceMood mood;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Reveal(child: Column(mainAxisSize: MainAxisSize.min, children: [
            DotFace(size: 120, mood: mood),
            const SizedBox(height: 12),
            Text(title, style: context.text.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Text(message, textAlign: TextAlign.center, style: TextStyle(color: context.nx.muted)),
            ),
            if (action != null) ...[const SizedBox(height: 18), action!],
          ])),
        ),
      );
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => EmptyState(
        title: 'Couldn’t load this',
        message: message,
        mood: FaceMood.error,
        action: OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      );
}

class CopyableCode extends StatelessWidget {
  const CopyableCode(this.code, {super.key, this.label});
  final String code;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: nx.raised, borderRadius: BorderRadius.circular(14), border: Border.all(color: nx.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 4, 0),
          child: Row(children: [
            Text(label ?? '', style: TextStyle(color: nx.muted, fontSize: 12)),
            const Spacer(),
            IconButton(
              tooltip: 'Copy',
              iconSize: 18,
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
              },
            ),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: SelectableText(code, style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.5)),
        ),
      ]),
    );
  }
}
