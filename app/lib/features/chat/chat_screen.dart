import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/dot_face.dart';
import '../agents/agents_repository.dart';
import '../auth/auth_repository.dart';
import '../local/image_gen.dart';
import '../local/local_llm.dart';
import 'chat_controller.dart';
import 'composer.dart';
import 'message_view.dart';
import 'model_picker.dart';
import '../../widgets/motion.dart';
import '../../widgets/glass.dart';
import 'chat_lock.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, this.conversationId, this.agentId, this.offlineOnly = false});
  final String? conversationId;
  final String? agentId;

  /// Only the on-device models (no account or network needed), e.g. the /offline route.
  final bool offlineOnly;
  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  late final ChatController _chat = ChatController(ref.read(apiProvider), conversationId: widget.conversationId);
  final _scroll = ScrollController();
  bool _stickToBottom = true;
  bool _listening = false;

  /// New-chat cinematic state, per conversation: it plays on the first message of a
  /// genuinely new chat only (this screen instance), never for later messages or reopened chats.
  bool _cinematicDone = false;
  int _cinematic = 0;
  bool _showJump = false;

  /// Why on-device chat can't start (offline-only mode), e.g. no model bundled in this build.
  String? _offlineProblem;

  /// Finished messages don't change while a reply streams, so their widgets are reused
  /// instead of re-parsing their Markdown on every streamed token.
  final _msgCache = <ChatMsg, (String, Widget)>{};
  double _lastInset = 0;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_onChat);
    _scroll.addListener(_onScroll);
    _init();
  }

  Future<void> _init() async {
    if (widget.conversationId != null) {
      await _chat.load();
      final agentId = _chat.target?.agentId;
      if (agentId != null) {
        try {
          final agent = await ref.read(agentsRepositoryProvider).get(agentId);
          _chat.target = ChatTarget.agent(agent);
        } catch (_) {/* agent deleted: keep the model */}
      }
      _jumpToBottom();
      return;
    }
    final llm = LocalLlm.instance;
    if (widget.offlineOnly) {
      final m = await llm.preferredModel();
      if (!mounted) return;
      if (m != null) {
        _chat.setTarget(ChatTarget.local(m), remember: false);
        _warm(m.id);
      } else {
        setState(() => _offlineProblem = llm.status?.unsupportedReason ??
            'This build doesn’t include an on-device model. Rebuild it with model-compression/bundle_models.py.');
      }
      return;
    }
    final repo = ref.read(agentsRepositoryProvider);
    try {
      if (widget.agentId != null) {
        _chat.setTarget(ChatTarget.agent(await repo.get(widget.agentId!)));
        return;
      }
      final last = await ChatTarget.loadLast();
      if (last != null && !last.isLocal) {
        _chat.setTarget(last);
        return;
      }
      if (last != null) {
        final m = (await llm.refresh()).usable.where((x) => x.id == last.model).firstOrNull;
        if (m != null) {
          _chat.setTarget(ChatTarget.local(m));
          _warm(m.id);
          return;
        }
      }
      // Default AI: the compressed model bundled in the app. It runs on the phone, so chat
      // works the moment the app opens, with or without a connection.
      final local = await llm.preferredModel();
      if (local != null) {
        _chat.setTarget(ChatTarget.local(local), remember: false);
        _warm(local.id);
        return;
      }
      // Default AI: the free Groq tier (the server lists its preferred Groq model first).
      final cat = await repo.catalog();
      final groq = cat.models.where((m) => m.available && m.provider == 'free').firstOrNull;
      if (groq != null) {
        _chat.setTarget(ChatTarget.model(groq), remember: false);
        return;
      }
      final agents = await repo.list();
      if (agents.isNotEmpty) {
        _chat.setTarget(ChatTarget.agent(agents.first), remember: false);
        return;
      }
      final model = cat.models.where((m) => m.available).firstOrNull;
      if (model != null) _chat.setTarget(ChatTarget.model(model), remember: false);
    } catch (_) {/* user picks manually */}
  }

  /// Loads and primes the on-device model in the background so the first reply starts quickly.
  void _warm(String id) {
    LocalLlm.instance.prime(id); // never throws; errors are shown when the user sends
  }

  void _onChat() {
    if (!mounted) return;
    setState(() {});
    if (_stickToBottom) WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final distance = _scroll.position.maxScrollExtent - _scroll.position.pixels;
    _stickToBottom = distance < 80;
    final show = distance > 400;
    if (show != _showJump) setState(() => _showJump = show);
  }

  void _jumpToBottom({bool animate = false}) {
    if (!_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    if (animate) {
      _scroll.animateTo(max, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    } else {
      _scroll.jumpTo(max);
    }
  }

  @override
  void dispose() {
    _chat.removeListener(_onChat);
    _scroll.dispose();
    _chat.dispose();
    super.dispose();
  }

  Future<void> _pickTarget() async {
    if (_chat.messages.isNotEmpty) {
      showSnack(context, 'Start a new chat to switch agent or model.');
      return;
    }
    final t = await showTargetPicker(context, current: _chat.target, offlineOnly: widget.offlineOnly);
    if (t == null) return;
    _chat.setTarget(t, remember: !widget.offlineOnly);
    if (t.isLocal) {
      _warm(t.model);
    } else if (LocalLlm.instance.status?.loadedId != null) {
      // Cloud model chosen: give the on-device model's RAM back (it reloads if the network drops).
      LocalLlm.instance.unload().then((_) {}, onError: (_) {});
    }
  }

  void _send(String text, List<MsgFile> files, [bool? webSearch]) {
    _stickToBottom = true;
    final firstOfNewChat = !_cinematicDone && _chat.messages.isEmpty && _chat.conversationId == null && widget.conversationId == null;
    if (firstOfNewChat) {
      _cinematicDone = true;
      setState(() => _cinematic++);
    }
    _chat.send(text, files: files, webSearch: webSearch);
  }

  Future<void> _toggleLock() async {
    final lock = ref.read(chatLockProvider);
    try {
      if (!_chat.locked) {
        if (!await lock.hasPin()) {
          if (!mounted || !await setupPin(context, ref)) return;
        }
        await _chat.setLocked(true);
        if (mounted) showSnack(context, 'Chat locked. It’s hidden from History until you unlock it.');
      } else {
        if (!mounted || !await ensureUnlocked(context, ref)) return;
        await _chat.setLocked(false);
        if (mounted) showSnack(context, 'Chat unlocked.');
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _unlockAndLoad() async {
    if (await ensureUnlocked(context, ref)) await _chat.load();
  }

  Future<void> _feedback(ChatMsg msg, int value) async {
    String? note;
    if (value == -1 && _chat.target?.isAgent == true) {
      note = await _askCorrection();
      if (note == null) return;
    }
    try {
      final learned = await _chat.giveFeedback(msg, value, note: note);
      if (!mounted) return;
      final name = _chat.target?.agentName ?? 'Your agent';
      showSnack(
        context,
        switch (learned) {
          'example' => 'Saved as an approved example. $name will match this style.',
          'lesson' => 'Lesson noted. $name will remember this correction.',
          _ => value == 0 ? 'Feedback removed.' : 'Thanks for the feedback.',
        },
      );
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<String?> _askCorrection() {
    final c = TextEditingController();
    return showLiquidDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Teach a correction'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('What should the agent do differently next time? It turns this into a lesson it remembers.'),
            const SizedBox(height: 14),
            TextField(
              controller: c,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              maxLength: 1000,
              decoration: const InputDecoration(hintText: 'e.g. Use TypeScript, not JavaScript, and keep answers short.'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Skip')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Teach')),
        ],
      ),
    );
  }

  Widget _messageView(ChatMsg m, DotPalette palette, AvatarStyle style) {
    final sig = '${m.id}|${m.status}|${m.feedback}|${m.content.length}|${m.error}|${m.progress}|${palette.hashCode}|${style.name}|${_chat.target?.isAgent}';
    final hit = _msgCache[m];
    if (hit != null && hit.$1 == sig) return hit.$2;
    final w = MessageView(
      key: ObjectKey(m),
      msg: m,
      palette: palette,
      style: style,
      isAgent: _chat.target?.isAgent ?? false,
      onRetry: () => _chat.retry(m),
      onFeedback: (v) => _feedback(m, v),
    );
    if (_msgCache.length > 300) _msgCache.clear();
    _msgCache[m] = (sig, w);
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).valueOrNull;
    final palette = DotPalette.of(_chat.target?.agentColor);
    final style = AvatarStyle.of(_chat.target?.avatarStyle);
    if (_offlineProblem != null) {
      return EmptyState(title: 'On-device AI isn’t available', message: _offlineProblem!);
    }
    if (_chat.loading) return const Center(child: ShimmerBars(lines: 4));
    if (_chat.loadError != null) return ErrorView(message: _chat.loadError!, onRetry: _chat.load);
    if (_chat.lockedOut) {
      return EmptyState(
        title: 'This chat is locked',
        message: 'Unlock with your PIN or fingerprint to read it.',
        action: DepthButton(onPressed: _unlockAndLoad, height: 46, child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.lock_open_rounded, size: 18), SizedBox(width: 8), Text('Unlock')])),
      );
    }

    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (inset != _lastInset) {
      _lastInset = inset;
      if (_stickToBottom) WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom());
    }

    final composer = Composer(
      draftKey: _chat.conversationId ?? 'new',
      target: _chat.target,
      streaming: _chat.isStreaming,
      onSend: _send,
      onStop: _chat.stop,
      onPickTarget: _pickTarget,
      onListeningChanged: (v) => setState(() => _listening = v),
      onImage: (_chat.target?.isLocal ?? false) && LocalImageGen.instance.platformSupported
          ? (prompt) {
              _stickToBottom = true;
              _chat.generateImage(prompt);
            }
          : null,
      incognito: _chat.incognito,
    );

    final switcher = AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(a), child: child),
      ),
      child: _chat.messages.isEmpty
          ? _Welcome(
              key: const ValueKey('welcome'),
              firstName: user?.firstName ?? '',
              target: _chat.target,
              mood: _listening ? FaceMood.listening : FaceMood.idle,
              palette: palette,
              style: style,
              incognito: _chat.incognito,
              onIncognito: _chat.isLocal ? null : (v) => setState(() => _chat.incognito = v),
              onSuggestion: (s) => _chat.target == null ? _pickTarget() : _send(s, const []),
            )
          : Stack(key: const ValueKey('chat'), children: [
              Column(children: [
                if (_chat.incognito || _chat.isLocal || _chat.conversationId != null)
                  PageBody(
                    maxWidth: 800,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Row(children: [
                        if (_chat.isLocal)
                          const _Badge(icon: Icons.phone_android_rounded, label: 'On this phone · works offline · not saved')
                        else if (_chat.incognito)
                          const _Badge(icon: Icons.visibility_off_rounded, label: 'Incognito · not saved')
                        else if (_chat.locked)
                          const _Badge(icon: Icons.lock_rounded, label: 'Locked chat'),
                        const Spacer(),
                        if (!_chat.incognito && !_chat.isLocal && _chat.conversationId != null)
                          LiquidIconButton(
                            icon: _chat.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                            tooltip: _chat.locked ? 'Unlock chat' : 'Lock chat',
                            active: _chat.locked,
                            onPressed: _toggleLock,
                          ),
                      ]),
                    ),
                  ),
                Expanded(
                  child: ListView.separated(
                    controller: _scroll,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(0, 20, 0, 24),
                    itemCount: _chat.messages.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 22),
                    itemBuilder: (context, i) {
                      final m = _chat.messages[i];
                      final newDay = i == 0 || dayLabel(_chat.messages[i - 1].createdAt) != dayLabel(m.createdAt);
                      return PageBody(
                        maxWidth: 800,
                        child: Column(children: [
                          if (newDay)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Center(
                                child: LiquidGlass(
                                  radius: 999,
                                  blur: 10,
                                  shadow: false,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                  child: Text(dayLabel(m.createdAt), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.nx.muted)),
                                ),
                              ),
                            ),
                          _messageView(m, palette, style),
                        ]),
                      );
                    },
                  ),
                ),
              ]),
              if (_showJump)
                Positioned(
                  right: 0,
                  left: 0,
                  bottom: 12,
                  child: Center(
                    child: CircleControl(
                      size: 40,
                      tooltip: 'Scroll to latest',
                      onTap: () {
                        _stickToBottom = true;
                        _jumpToBottom(animate: true);
                      },
                      child: const Icon(Icons.arrow_downward_rounded, size: 20),
                    ),
                  ),
                ),
            ]),
    );

    final body = Column(children: [
      Expanded(child: switcher),
      PageBody(maxWidth: 800, child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.only(bottom: 16), child: composer))),
    ]);

    return CinematicStage(trigger: _cinematic, originAt: const Alignment(0, -0.38), child: body);
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Reveal(
        child: LiquidGlass(
          radius: 999,
          blur: 12,
          shadow: false,
          tint: const Color(0xFF121214).withValues(alpha: 0.82),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 14, color: Colors.white),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
}

