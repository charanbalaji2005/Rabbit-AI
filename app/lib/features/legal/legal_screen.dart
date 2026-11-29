import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../auth/auth_repository.dart';
import '../../widgets/motion.dart';

enum LegalKind { privacy, terms }

/// Before launch: have counsel review these, and replace the bracketed operator details.
const _updated = 'November 28, 2026';
const _contact = '[privacy@your-domain.com]';
const _operator = '[Your company legal name and address]';

const _privacy = <(String, String)>[
  ('Who we are', 'Rabbit AI ("Rabbit AI", "we") is operated by $_operator. This policy explains what we collect when you use the Rabbit AI apps, website and API, why, and the choices you have. Contact us at $_contact.'),
  ('What we collect', 'Account data: your name, email address, and a password hash (never the password itself), or your Google account identifier if you sign in with Google. '
      'Profile data you choose to add: avatar image, website, country, languages and LinkedIn username. '
      'Workspace data: agents you create, their instructions, knowledge you upload, memories, approved examples, chats, feedback and fine-tuning job records. '
      'Provider keys: API keys you add for AI providers, stored encrypted (see "Your API keys"). '
      'Usage data: request time, provider, model, status and duration, used for reliability, abuse prevention and your usage history. We do not use third-party advertising trackers.'),
  ('How we use it', 'To run the service: sign you in, store and sync your workspace, send your requests to the AI provider you chose, and let your agents learn from the material and feedback you give them. '
      'To keep it safe: rate limiting, abuse detection and debugging. To contact you about your account, such as password resets. We do not sell your data and do not use your content to train our own models.'),
  ('How agent learning works', 'When learning is on, your agent may save short memories from your chats and turn your corrections into lessons. This uses your selected AI provider and your key. '
      'Learning skips sensitive categories such as health, finances, passwords and identity numbers. You can review, edit, switch off or delete every memory and example in the Learning tab, and turn learning off per agent.'),
  ('AI providers', 'Your prompts, relevant knowledge, memories and examples are sent to the provider that runs the model you selected (for example OpenAI, Anthropic, Google, DeepSeek, OpenRouter, Groq, Cloudflare Workers AI, or a custom endpoint you configure). '
      'Their handling of that data is governed by your agreement with them. Fine-tuning uploads your approved examples to OpenAI using your key.'),
  ('Free tier, web search and GitHub', 'Free-tier messages are processed by Groq using our API key. When web search is on, your search query (not your chat history) is sent to DuckDuckGo and the top result pages are fetched by our servers. '
      'If you connect GitHub, your token is encrypted like provider keys and used only to read repositories you import or profiles you look up.'),
  ('Resume grading', 'Resumes you grade are processed by the model you choose and stored with the grade so you can review and correct it. Only grade resumes you have permission to process, delete grades you no longer need, and tell candidates if your local law requires it. Grades are decision support, not automated hiring decisions.'),
  ('Your API keys', 'Provider keys are encrypted with AES-256-GCM using a server-side secret before storage and are bound to your account. They are decrypted only in memory to send a request, are never shown again in full, and are excluded from logs and analytics. '
      'Agent API keys you create for your own apps are stored only as a one-way hash.'),
  ('Service providers', 'We use Cloudflare (hosting and edge network), Neon (PostgreSQL database), Google (optional sign-in) and an email delivery provider for account emails. They process data on our behalf under contract.'),
  ('Retention and deletion', 'We keep your data while your account is active. Deleting a chat, memory, knowledge source or agent removes it from our database. Deleting your account permanently removes your account and all associated workspace data and keys. Backups age out within 30 days.'),
  ('Your rights', 'Depending on where you live (for example under the GDPR, UK GDPR, India’s DPDP Act or US state laws), you may have rights to access, correct, delete or port your data and to object to certain processing. Most of this is available directly in the app; for anything else contact $_contact.'),
  ('Security', 'We use HTTPS everywhere, encrypted secrets, hashed passwords, per-user access checks on every request, and rate limiting. No system is perfectly secure; tell us at $_contact if you find a vulnerability.'),
  ('Children', 'Rabbit AI is not directed to children under 13 (or the minimum age in your country), and we do not knowingly collect their data.'),
  ('Changes', 'We will post changes here and update the date above. For material changes we will notify you in the app or by email.'),
];

