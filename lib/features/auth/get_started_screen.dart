import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../profile/profile_repository.dart';

class _Page {
  const _Page({required this.kicker, required this.line1, required this.line2a, required this.line2b, required this.body, required this.rows, required this.features, required this.halo});
  final String kicker, line1, line2a, line2b, body;
  final List<List<(String, bool)>> rows;
  final List<(IconData?, String, String)> features;
  final List<Color> halo;
}

const _pages = [
  _Page(
    kicker: 'MULTI-MODEL WORKSPACE',
    line1: 'Start free.',
    line2a: 'Bring ',
    line2b: 'any model.',
    body: 'Chat free on every model Groq and Gemini serve, then plug in your own keys when you want more.',
    rows: [
      [('Llama 3.3 70B · free', false), ('GPT-OSS 120B · free', true), ('Gemini 2.5 Flash · free', true), ('Qwen3 32B · free', false)],
      [('Claude Sonnet', false), ('GPT-4.1', false), ('Gemini 2.5 Pro', false), ('DeepSeek', false), ('Together', false)],
    ],
    features: [
      (null, 'Free daily messages', 'Groq and Gemini models on us. No card, no setup.'),
      (Icons.auto_awesome_outlined, 'Your own keys', 'OpenAI, Anthropic, Gemini, Groq, DeepSeek and more, encrypted.'),
    ],
    halo: [NxColors.purple, NxColors.teal],
  ),
  _Page(
    kicker: 'SELF-LEARNING AGENTS',
    line1: 'Teach it once.',
    line2a: 'It learns ',
    line2b: 'your way.',
    body: 'Agents remember what matters, read your files, search the web when needed and retrain themselves only when they get better.',
    rows: [
      [('Remembers preferences', false), ('Reads PDFs & sheets', true), ('Searches the web', false), ('Learns from 👍 👎', false)],
      [('Retrains itself', true), ('Explains what it learned', false), ('Instant tune · free', false), ('Fine-tune', false)],
    ],
    features: [
      (null, 'Files in every chat', 'PDF, DOCX, CSV, Excel, code, images and ZIP.'),
      (Icons.auto_awesome_outlined, 'Real self-improvement', 'Keeps a new version only if it scores higher.'),
    ],
    halo: [NxColors.indigo, NxColors.purple],
  ),
  _Page(
    kicker: 'PRIVATE BY DESIGN',
    line1: 'Build it here.',
    line2a: 'Use it ',
    line2b: 'anywhere.',
    body: 'Lock private chats, go incognito, draft emails that open in your mail app, and call your agents from any app.',
    rows: [
      [('Locked chats', true), ('Incognito', false), ('Email drafts', false), ('Share links', false)],
      [('OpenAI-compatible API', false), ('rabbit CLI', false), ('Resume grader', true), ('GitHub import', false)],
    ],
    features: [
      (null, 'Locked & incognito chats', 'PIN or fingerprint to open. Incognito is never saved.'),
      (Icons.auto_awesome_outlined, 'Ready-to-send output', 'Email drafts open pre-filled. You press send.'),
    ],
    halo: [NxColors.teal, NxColors.indigo],
  ),
];

class GetStartedScreen extends ConsumerStatefulWidget {
  const GetStartedScreen({super.key});
  @override
  ConsumerState<GetStartedScreen> createState() => _GetStartedScreenState();
}

