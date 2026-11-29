import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../chat/chat_lock.dart';
import '../../widgets/motion.dart';

class _Conv {
  _Conv(this.id, this.title, this.model, this.agentName, this.pinned, this.archived, this.updatedAt, this.locked);
  final String id, title, model;
  final String? agentName;
  final bool pinned, archived, locked;
  final DateTime updatedAt;
  factory _Conv.fromJson(Map j) => _Conv(j['id'] as String, j['title'] as String, j['model'] as String, j['agentName'] as String?,
      j['pinned'] as bool, j['archived'] as bool, parseDate(j['updatedAt']), (j['locked'] as bool?) ?? false);
}

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});
  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final _items = <_Conv>[];
  String _q = '';
  bool _archived = false;
  bool _lockedView = false;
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
        'archived': '$_archived',
        if (_lockedView) 'locked': 'true',
        if (!reset && _nextBefore != null) 'before': _nextBefore!,
      }) as Map;
      final list = (data['conversations'] as List).map((e) => _Conv.fromJson(e as Map)).toList();
      setState(() {
        if (reset) _items.clear();
        _items.addAll(list);
        _nextBefore = data['nextBefore'] as String?;
        if (!_lockedView) _lockedCount = (data['lockedCount'] as num?)?.toInt() ?? 0;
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

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return PageBody(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const PageTitle('History', subtitle: 'Search every chat by title or message.'),
        TextField(
          onChanged: _search,
          decoration: InputDecoration(
            hintText: 'Search chats',
            prefixIcon: const Icon(Icons.search_rounded),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: nx.border)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: nx.border)),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          ChoiceChip(label: const Text('Active'), selected: !_archived && !_lockedView, onSelected: (_) {
            setState(() {
              _archived = false;
              _lockedView = false;
            });
            _load(reset: true);
          }),
          const SizedBox(width: 8),
          ChoiceChip(label: const Text('Archived'), selected: _archived && !_lockedView, onSelected: (_) {
            setState(() {
              _archived = true;
              _lockedView = false;
            });
            _load(reset: true);
          }),
          const SizedBox(width: 8),
          ChoiceChip(
            avatar: const Icon(Icons.lock_rounded, size: 16),
            label: Text(_lockedCount > 0 ? 'Locked ($_lockedCount)' : 'Locked'),
            selected: _lockedView,
            onSelected: (_) async {
              if (!await ensureUnlocked(context, ref)) return;
              setState(() {
                _lockedView = true;
                _archived = false;
              });
              _load(reset: true);
            },
          ),
        ]),
        const SizedBox(height: 8),
        Expanded(
          child: _error != null && _items.isEmpty
              ? ErrorView(message: _error!, onRetry: () => _load(reset: true))
              : _items.isEmpty && !_loading
                  ? EmptyState(
                      title: _q.isEmpty ? (_archived ? 'Nothing archived' : 'No chats yet') : 'No matches',
                      message: _q.isEmpty ? 'Your conversations will appear here.' : 'Try different words.',
                      action: _q.isEmpty && !_archived ? FilledButton(onPressed: () => context.go('/app'), child: const Text('Start a chat')) : null,
                    )
                  : ListView.builder(
                      itemCount: _items.length + 1,
                      itemBuilder: (context, i) {
                        if (i == _items.length) {
                          if (_loading) return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
                          if (_nextBefore != null) return Center(child: TextButton(onPressed: _load, child: const Text('Load more')));
                          return const SizedBox(height: 40);
                        }
                        final c = _items[i];
                        return Reveal(index: i % 12, key: ValueKey(c.id), child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          leading: LiquidIcon(c.locked ? Icons.lock_rounded : (c.pinned ? Icons.push_pin_rounded : Icons.chat_bubble_outline_rounded), size: 20, color: c.pinned || c.locked ? nx.ink : nx.muted),
                          title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${c.agentName ?? c.model}  ·  ${relativeTime(c.updatedAt)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          onTap: () => context.go('/app/c/${c.id}'),
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Chat options',
                            onSelected: (v) => switch (v) {
                              'lock' => _lock(c, !c.locked),
                              'rename' => _rename(c),
                              'pin' => _patch(c, {'pinned': !c.pinned}, c.pinned ? 'Unpinned.' : 'Pinned.'),
                              'archive' => _patch(c, {'archived': !c.archived}, c.archived ? 'Restored.' : 'Archived.'),
                              _ => _delete(c),
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(value: 'lock', child: Text(c.locked ? 'Unlock chat' : 'Lock chat')),
                              const PopupMenuItem(value: 'rename', child: Text('Rename')),
                              PopupMenuItem(value: 'pin', child: Text(c.pinned ? 'Unpin' : 'Pin')),
                              PopupMenuItem(value: 'archive', child: Text(c.archived ? 'Unarchive' : 'Archive')),
                              PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: nx.danger))),
                            ],
                          ),
                        ));
                      },
                    ),
        ),
      ]),
    );
  }
}
