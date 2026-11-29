import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';

class _Mem {
  _Mem(this.id, this.content, this.category, this.source, this.reason, this.enabled, this.pinned, this.updatedAt);
  final String id, content, category, source;
  final String? reason;
  final bool enabled, pinned;
  final DateTime updatedAt;
  factory _Mem.fromJson(Map j) => _Mem(j['id'] as String, j['content'] as String, j['category'] as String, j['source'] as String, j['reason'] as String?,
      j['enabled'] as bool, j['pinned'] as bool, parseDate(j['updatedAt']));
}

/// Personal memory (stored in your Neon database): what Rabbit AI knows about you across chats.
class MemoryScreen extends ConsumerStatefulWidget {
  const MemoryScreen({super.key});
  @override
  ConsumerState<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends ConsumerState<MemoryScreen> {
  ApiClient get _api => ref.read(apiProvider);
  late Future<(List<_Mem>, bool, bool)> _data = _load();
  final _new = TextEditingController();
  String _cat = 'preference';

  Future<(List<_Mem>, bool, bool)> _load() async {
    final d = await _api.get('/v1/memory') as Map;
    final s = Map<String, dynamic>.from(d['settings'] as Map);
    return ((d['memories'] as List).map((m) => _Mem.fromJson(m as Map)).toList(), s['enabled'] as bool, s['auto'] as bool);
  }

  void _reload() => setState(() => _data = _load());

  Future<void> _run(Future<void> Function() f, [String? done]) async {
    try {
      await f();
      if (done != null && mounted) showSnack(context, done);
      _reload();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  Future<void> _edit(_Mem m) async {
    final c = TextEditingController(text: m.content);
    final t = await showLiquidDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit memory'),
        content: SizedBox(width: 420, child: TextField(controller: c, autofocus: true, minLines: 2, maxLines: 5, maxLength: 400)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (t != null && t.length >= 3) await _run(() => _api.patch('/v1/memory/${m.id}', {'content': t}));
  }

  String _sourceLabel(String s) => switch (s) {
        'conversation' => 'Learned from a chat',
        'explicit' => 'You asked me to remember',
        _ => 'You added',
      };

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return SingleChildScrollView(
      child: PageBody(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PageTitle('Memory', subtitle: 'What Rabbit AI remembers about you across chats, saved in your account’s Neon database. You control all of it.', onBack: () => context.canPop() ? context.pop() : context.go('/profile')),
          FutureBuilder<(List<_Mem>, bool, bool)>(
            future: _data,
            builder: (context, snap) {
              if (snap.hasError) return ErrorView(message: errorText(snap.error!), onRetry: _reload);
              if (!snap.hasData) return const ShimmerBars(lines: 6);
              final (list, enabled, auto) = snap.data!;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Reveal(
                  child: GlassPanel(
                    radius: 22,
                    padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                    child: Column(children: [
                      Row(children: [
                        const LiquidIcon(Icons.psychology_alt_outlined, color: NxColors.purple),
                        const SizedBox(width: 12),
                        const Expanded(child: Text('Use memory in chats', style: TextStyle(fontWeight: FontWeight.w600))),
                        LiquidSwitch(value: enabled, onChanged: (v) => _run(() => _api.patch('/v1/memory-settings', {'enabled': v}))),
                      ]),
                      const Divider(height: 18),
                      Row(children: [
                        const LiquidIcon(Icons.auto_awesome_outlined, color: NxColors.indigo),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('Learn from my chats automatically', style: TextStyle(fontWeight: FontWeight.w600)),
                            Text('Saves lasting, non-sensitive preferences. Incognito chats are never used.', style: TextStyle(color: nx.muted, fontSize: 12.5)),
                          ]),
                        ),
                        LiquidSwitch(value: auto, onChanged: enabled ? (v) => _run(() => _api.patch('/v1/memory-settings', {'auto': v})) : null),
                      ]),
                    ]),
                  ),
                ),
                const SizedBox(height: 18),
                Reveal(
                  index: 1,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: TextField(controller: _new, maxLength: 400, decoration: const InputDecoration(hintText: 'e.g. I prefer TypeScript and short answers'))),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
              dropdownColor: Theme.of(context).extension<NxColors>()!.surface,
                      value: _cat,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 'preference', child: Text('Preference')),
                        DropdownMenuItem(value: 'fact', child: Text('Fact')),
                        DropdownMenuItem(value: 'instruction', child: Text('Always do')),
                      ],
                      onChanged: (v) => setState(() => _cat = v ?? 'preference'),
                    ),
                    LiquidIconButton(
                      icon: Icons.add_circle_outline_rounded,
                      tooltip: 'Add memory',
                      onPressed: () {
                        final t = _new.text.trim();
                        if (t.length < 3) return;
                        _new.clear();
                        _run(() => _api.post('/v1/memory', {'content': t, 'category': _cat}), 'Remembered.');
                      },
                    ),
                  ]),
                ),
                if (list.isEmpty)
                  const EmptyState(title: 'Nothing remembered yet', message: 'Say “remember that…” in any chat, or add something here.')
                else ...[
                  Row(children: [
                    AnimatedCount(list.length, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    Text('  memories', style: TextStyle(color: nx.muted)),
                    const Spacer(),
                    TextButton(
                      onPressed: () async {
                        if (await confirmDialog(context, title: 'Clear all memory?', message: 'Deletes everything Rabbit AI remembers about you. Agent memories are kept.', confirmLabel: 'Clear all', destructive: true)) {
                          await _run(() => _api.delete('/v1/memory'), 'Memory cleared.');
                        }
                      },
                      child: Text('Clear all', style: TextStyle(color: nx.danger)),
                    ),
                  ]),
                  for (final (i, m) in list.indexed)
                    Reveal(
                      index: i,
                      key: ValueKey(m.id),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: SurfaceCard(
                          onTap: () => _edit(m),
                          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                          child: Row(children: [
                            LiquidIconButton(
                              icon: m.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                              tooltip: m.pinned ? 'Unpin' : 'Pin: always use',
                              active: m.pinned,
                              size: 36,
                              onPressed: () => _run(() => _api.patch('/v1/memory/${m.id}', {'pinned': !m.pinned})),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(m.content, style: TextStyle(color: m.enabled ? nx.ink : nx.faint, fontWeight: FontWeight.w500)),
                                Text(
                                  '${m.category == 'instruction' ? 'Always do' : m.category[0].toUpperCase() + m.category.substring(1)} · ${_sourceLabel(m.source)} · ${relativeTime(m.updatedAt)}',
                                  style: TextStyle(fontSize: 12, color: m.source == 'conversation' ? NxColors.purple : nx.muted),
                                ),
                              ]),
                            ),
                            LiquidSwitch(value: m.enabled, onChanged: (v) => _run(() => _api.patch('/v1/memory/${m.id}', {'enabled': v}))),
                            LiquidIconButton(icon: Icons.close_rounded, tooltip: 'Delete', size: 34, onPressed: () => _run(() => _api.delete('/v1/memory/${m.id}'))),
                          ]),
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                Text('Each agent also keeps its own memory in Agents → Learning.', style: TextStyle(color: nx.faint, fontSize: 12.5)),
                const SizedBox(height: 40),
              ]);
            },
          ),
        ]),
      ),
    );
  }
}
