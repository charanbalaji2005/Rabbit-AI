import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../chat/chat_lock.dart';
import '../../widgets/motion.dart';

class _Conv {
  _Conv(this.id, this.title, this.model, this.agentId, this.agentName, this.pinned, this.archived, this.updatedAt, this.locked, this.shared);
  final String id, title, model;
  final String? agentId, agentName;
  final bool pinned, archived, locked, shared;
  final DateTime updatedAt;
  factory _Conv.fromJson(Map j) => _Conv(j['id'] as String, j['title'] as String, j['model'] as String, j['agentId'] as String?, j['agentName'] as String?,
      j['pinned'] as bool, j['archived'] as bool, parseDate(j['updatedAt']), (j['locked'] as bool?) ?? false, (j['shared'] as bool?) ?? false);
}

enum _View { active, archived, locked }

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});
  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _items = <_Conv>[];
  String _q = '';
  _View _view = _View.active;
  int _lockedCount = 0;
  bool _loading = false;
  String? _error;
  String? _nextBefore;
  Timer? _debounce;

  ApiClient get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load({bool reset = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.get('/v1/conversations', query: {
        if (_q.isNotEmpty) 'q': _q,
        'archived': '${_view == _View.archived}',
        if (_view == _View.locked) 'locked': 'true',
        if (!reset && _nextBefore != null) 'before': _nextBefore!,
      }) as Map;
      final list = (data['conversations'] as List).map((e) => _Conv.fromJson(e as Map)).toList();
      setState(() {
        if (reset) _items.clear();
        _items.addAll(list);
        _nextBefore = data['nextBefore'] as String?;
        if (_view != _View.locked) _lockedCount = (data['lockedCount'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _search(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _q = v.trim();
      _load(reset: true);
    });
  }

  Future<void> _setView(_View v) async {
    if (v == _view) return;
    if (v == _View.locked && !await ensureUnlocked(context, ref)) return;
    setState(() => _view = v);
    _load(reset: true);
  }

  Future<void> _patch(_Conv c, Map<String, dynamic> body, String done) async {
    try {
      await _api.patch('/v1/conversations/${c.id}', body);
      if (mounted) showSnack(context, done);
      _load(reset: true);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _lock(_Conv c, bool lock) async {
    final cl = ref.read(chatLockProvider);
    try {
      if (lock && !await cl.hasPin()) {
        if (!mounted || !await setupPin(context, ref)) return;
      }
      if (!lock && (!mounted || !await ensureUnlocked(context, ref))) return;
      await _api.patch('/v1/conversations/${c.id}', {'locked': lock});
      if (mounted) showSnack(context, lock ? 'Locked. Find it under Locked.' : 'Unlocked.');
      _load(reset: true);
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _rename(_Conv c) async {
    final ctl = TextEditingController(text: c.title);
    final t = await showLiquidDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename chat'),
        content: SizedBox(width: 400, child: TextField(controller: ctl, autofocus: true, maxLength: 120)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Rename')),
        ],
      ),
    );
    if (t != null && t.isNotEmpty) await _patch(c, {'title': t}, 'Renamed.');
  }

  Future<void> _delete(_Conv c) async {
    final ok = await confirmDialog(context, title: 'Delete this chat?', message: '“${c.title}” and its messages are deleted permanently.', confirmLabel: 'Delete', destructive: true);
    if (!ok) return;
    try {
      await _api.delete('/v1/conversations/${c.id}');
      setState(() => _items.remove(c));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _share(_Conv c) async {
    if (c.locked) {
      showSnack(context, 'Locked chats can’t be shared. Unlock it first.');
      return;
    }
    final changed = await showLiquidDialog<bool>(context: context, builder: (_) => _ShareSheet(api: _api, conv: c));
    if (changed == true) _load(reset: true);
  }

  Future<void> _apiKey(_Conv c) async {
    final changed = await showLiquidDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _ApiKeySheet(api: _api, conv: c));
    if (changed == true) _load(reset: true);
  }

  void _onMenu(_Conv c, String v) => switch (v) {
        'share' => _share(c),
        'apikey' => _apiKey(c),
        'lock' => _lock(c, !c.locked),
        'rename' => _rename(c),
        'pin' => _patch(c, {'pinned': !c.pinned}, c.pinned ? 'Unpinned.' : 'Pinned.'),
        'archive' => _patch(c, {'archived': !c.archived}, c.archived ? 'Restored.' : 'Archived.'),
        _ => _delete(c),
      };

  List<GlassMenuItem<String>> _menu(_Conv c) => [
        GlassMenuItem(value: 'share', icon: c.shared ? Icons.link_rounded : Icons.ios_share_rounded, label: c.shared ? 'Shared link' : 'Share chat', subtitle: c.shared ? 'Copy or stop sharing' : 'Read-only public link', accent: true),
        const GlassMenuItem(value: 'apikey', icon: Icons.key_rounded, label: 'Create API key', subtitle: 'Call this chat from your apps', accent: true),
        GlassMenuItem(value: 'lock', icon: c.locked ? Icons.lock_open_rounded : Icons.lock_outline_rounded, label: c.locked ? 'Unlock chat' : 'Lock chat', dividerBefore: true),
        const GlassMenuItem(value: 'rename', icon: Icons.edit_outlined, label: 'Rename'),
        GlassMenuItem(value: 'pin', icon: c.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded, label: c.pinned ? 'Unpin' : 'Pin'),
        GlassMenuItem(value: 'archive', icon: c.archived ? Icons.unarchive_outlined : Icons.archive_outlined, label: c.archived ? 'Unarchive' : 'Archive'),
        const GlassMenuItem(value: 'delete', icon: Icons.delete_outline_rounded, label: 'Delete', destructive: true, dividerBefore: true),
      ];

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return PageBody(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const PageTitle('History', subtitle: 'Search every chat by title or message.'),
        Reveal(
          index: 1,
          child: LiquidGlass(
            radius: 999,
            blur: 18,
            interactive: true,
            child: TextField(
              onChanged: _search,
              decoration: const InputDecoration(
                hintText: 'Search chats',
                prefixIcon: Icon(Icons.search_rounded),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Reveal(
          index: 2,
          child: SlidingSegments<_View>(
            values: _View.values,
            labels: ['Active', 'Archived', _lockedCount > 0 ? 'Locked ($_lockedCount)' : 'Locked'],
            icons: const [Icons.forum_outlined, Icons.archive_outlined, Icons.lock_outline_rounded],
            selected: _view,
            onChanged: _setView,
            accent: true,
            height: 40,
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _error != null && _items.isEmpty
              ? ErrorView(message: _error!, onRetry: () => _load(reset: true))
              : _items.isEmpty && !_loading
                  ? EmptyState(
                      title: _q.isEmpty ? (_view == _View.archived ? 'Nothing archived' : 'No chats yet') : 'No matches',
                      message: _q.isEmpty ? 'Your conversations will appear here.' : 'Try different words.',
                      action: _q.isEmpty && _view == _View.active ? FilledButton(onPressed: () => context.go('/app'), child: const Text('Start a chat')) : null,
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(top: 4, bottom: 40),
                      itemCount: _items.length + 1,
                      itemBuilder: (context, i) {
                        if (i == _items.length) {
                          if (_loading) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
                          if (_nextBefore != null) return Center(child: TextButton(onPressed: _load, child: const Text('Load more')));
                          return const SizedBox.shrink();
                        }
                        final c = _items[i];
                        return Reveal(
                          index: i % 12,
                          key: ValueKey(c.id),
                          child: _ChatCard(conv: c, nx: nx, menu: GlassMenuButton<String>(tooltip: 'Chat options', items: _menu(c), onSelected: (v) => _onMenu(c, v)), onOpen: () => context.go('/app/c/${c.id}')),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

/// A chat in the list as a glass card: jelly press, hover tilt, and badges for pinned/locked/shared.
class _ChatCard extends StatelessWidget {
  const _ChatCard({required this.conv, required this.nx, required this.menu, required this.onOpen});
  final _Conv conv;
  final NxColors nx;
  final Widget menu;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = conv;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TiltOnHover(
        maxTilt: 0.03,
        child: LiquidPressable(
          onTap: onOpen,
          squash: 0.35,
          radius: 22,
          child: GlassPanel(
            radius: 22,
            blur: 14,
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: c.shared || c.pinned ? const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple, NxColors.teal]) : null,
                  color: c.shared || c.pinned ? null : nx.ink.withValues(alpha: 0.06),
                ),
                child: LiquidIcon(
                  c.locked ? Icons.lock_rounded : (c.pinned ? Icons.push_pin_rounded : (c.shared ? Icons.link_rounded : Icons.chat_bubble_outline_rounded)),
                  size: 19,
                  color: c.shared || c.pinned ? Colors.white : nx.muted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: nx.ink)),
                  const SizedBox(height: 2),
                  Row(children: [
                    Flexible(child: Text('${c.agentName ?? c.model}  ·  ${relativeTime(c.updatedAt)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: nx.muted))),
                    if (c.shared) ...[const SizedBox(width: 6), const _Badge('Shared')],
                  ]),
                ]),
              ),
              menu,
            ]),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), color: NxColors.purple.withValues(alpha: 0.12), border: Border.all(color: NxColors.purple.withValues(alpha: 0.3))),
        child: Text(text, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: NxColors.purple)),
      );
}

/// Glass dialog frame shared by the share and API-key sheets.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.icon, required this.title, required this.subtitle, required this.child, this.closeResult});
  final IconData icon;
  /// Returned when closed with the X, so the list can refresh after a change.
  final bool? closeResult;
  final String title, subtitle;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Material(
            type: MaterialType.transparency,
            // Phones skip live blur, so a near-solid frosted backing keeps the key/link readable;
            // the glass rim, bevel and highlight still sit on top.
            child: DecoratedBox(
              decoration: BoxDecoration(color: nx.surface.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(28)),
              child: LiquidGlass(
              radius: 28,
              blur: 28,
              overlay: true,
              interactive: true,
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 700),
                      curve: Curves.elasticOut,
                      builder: (context, v, child) => Transform.scale(scale: v, child: child),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple, NxColors.teal])),
                        child: Icon(icon, color: Colors.white, size: 22),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                        Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: nx.muted)),
                      ]),
                    ),
                    LiquidIconButton(icon: Icons.close_rounded, tooltip: 'Close', size: 36, onPressed: () => Navigator.of(context).pop(closeResult)),
                  ]),
                  const SizedBox(height: 16),
                  child,
                ]),
              ),
            ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A value in a glass pill with an animated copy button (copy icon morphs into a check).