class _GetStartedScreenState extends ConsumerState<GetStartedScreen> {
  final _pager = PageController();
  final _page = ValueNotifier<double>(0);
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _pager.addListener(() => _page.value = _pager.page ?? 0);
  }

  @override
  void dispose() {
    _pager.dispose();
    _page.dispose();
    super.dispose();
  }

  bool get _last => _index == _pages.length - 1;
  void _go(int i) => _pager.animateToPage(i.clamp(0, _pages.length - 1), duration: const Duration(milliseconds: 520), curve: Curves.easeOutCubic);
  void _next() => _last ? context.go('/auth?mode=register') : _go(_index + 1);

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(_index + 1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(_index - 1),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 12, 18, 0),
                    child: Reveal(
                      child: Row(children: [
                        const RabbitLogo(size: 20),
                        const Spacer(),
                        ThemeToggle(size: 42, mode: ref.watch(themeModeProvider), onChanged: (m) => ref.read(themeModeProvider.notifier).set(m)),
                        const SizedBox(width: 10),
                        DepthButton(onPressed: () => context.go('/auth?mode=login'), variant: DepthVariant.glass, height: 42, padding: const EdgeInsets.symmetric(horizontal: 18), child: const Text('Log in')),
                      ]),
                    ),
                  ),
                  Expanded(
                    child: PageView.builder(
                      controller: _pager,
                      itemCount: _pages.length,
                      onPageChanged: (i) {
                        HapticFeedback.selectionClick();
                        setState(() => _index = i);
                      },
                      itemBuilder: (context, i) => _PageBody(page: _pages[i], active: i == _index),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(26, 4, 22, 20),
                    child: Row(children: [
                      _Dots(count: _pages.length, page: _page, onTap: _go),
                      const Spacer(),
                      DepthButton(
                        onPressed: _next,
                        height: 54,
                        padding: const EdgeInsets.symmetric(horizontal: 26),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 280),
                          transitionBuilder: (c, a) => FadeTransition(opacity: a, child: SizeTransition(sizeFactor: a, axis: Axis.horizontal, child: c)),
                          child: Row(key: ValueKey(_last), mainAxisSize: MainAxisSize.min, children: [
                            Text(_last ? 'Get started' : 'Continue', style: const TextStyle(fontSize: 16.5)),
                            const SizedBox(width: 8),
                            const Icon(Icons.arrow_forward_rounded, size: 20),
                          ]),
                        ),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageBody extends StatelessWidget {
  const _PageBody({required this.page, required this.active});
  final _Page page;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return LayoutBuilder(builder: (context, c) {
      final tile = math.min(250.0, c.maxHeight * 0.32);
      final head = TextStyle(fontSize: tile > 170 ? 40 : 34, fontWeight: FontWeight.w800, letterSpacing: -1.4, height: 1.08, color: nx.ink);
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight - 24),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            _IconTile(size: tile, halo: page.halo),
            SizedBox(height: tile * 0.06),
            if (active) ...[
              Reveal(
                index: 0,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.auto_awesome, size: 14, color: NxColors.purple),
                  const SizedBox(width: 6),
                  Text(page.kicker, style: const TextStyle(color: NxColors.purple, fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                ]),
              ),
              const SizedBox(height: 10),
              Reveal(index: 1, child: Text(page.line1, textAlign: TextAlign.center, style: head)),
              Reveal(
                index: 2,
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: page.line2a, style: head.copyWith(color: NxColors.indigo.withValues(alpha: 0.95))),
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: (r) => const LinearGradient(colors: [NxColors.indigo, NxColors.purple, NxColors.teal]).createShader(r),
                        child: Text(page.line2b, style: head),
                      ),
                    ),
                  ]),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 12),
              Reveal(index: 3, child: Text(page.body, textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, height: 1.45, color: nx.ink.withValues(alpha: 0.82)))),
              const SizedBox(height: 18),
              Reveal(index: 4, child: _Marquee(rows: page.rows)),
              const SizedBox(height: 18),
              for (final (i, (icon, title, sub)) in page.features.indexed)
                Reveal(
                  index: 5 + i,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(
                        width: 26,
                        child: icon == null
                            ? Padding(padding: const EdgeInsets.only(top: 7, left: 4), child: Container(width: 6, height: 6, decoration: BoxDecoration(color: nx.ink, shape: BoxShape.circle)))
                            : Icon(icon, size: 20, color: nx.ink),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: nx.ink)),
                          const SizedBox(height: 2),
                          Text(sub, style: TextStyle(color: nx.muted, fontSize: 13.5, height: 1.35)),
                        ]),
                      ),
                    ]),
                  ),
                ),
            ] else
              const SizedBox(height: 320),
          ]),
        ),
      );
    });
  }
}

/// The hero character, no tile: it floats, sways, tilts in 3D toward the pointer, casts a
/// soft shadow, and is surrounded by a breathing halo, orbiting dots and twinkling sparkles.
class _IconTile extends StatefulWidget {
  const _IconTile({required this.size, required this.halo});
  final double size;
  final List<Color> halo;
  @override
  State<_IconTile> createState() => _IconTileState();
}