const _terms = <(String, String)>[
  ('Agreement', 'By creating an account or using Rabbit AI you agree to these terms, offered by $_operator. If you use Rabbit AI for an organization, you accept them on its behalf.'),
  ('Your account', 'Keep your login secure and tell us about unauthorized use. You are responsible for activity under your account and under any agent API keys you create.'),
  ('Bring your own keys', 'Rabbit AI connects to AI providers using API keys you supply. You are responsible for complying with each provider’s terms and for all charges they bill to your keys, including requests made by your apps through agent API keys and fine-tuning jobs you start.'),
  ('Your content', 'You keep ownership of what you put in (instructions, knowledge, chats, feedback) and of what your agents produce for you, subject to the provider’s terms. You grant us a limited license to store, process and transmit your content only to operate the service for you. You confirm you have the rights to the content you upload.'),
  ('Acceptable use', 'Do not use Rabbit AI to break the law, infringe others’ rights, create malware, harass people, generate content that sexualizes minors, attempt to access other users’ data, overload or probe the service, or resell access in ways that violate provider terms. We may suspend accounts or keys that do.'),
  ('Resume grading', 'You are responsible for having a lawful basis to process candidates’ resumes and for complying with employment and anti-discrimination laws. Do not use grades as the sole basis for hiring decisions.'),
  ('Free tier', 'Free messages are a courtesy with daily limits that we may change or withdraw. Do not automate around the limits.'),
  ('AI output', 'AI responses can be wrong, incomplete or out of date, even when an agent has learned from your feedback. Review important output before relying on it, and do not use it as a substitute for professional legal, medical or financial advice.'),
  ('Agent API', 'The agent API is provided for integrating your own agents into your own apps. Keep API keys server-side. We may apply rate limits and may change or deprecate API features with reasonable notice.'),
  ('Availability', 'We aim for a reliable service but provide it "as is" without warranties of uninterrupted availability. Open models hosted on third-party infrastructure may be unavailable at times.'),
  ('Liability', 'To the extent permitted by law, we are not liable for indirect or consequential damages, or for provider charges incurred through your keys, and our total liability is limited to the amount you paid us in the 12 months before the claim.'),
  ('Ending', 'You can delete your account at any time in Profile & Settings. We may suspend or end access for violations of these terms, with notice where practical.'),
  ('Changes and law', 'We may update these terms and will post the new date above; continuing to use the service means you accept them. These terms are governed by [governing law and venue].'),
];

const _icons = {
  LegalKind.privacy: Icons.shield_outlined,
  LegalKind.terms: Icons.gavel_rounded,
};

/// Privacy Policy and Terms of Service in one animated reader: a sticky glass header with a
/// reading-progress bar and section chips that follow your scroll, a Privacy ⇄ Terms switch
/// that slides the documents in 3D, section cards that rise in as they scroll into view and
/// glow while you read them, and a back-to-top bubble.
class LegalScreen extends ConsumerStatefulWidget {
  const LegalScreen({super.key, required this.kind});
  final LegalKind kind;
  @override
  ConsumerState<LegalScreen> createState() => _LegalScreenState();
}

class _LegalScreenState extends ConsumerState<LegalScreen> {
  late LegalKind _kind = widget.kind;
  final _scroll = ScrollController();
  final _chipScroll = ScrollController();
  final _progress = ValueNotifier<double>(0);
  final _active = ValueNotifier<int>(0);
  final _scrolled = ValueNotifier<double>(0);
  late List<GlobalKey> _keys;
  late List<GlobalKey> _chipKeys;

  List<(String, String)> get _sections => _kind == LegalKind.privacy ? _privacy : _terms;
  String get _title => _kind == LegalKind.privacy ? 'Privacy Policy' : 'Terms of Service';

  @override
  void initState() {
    super.initState();
    _resetKeys();
    _scroll.addListener(_onScroll);
  }

