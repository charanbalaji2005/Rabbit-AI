import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/router.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../auth/auth_repository.dart';

class SharedChat {
  SharedChat(this.title, this.model, this.sharedBy, this.sharedAt, this.messages);
  final String title, model, sharedBy;
  final DateTime? sharedAt;
  final List<({String role, String content, String? model})> messages;

  factory SharedChat.fromJson(Map j) => SharedChat(
        j['title'] as String? ?? 'Shared chat',
        j['model'] as String? ?? '',
        j['sharedBy'] as String? ?? 'Someone',
        j['sharedAt'] == null ? null : DateTime.tryParse(j['sharedAt'] as String),
        [
          for (final m in (j['messages'] as List? ?? const []))
            (role: (m as Map)['role'] as String, content: m['content'] as String? ?? '', model: m['model'] as String?),
        ],
      );
}

/// A chat someone shared (opened from `https://…/s/<token>` or `rabbitai://open/s/<token>`).
/// Anyone can read it; "Continue this chat" copies it into your account so you can reply.
class SharedChatScreen extends ConsumerStatefulWidget {
  const SharedChatScreen({super.key, required this.token});
  final String token;
  @override
  ConsumerState<SharedChatScreen> createState() => _SharedChatScreenState();
}

class _SharedChatScreenState extends ConsumerState<SharedChatScreen> {
  late Future<SharedChat> _chat = _load();
  bool _continuing = false;

  Future<SharedChat> _load() async => SharedChat.fromJson(await ref.read(apiProvider).get('/api/share/${widget.token}') as Map);

  Future<void> _continue() async {
    final signedIn = ref.read(authControllerProvider).valueOrNull != null;
    if (!signedIn) {
      // Come straight back here after sign-up / sign-in, then continue.
      openAfterSignIn('/s/${widget.token}');
      context.go('/auth?mode=register');
      return;
    }
    setState(() => _continuing = true);
    try {
      final r = await ref.read(apiProvider).post('/v1/shared/${widget.token}/continue') as Map;
      HapticFeedback.mediumImpact();
      if (mounted) context.go('/app/c/${r['conversationId']}');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final signedIn = ref.watch(authControllerProvider).valueOrNull != null;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: FutureBuilder<SharedChat>(
          future: _chat,
          builder: (context, snap) {
            final header = Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: LiquidGlass(
                radius: 999,
                blur: 18,
                interactive: true,
                padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
                child: Row(children: [
                  LiquidIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    size: 38,
                    onPressed: () => context.canPop() ? context.pop() : context.go(signedIn ? '/history' : '/welcome'),
                  ),
                  const SizedBox(width: 4),
                  const RabbitLogo(size: 17),
                  const SizedBox(width: 10),
                  // Only the badge shrinks (with an ellipsis) on narrow screens or large text sizes.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: NxColors.purple.withValues(alpha: 0.1),
                        border: Border.all(color: NxColors.purple.withValues(alpha: 0.25)),
                      ),
                      child: const Text('Shared · read-only', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: NxColors.purple)),
                      ),
                    ),
                  ),
                ]),
              ),
            );
            if (snap.connectionState != ConnectionState.done) {
              return Column(children: [header, const Expanded(child: Padding(padding: EdgeInsets.all(24), child: ShimmerBars(lines: 6)))]);
            }
            if (snap.hasError) {
              return Column(children: [
                header,
                Expanded(
                  child: ErrorView(
                    message: snap.error is ApiException && (snap.error as ApiException).status == 404
                        ? 'This link isn’t available. The owner may have stopped sharing this chat.'
                        : errorText(snap.error!),
                    onRetry: () => setState(() => _chat = _load()),
                  ),
                ),
              ]);
            }
            final chat = snap.data!;
            return Stack(children: [
              CustomScrollView(slivers: [
                SliverToBoxAdapter(child: header),
                SliverToBoxAdapter(
                  child: PageBody(
                    maxWidth: 780,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 22, bottom: 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Reveal(child: ShimmerText(chat.title, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.8, height: 1.15))),
                        const SizedBox(height: 6),
                        Reveal(
                          index: 1,
                          child: Text(
                            'Shared by ${chat.sharedBy}${chat.sharedAt != null ? ' · ${relativeTime(chat.sharedAt!)}' : ''}${chat.model.isNotEmpty ? ' · ${chat.model}' : ''}',
                            style: TextStyle(color: nx.muted, fontSize: 13),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.only(bottom: 150),
                  sliver: SliverList.builder(
                    itemCount: chat.messages.length,
                    itemBuilder: (context, i) {
                      final m = chat.messages[i];
                      return PageBody(maxWidth: 780, child: Reveal(index: i.clamp(0, 10), offset: 14, child: _Bubble(role: m.role, content: m.content, model: m.model)));
                    },
                  ),
                ),
              ]),
              // Composer-style dock: the hand-off to continue the conversation.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [nx.bg, nx.bg.withValues(alpha: 0)])),
                  child: PageBody(
                    maxWidth: 780,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 24, 0, 14),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        GlowCta(
                          onPressed: _continuing ? null : _continue,
                          loading: _continuing,
                          label: signedIn ? 'Continue this chat' : 'Sign up to continue this chat',
                          icon: Icons.chat_rounded,
                          height: 56,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          signedIn ? 'A copy is added to your chats. The original stays unchanged.' : 'Free to join. You’ll come right back to this chat.',
                          style: TextStyle(fontSize: 12, color: nx.faint),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.role, required this.content, this.model});
  final String role, content;
  final String? model;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final text = content.replaceAll(RegExp(r'\n\n<attachment name="([^"]*)">[\s\S]*?</attachment>'), '\n\n📎 attachment');
    if (role == 'user') {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 7),
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.only(topLeft: Radius.circular(20), topRight: Radius.circular(20), bottomLeft: Radius.circular(20), bottomRight: Radius.circular(6)),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple]),
            boxShadow: [BoxShadow(color: NxColors.indigo.withValues(alpha: 0.25), blurRadius: 16, offset: const Offset(0, 6))],
          ),
          child: SelectableText(text, style: const TextStyle(fontSize: 15.5, height: 1.45, color: Colors.white)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 32,
          height: 32,
          margin: const EdgeInsets.only(top: 2, right: 10),
          decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple, NxColors.teal])),
          child: const Center(child: Text('🐰', style: TextStyle(fontSize: 15))),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            GlassPanel(
              radius: 20,
              blur: 12,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: MarkdownBody(
                data: text,
                selectable: true,
                styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
                  p: TextStyle(fontSize: 15.5, height: 1.5, color: nx.ink),
                  code: TextStyle(fontFamily: 'monospace', fontSize: 13.5, backgroundColor: nx.ink.withValues(alpha: 0.06)),
                  codeblockDecoration: BoxDecoration(color: nx.ink.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            if (model != null && model!.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4, left: 6), child: Text(model!, style: TextStyle(fontSize: 11, color: nx.faint))),
          ]),
        ),
      ]),
    );
  }
}