class _CopyField extends StatefulWidget {
  const _CopyField({required this.value, this.mono = false});
  final String value;
  final bool mono;
  @override
  State<_CopyField> createState() => _CopyFieldState();
}

class _CopyFieldState extends State<_CopyField> {
  bool _copied = false;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      decoration: BoxDecoration(color: nx.ink.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(16), border: Border.all(color: nx.border)),
      child: Row(children: [
        Expanded(
          child: SelectableText(widget.value, maxLines: 2, style: TextStyle(fontSize: 13.5, fontFamily: widget.mono ? 'monospace' : null, fontWeight: FontWeight.w600)),
        ),
        LiquidIconButton(
          tooltip: _copied ? 'Copied' : 'Copy',
          icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
          active: _copied,
          size: 40,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: widget.value));
            HapticFeedback.lightImpact();
            setState(() => _copied = true);
            Future.delayed(const Duration(seconds: 2), () {
              if (mounted) setState(() => _copied = false);
            });
          },
        ),
      ]),
    );
  }
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({required this.api, required this.conv});
  final ApiClient api;
  final _Conv conv;
  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  String? _url;
  String? _error;
  bool _busy = true;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _create();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.api.post('/v1/conversations/${widget.conv.id}/share') as Map;
      setState(() {
        _url = r['url'] as String;
        _changed = !widget.conv.shared;
      });
      if (_changed && mounted) celebrate(context);
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    setState(() => _busy = true);
    try {
      await widget.api.delete('/v1/conversations/${widget.conv.id}/share');
      if (mounted) {
        showSnack(context, 'Sharing stopped. The old link no longer works.');
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      setState(() {
        _error = errorText(e);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return _Sheet(
        icon: Icons.ios_share_rounded,
        title: 'Share chat',
        subtitle: widget.conv.title,
        closeResult: _changed,
        child: AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          child: _busy && _url == null
              ? const Padding(padding: EdgeInsets.all(18), child: Center(child: CircularProgressIndicator()))
              : _error != null && _url == null
                  ? Column(children: [
                      Text(_error!, style: TextStyle(color: nx.danger)),
                      const SizedBox(height: 12),
                      DepthButton(onPressed: _create, variant: DepthVariant.glass, child: const Text('Try again')),
                    ])
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Reveal(child: _CopyField(value: _url!)),
                      const SizedBox(height: 10),
                      Reveal(
                        index: 1,
                        child: Row(children: [
                          Icon(Icons.public_rounded, size: 16, color: nx.muted),
                          const SizedBox(width: 6),
                          Expanded(child: Text('Anyone with the link can read this chat. They can’t reply or see your other chats.', style: TextStyle(fontSize: 12.5, color: nx.muted))),
                        ]),
                      ),
                      const SizedBox(height: 16),
                      Reveal(
                        index: 2,
                        child: GlowCta(
                          onPressed: () => launchUrl(Uri.parse(_url!), mode: LaunchMode.externalApplication),
                          label: 'Open link',
                          icon: Icons.open_in_new_rounded,
                          height: 52,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Reveal(
                        index: 3,
                        child: DepthButton(
                          onPressed: _busy ? null : _stop,
                          variant: DepthVariant.glass,
                          expand: true,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.link_off_rounded, color: nx.danger, size: 19),
                            const SizedBox(width: 8),
                            Text('Stop sharing', style: TextStyle(color: nx.danger)),
                          ]),
                        ),
                      ),
                      if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: nx.danger, fontSize: 12.5))),
                    ]),
        ),
    );
  }
}