  void _resetKeys() {
    _keys = List.generate(_sections.length, (_) => GlobalKey());
    _chipKeys = List.generate(_sections.length, (_) => GlobalKey());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _chipScroll.dispose();
    _progress.dispose();
    _active.dispose();
    _scrolled.dispose();
    super.dispose();
  }

  void _onScroll() {
    final p = _scroll.position;
    _progress.value = p.maxScrollExtent <= 0 ? 0 : (p.pixels / p.maxScrollExtent).clamp(0.0, 1.0);
    _scrolled.value = p.pixels;
    var idx = 0;
    for (var i = 0; i < _keys.length; i++) {
      final box = _keys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.localToGlobal(Offset.zero).dy < 240) idx = i;
    }
    if (p.pixels >= p.maxScrollExtent - 4) idx = _keys.length - 1;
    if (idx != _active.value) {
      _active.value = idx;
      final chip = _chipKeys[idx].currentContext;
      if (chip != null) Scrollable.ensureVisible(chip, alignment: 0.5, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    }
  }

  void _jump(int i) {
    final ctx = _keys[i].currentContext;
    if (ctx == null) return;
    HapticFeedback.selectionClick();
    Scrollable.ensureVisible(ctx, alignment: 0.0, duration: const Duration(milliseconds: 760), curve: Curves.easeInOutCubic);
  }