class _Welcome extends StatelessWidget {
  const _Welcome({
    super.key,
    required this.firstName,
    required this.target,
    required this.mood,
    required this.palette,
    required this.onSuggestion,
    this.style = AvatarStyle.sphere,
    this.incognito = false,
    this.onIncognito,
  });

  final String firstName;
  final ChatTarget? target;
  final FaceMood mood;
  final DotPalette palette;
  final AvatarStyle style;
  final ValueChanged<String> onSuggestion;
  final bool incognito;
  final ValueChanged<bool>? onIncognito;

  List<String> get _suggestions => target?.isAgent == true
      ? const [
          'What have you learned about how I like to work?',
          'Summarize what’s in your knowledge base.',
          'Ask me three questions so you can help me better.',
          'Draft a plan for my next task.',
        ]
      : const [
          'Help me build something.',
          'Analyze a document.',
          'Research a topic.',
          'Teach my AI agent something new.',
          'Write an email for me.',
        ];

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    // The composer lives in ChatScreen below this view, so when the keyboard opens the page
    // shrinks and the composer rides up with it instead of being covered.
    return LayoutBuilder(builder: (context, c) {
            final faceSize = (c.maxHeight * 0.26).clamp(72.0, 170.0);
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: c.maxHeight),
                child: PageBody(
            maxWidth: 800,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(height: c.maxHeight * 0.06),
              Reveal(
                child: Row(children: [
                  if (firstName.isNotEmpty) GradientText('Hi, $firstName', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  // On-device chats are never saved, so there's nothing for incognito to change.
                  if (onIncognito != null)
                  LiquidPressable(
                    onTap: () => onIncognito!(!incognito),
                    radius: 999,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: incognito ? const Color(0xFF121214) : Colors.white.withValues(alpha: 0.5),
                        border: Border.all(color: incognito ? Colors.white24 : nx.border),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(incognito ? Icons.visibility_off_rounded : Icons.visibility_outlined, size: 16, color: incognito ? Colors.white : nx.ink),
                        const SizedBox(width: 6),
                        Text(incognito ? 'Incognito on' : 'Incognito', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: incognito ? Colors.white : nx.ink)),
                      ]),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 14),
              Reveal(
                index: 1,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: Text(
                    incognito ? 'Incognito chat' : 'Intelligence that adapts to you.',
                    key: ValueKey(incognito),
                    style: context.text.displaySmall?.copyWith(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -1.1, color: nx.ink),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Reveal(
                index: 2,
                child: Text(
                  incognito
                      ? 'Not saved to History, and your agent won’t learn from it.'
                      : target?.isLocal == true
                          ? 'Runs on this phone with ${target!.label.replaceAll(' · On-device', '')}. No internet needed, and nothing leaves your device.'
                          : target?.isAgent == true
                          ? 'Ask anything, explore ideas, or put ${target!.agentName} to work.'
                          : 'Ask anything, explore ideas, or put your agents to work.',
                  style: TextStyle(color: nx.muted, fontSize: 16),
                ),
              ),
              SizedBox(height: c.maxHeight * 0.04),
              Center(child: DotFace(size: faceSize, mood: incognito ? FaceMood.idle : mood, palette: incognito ? DotPalette.graphite : palette, style: style)),
              SizedBox(height: c.maxHeight * 0.06),
              SizedBox(
                height: 104,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  itemCount: _suggestions.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, i) => Reveal(
                    index: 3 + i,
                    child: SwipeParallax(child: _SuggestionCard(text: _suggestions[i], onTap: () => onSuggestion(_suggestions[i]))),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ]),
          ),
              ),
            );
    });
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return SizedBox(
      width: 158,
      child: LiquidPressable(
        onTap: onTap,
        radius: 18,
        child: Container(
          padding: const EdgeInsets.all(1.2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [NxColors.accentBlue.withValues(alpha: 0.8), NxColors.accentPink.withValues(alpha: 0.6), NxColors.accentLavender],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(color: nx.surface, borderRadius: BorderRadius.circular(17)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 10, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.3, color: nx.ink))),
                Align(alignment: Alignment.bottomRight, child: Icon(Icons.arrow_upward_rounded, size: 18, color: nx.muted)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Swipe effect for items in a horizontal list: cards near the edges tilt away in 3D and
/// shrink slightly, so swiping through them feels like flipping through a deck.
class SwipeParallax extends StatelessWidget {
  const SwipeParallax({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final position = Scrollable.maybeOf(context)?.position;
    if (position == null || (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) return child;
    return AnimatedBuilder(
      animation: position,
      child: child,
      builder: (context, child) {
        final box = context.findRenderObject() as RenderBox?;
        final viewport = box == null || !box.attached || !box.hasSize ? null : RenderAbstractViewport.maybeOf(box);
        if (box == null || viewport == null || !position.hasViewportDimension) return child!;
        final leading = viewport.getOffsetToReveal(box, 0).offset;
        // 0 = card at the left edge, 1 = card at the right edge of the list.
        final t = ((leading - position.pixels) / (position.viewportDimension - box.size.width).clamp(1.0, double.infinity)).clamp(-0.6, 1.6);
        final away = t < 0 ? -t : (t > 1 ? t - 1 : 0.0);
        return Transform(
          alignment: t < 0.5 ? Alignment.centerRight : Alignment.centerLeft,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateY((t - 0.5) * -0.22)
            ..scaleByDouble(1 - 0.08 * away, 1 - 0.08 * away, 1, 1),
          child: Opacity(opacity: (1 - 0.5 * away).clamp(0.0, 1.0), child: child),
        );
      },
    );
  }
}