class _ApiKeySheet extends StatefulWidget {
  const _ApiKeySheet({required this.api, required this.conv});
  final ApiClient api;
  final _Conv conv;
  @override
  State<_ApiKeySheet> createState() => _ApiKeySheetState();
}

class _ApiKeySheetState extends State<_ApiKeySheet> {
  late final _name = TextEditingController(text: '${widget.conv.title.length > 40 ? widget.conv.title.substring(0, 40) : widget.conv.title} key');
  bool _busy = false;
  String? _error;
  Map? _result;
  bool _saved = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) return setState(() => _error = 'Give the key a name.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.api.post('/v1/conversations/${widget.conv.id}/api-key', {'name': name.length > 60 ? name.substring(0, 60) : name}) as Map;
      setState(() => _result = r);
      if (mounted) celebrate(context);
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final r = _result;
    return _Sheet(
      icon: Icons.key_rounded,
      title: r == null ? 'Create API key' : 'Your API key',
      subtitle: r == null ? 'Call this chat’s assistant from your own apps' : 'Copy it now: it won’t be shown again',
      closeResult: r != null,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: DirectionalSwitcher(
          forward: r != null,
          child: r == null
              ? Column(key: const ValueKey('form'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Reveal(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: NxColors.purple.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(16), border: Border.all(color: NxColors.purple.withValues(alpha: 0.22))),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Icon(Icons.smart_toy_outlined, size: 18, color: NxColors.purple),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.conv.agentName != null
                                ? 'The key calls the agent “${widget.conv.agentName}”, with its instructions, memories and knowledge.'
                                : 'This chat doesn’t use an agent yet. Rabbit AI will create one named after this chat, using ${widget.conv.model}, and link the chat to it. Keys always belong to an agent.',
                            style: const TextStyle(fontSize: 12.5, height: 1.4),
                          ),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Reveal(index: 1, child: PillField(controller: _name, hint: 'Key name', icon: Icons.label_outline_rounded)),
                  if (_error != null) Shake(trigger: _error, child: Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: nx.danger, fontSize: 12.5)))),
                  const SizedBox(height: 16),
                  Reveal(index: 2, child: GlowCta(onPressed: _create, loading: _busy, label: 'Create key', icon: Icons.vpn_key_rounded, height: 52)),
                ])
              : Column(key: const ValueKey('done'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Reveal(child: _CopyField(value: r['secret'] as String, mono: true)),
                  const SizedBox(height: 12),
                  Reveal(index: 1, child: Text('Base URL', style: TextStyle(fontSize: 12, color: nx.muted, fontWeight: FontWeight.w600))),
                  const SizedBox(height: 4),
                  Reveal(index: 1, child: _CopyField(value: r['baseUrl'] as String)),
                  const SizedBox(height: 12),
                  Reveal(
                    index: 2,
                    child: CopyableCode(
                      label: 'Try it (curl)',
                      'curl ${r['baseUrl']}/chat/completions \\\n'
                      '  -H "Authorization: Bearer ${r['secret']}" \\\n'
                      '  -H "Content-Type: application/json" \\\n'
                      '  -d \'{"messages":[{"role":"user","content":"Hello"}]}\'',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Reveal(
                    index: 3,
                    child: CheckboxListTile(
                      value: _saved,
                      onChanged: (v) => setState(() => _saved = v ?? false),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('I’ve saved this key somewhere safe', style: TextStyle(fontSize: 13.5)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Reveal(
                    index: 4,
                    child: GlowCta(onPressed: _saved ? () => Navigator.of(context).pop(true) : null, label: 'Done', icon: Icons.check_rounded, height: 52),
                  ),
                  const SizedBox(height: 8),
                  Reveal(
                    index: 5,
                    child: Center(
                      child: HoverLink(
                        'Manage keys for “${(r['agent'] as Map)['name']}”',
                        onTap: () {
                          if (!_saved) return showSnack(context, 'Tick the box once you’ve saved the key.');
                          Navigator.of(context).pop(true);
                          GoRouter.of(context).go('/agents/${(r['agent'] as Map)['id']}?tab=api');
                        },
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ]),
        ),
      ),
    );
  }
}