  void _switch(LegalKind k) {
    if (k == _kind) return;
    setState(() {
      _kind = k;
      _resetKeys();
      _active.value = 0;
    });
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 520), curve: Curves.easeOutCubic);
    if (_chipScroll.hasClients) _chipScroll.animateTo(0, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final signedIn = ref.watch(authControllerProvider).valueOrNull != null;
    final words = _sections.fold<int>(0, (n, s) => n + s.$2.split(' ').length);
    final minutes = (words / 200).ceil();
    final topInset = MediaQuery.paddingOf(context).top;
    const headerH = 112.0;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(children: [
        // Content.
        SingleChildScrollView(
          controller: _scroll,
          padding: EdgeInsets.only(top: topInset + headerH + 8, bottom: 80),
          child: PageBody(
            maxWidth: 760,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 10),
              Reveal(
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color: NxColors.purple.withValues(alpha: 0.1),
                      border: Border.all(color: NxColors.purple.withValues(alpha: 0.25)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 420),
                        transitionBuilder: (c, a) => RotationTransition(turns: Tween(begin: -0.3, end: 0.0).animate(a), child: ScaleTransition(scale: a, child: c)),
                        child: Icon(_icons[_kind], key: ValueKey(_kind), size: 15, color: NxColors.purple),
                      ),
                      const SizedBox(width: 6),
                      const Text('LEGAL', style: TextStyle(color: NxColors.purple, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.4)),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              Reveal(
                index: 1,
                offset: 26,
                child: DirectionalSwitcher(
                  forward: _kind == LegalKind.terms,
                  alignment: Alignment.centerLeft,
                  child: ShimmerText(_title, key: ValueKey(_kind), style: const TextStyle(fontSize: 42, fontWeight: FontWeight.w800, letterSpacing: -1.4, height: 1.08)),
                ),
              ),
              const SizedBox(height: 12),
              Reveal(
                index: 2,
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  const _MetaPill(icon: Icons.event_outlined, text: 'Updated $_updated'),
                  _MetaPill(icon: Icons.format_list_numbered_rounded, text: '${_sections.length} sections'),
                  _MetaPill(icon: Icons.schedule_rounded, text: '$minutes min read'),
                ]),
              ),
              const SizedBox(height: 22),
              Reveal(
                index: 3,
                child: SlidingSegments<LegalKind>(
                  values: const [LegalKind.privacy, LegalKind.terms],
                  labels: const ['Privacy', 'Terms'],
                  icons: const [Icons.shield_outlined, Icons.gavel_rounded],
                  selected: _kind,
                  onChanged: _switch,
                  accent: true,
                ),
              ),
              const SizedBox(height: 26),
              AnimatedSize(
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: DirectionalSwitcher(
                  forward: _kind == LegalKind.terms,
                  child: Column(
                    key: ValueKey(_kind),
                    children: [
                      for (final (i, (heading, body)) in _sections.indexed)
                        _SectionCard(key: _keys[i], index: i, heading: heading, body: body, active: _active),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              InViewReveal(
                child: GlassPanel(
                  radius: 24,
                  padding: const EdgeInsets.all(22),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Icon(Icons.mark_email_unread_outlined, color: NxColors.purple),
                      const SizedBox(width: 10),
                      Text('Questions?', style: context.text.titleMedium),
                    ]),
                    const SizedBox(height: 6),
                    SelectableText('Write to us at $_contact and we’ll get back to you.', style: TextStyle(color: nx.muted, height: 1.5)),
                    const SizedBox(height: 16),
                    GlowCta(
                      onPressed: () => _switch(_kind == LegalKind.privacy ? LegalKind.terms : LegalKind.privacy),
                      label: _kind == LegalKind.privacy ? 'Read the Terms of Service' : 'Read the Privacy Policy',
                      height: 52,
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),

        // Sticky glass header: back, compact title, chips and the reading-progress bar.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: ClipRect(
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: ValueListenableBuilder<double>(
                valueListenable: _scrolled,
                builder: (context, px, child) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: nx.bg.withValues(alpha: (0.45 + px / 400).clamp(0.45, 0.8)),
                    border: Border(bottom: BorderSide(color: nx.border.withValues(alpha: (px / 120).clamp(0.0, 1.0)))),
                  ),
                  child: child,
                ),
                child: Padding(
                  padding: EdgeInsets.only(top: topInset),
                  child: SizedBox(
                    height: headerH,
                    child: Column(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 16, 0),
                        child: Row(children: [
                          LiquidIconButton(
                            icon: Icons.arrow_back_rounded,
                            tooltip: 'Back',
                            onPressed: () => context.canPop() ? context.pop() : context.go(signedIn ? '/app' : '/welcome'),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: ValueListenableBuilder<double>(
                              valueListenable: _scrolled,
                              builder: (context, px, _) {
                                final v = ((px - 60) / 80).clamp(0.0, 1.0);
                                return Opacity(
                                  opacity: v,
                                  child: Transform.translate(
                                    offset: Offset(0, 10 * (1 - v)),
                                    child: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                                  ),
                                );
                              },
                            ),
                          ),
                          const RabbitLogo(size: 18),
                        ]),
                      ),
                      const Spacer(),
                      SizedBox(
                        height: 40,
                        child: SingleChildScrollView(
                          controller: _chipScroll,
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: ValueListenableBuilder<int>(
                            valueListenable: _active,
                            builder: (context, a, _) => Row(children: [
                              for (final (i, (heading, _)) in _sections.indexed)
                                Padding(
                                  key: _chipKeys[i],
                                  padding: const EdgeInsets.only(right: 8),
                                  child: _Chip(label: heading, number: i + 1, active: a == i, onTap: () => _jump(i)),
                                ),
                            ]),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      // Reading progress.
                      ValueListenableBuilder<double>(
                        valueListenable: _progress,
                        builder: (context, p, _) => Align(
                          alignment: Alignment.centerLeft,
                          child: AnimatedFractionallySizedBox(
                            duration: const Duration(milliseconds: 120),
                            widthFactor: p,
                            child: Container(
                              height: 3,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(colors: [NxColors.indigo, NxColors.purple, NxColors.teal]),
                                boxShadow: [BoxShadow(color: NxColors.purple.withValues(alpha: 0.5), blurRadius: 6)],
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
          ),
        ),

        // Back to top.
        Positioned(
          right: 18,
          bottom: 22 + MediaQuery.paddingOf(context).bottom,
          child: ValueListenableBuilder<double>(
            valueListenable: _scrolled,
            builder: (context, px, _) {
              final show = px > 500;
              return IgnorePointer(
                ignoring: !show,
                child: AnimatedScale(
                  scale: show ? 1 : 0.4,
                  duration: const Duration(milliseconds: 380),
                  curve: Curves.easeOutBack,
                  child: AnimatedOpacity(
                    opacity: show ? 1 : 0,
                    duration: const Duration(milliseconds: 240),
                    child: Stack(alignment: Alignment.center, children: [
                      // Progress ring around the button.
                      ValueListenableBuilder<double>(
                        valueListenable: _progress,
                        builder: (context, p, _) => SizedBox.square(
                          dimension: 58,
                          child: CircularProgressIndicator(value: p, strokeWidth: 2.5, color: NxColors.purple, backgroundColor: nx.border.withValues(alpha: 0.5)),
                        ),
                      ),
                      DepthCircle(
                        size: 48,
                        tooltip: 'Back to top',
                        onTap: () => _scroll.animateTo(0, duration: const Duration(milliseconds: 820), curve: Curves.easeInOutCubic),
                        child: const Icon(Icons.arrow_upward_rounded, size: 22),
                      ),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      transitionBuilder: (c, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.8, end: 1.0).animate(a), child: c)),
      child: Container(
        key: ValueKey(text),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(color: nx.raised.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(999), border: Border.all(color: nx.border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: nx.muted),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(color: nx.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}

/// Section chip in the sticky header: springs into a gradient pill when its section is on screen.
class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.number, required this.active, required this.onTap});
  final String label;
  final int number;
  final bool active;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return LiquidPressable(
      onTap: onTap,
      radius: 20,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.symmetric(horizontal: active ? 14 : 12, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: active ? null : nx.raised.withValues(alpha: 0.8),
          gradient: active ? const LinearGradient(colors: [NxColors.indigo, NxColors.purple, NxColors.teal]) : null,
          border: Border.all(color: active ? Colors.white.withValues(alpha: 0.4) : nx.border),
          boxShadow: active ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.35), blurRadius: 12, offset: const Offset(0, 4))] : const [],
        ),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 260),
          style: DefaultTextStyle.of(context).style.merge(TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: active ? Colors.white : nx.muted)),
          child: Text('${number.toString().padLeft(2, '0')}  $label'),
        ),
      ),
    );
  }
}

/// One section: rises in as it scrolls into view; glows and its number badge pulses while it's
/// the section being read.
class _SectionCard extends StatelessWidget {
  const _SectionCard({super.key, required this.index, required this.heading, required this.body, required this.active});
  final int index;
  final String heading, body;
  final ValueListenable<int> active;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InViewReveal(
        delay: Duration(milliseconds: index < 3 ? 60 * index : 0),
        child: ValueListenableBuilder<int>(
          valueListenable: active,
          builder: (context, a, child) {
            final on = a == index;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: on ? NxColors.purple.withValues(alpha: 0.55) : Colors.transparent, width: 1.4),
                boxShadow: on ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.10), blurRadius: 18, spreadRadius: -8, offset: const Offset(0, 12))] : const [],
              ),
              child: AnimatedScale(scale: on ? 1 : 0.985, duration: const Duration(milliseconds: 420), curve: Curves.easeOutCubic, child: child),
            );
          },
          child: TiltOnHover(
            maxTilt: 0.02,
            child: GlassPanel(
              radius: 22,
              blur: 12,
              padding: const EdgeInsets.fromLTRB(18, 18, 20, 18),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ValueListenableBuilder<int>(
                  valueListenable: active,
                  builder: (context, a, _) => AnimatedContainer(
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    width: a == index ? 40 : 34,
                    height: a == index ? 40 : 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: a == index ? const [NxColors.indigo, NxColors.purple, NxColors.teal] : [nx.raised, nx.raised],
                      ),
                      border: Border.all(color: a == index ? Colors.white.withValues(alpha: 0.5) : nx.border),
                    ),
                    child: Text((index + 1).toString().padLeft(2, '0'),
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: a == index ? Colors.white : nx.muted)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SizedBox(height: 6),
                    Text(heading, style: context.text.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    SelectableText(body, style: TextStyle(color: nx.muted, height: 1.65, fontSize: 15)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