class _IconTileState extends State<_IconTile> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 7));
  Offset _tilt = Offset.zero;
  Offset _target = Offset.zero;

  @override
  void initState() {
    super.initState();
    _c.addListener(() => _tilt = Offset.lerp(_tilt, _target, 0.08)!);
  }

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

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final nx = context.nx;
    final sparkleColor = Theme.of(context).brightness == Brightness.dark ? Colors.white : nx.ink;
    return MouseRegion(
      onHover: (e) => _target = Offset((e.localPosition.dx / (s * 1.6) - 0.5) * 2, (e.localPosition.dy / (s * 1.35) - 0.5) * 2),
      onExit: (_) => _target = Offset.zero,
      child: GestureDetector(
        onPanUpdate: (d) => _target = Offset((_target.dx + d.delta.dx / 120).clamp(-1, 1), (_target.dy + d.delta.dy / 120).clamp(-1, 1)),
        onPanEnd: (_) => _target = Offset.zero,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value * math.pi * 2;
            final float = math.sin(t);
            final rx = -_tilt.dy * 0.35 + 0.06 * math.sin(t * 0.5);
            final ry = _tilt.dx * 0.45 + 0.10 * math.sin(t * 0.5 + 1);
            return SizedBox(
              width: s * 1.6,
              height: s * 1.35,
              child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                // Breathing halo.
                Container(
                  width: s * (1.3 + 0.06 * float),
                  height: s * (1.3 + 0.06 * float),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [widget.halo[0].withValues(alpha: 0.30), widget.halo[1].withValues(alpha: 0.16), widget.halo[1].withValues(alpha: 0)]),
                  ),
                ),
                // Ground shadow, tighter when the character floats up.
                Positioned(
                  bottom: s * 0.02,
                  child: Container(
                    width: s * (0.62 - 0.06 * float),
                    height: s * 0.07,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(s),
                      gradient: RadialGradient(colors: [Colors.black.withValues(alpha: 0.18 - 0.04 * float), Colors.black.withValues(alpha: 0)]),
                    ),
                  ),
                ),
                // Orbiting dots.
                for (var i = 0; i < 3; i++)
                  Transform.translate(
                    offset: Offset(math.cos(t * (0.8 + i * 0.25) + i * 2.1) * s * 0.62, math.sin(t * (0.8 + i * 0.25) + i * 2.1) * s * 0.2 - s * 0.05),
                    child: Container(width: 6.0 - i, height: 6.0 - i, decoration: BoxDecoration(shape: BoxShape.circle, color: [NxColors.indigo, NxColors.purple, NxColors.teal][i].withValues(alpha: 0.8))),
                  ),
                // Twinkling sparkles.
                for (final (dx, dy, ph, k) in const [(-0.55, -0.42, 0.0, 1.0), (0.6, 0.3, 2.1, 0.7), (-0.48, 0.38, 4.2, 0.6)])
                  Transform.translate(
                    offset: Offset(dx * s, dy * s),
                    child: Transform.scale(
                      scale: (0.4 + 0.6 * (0.5 + 0.5 * math.sin(t * 2 + ph))) * k,
                      child: Icon(Icons.auto_awesome, size: s * 0.11, color: sparkleColor.withValues(alpha: 0.85)),
                    ),
                  ),
                // The character, in 3D perspective.
                Transform.translate(
                  offset: Offset(0, -8 * float - s * 0.04),
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0014)
                      ..rotateX(rx)
                      ..rotateY(ry),
                    child: DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: widget.halo[0].withValues(alpha: 0.25), blurRadius: s * 0.25, spreadRadius: -s * 0.12)]),
                      child: RabbitMark(size: s * 1.08),
                    ),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    );
  }
}

class _Marquee extends StatefulWidget {
  const _Marquee({required this.rows});
  final List<List<(String, bool)>> rows;
  @override
  State<_Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<_Marquee> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 22))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _pill(BuildContext context, String label, bool dot, bool outlined) {
    final nx = context.nx;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.only(right: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: outlined ? (dark ? Colors.white.withValues(alpha: 0.06) : Colors.white) : (dark ? Colors.white.withValues(alpha: 0.1) : const Color(0xFFE9E9EC)),
        border: Border.all(color: outlined ? nx.ink.withValues(alpha: 0.85) : Colors.transparent, width: 1.3),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (dot) ...[Container(width: 8, height: 8, decoration: const BoxDecoration(color: NxColors.emerald, shape: BoxShape.circle)), const SizedBox(width: 6)],
        Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: nx.ink)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) => const LinearGradient(colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent], stops: [0, 0.08, 0.92, 1]).createShader(r),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Column(children: [
            for (final (r, row) in widget.rows.indexed)
              Padding(
                padding: EdgeInsets.only(top: r == 0 ? 0 : 10),
                child: SizedBox(
                  height: 38,
                  child: ClipRect(
                    child: OverflowBox(
                      maxWidth: double.infinity,
                      alignment: Alignment.centerLeft,
                      child: Transform.translate(
                        offset: Offset(r == 0 ? -700 * _c.value : -700 + 700 * _c.value, 0),
                        child: Row(children: [
                          for (var k = 0; k < 4; k++)
                            for (final (i, (label, dot)) in row.indexed) _pill(context, label, dot, r == 0 && i.isEven),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.page, required this.onTap});
  final int count;
  final ValueNotifier<double> page;
  final ValueChanged<int> onTap;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return ValueListenableBuilder<double>(
      valueListenable: page,
      builder: (context, p, _) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < count; i++)
          GestureDetector(
            onTap: () => onTap(i),
            child: Semantics(
              label: 'Page ${i + 1} of $count',
              child: Builder(builder: (context) {
                final t = (1 - (p - i).abs()).clamp(0.0, 1.0);
                return Container(
                  margin: const EdgeInsets.only(right: 7),
                  width: 9 + 14 * t,
                  height: 9,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: Color.lerp(nx.borderStrong, nx.ink, t)),
                );
              }),
            ),
          ),
      ]),
    );
  }
}
