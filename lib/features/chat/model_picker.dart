import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/dot_face.dart';
import '../agents/agents_repository.dart';
import 'chat_controller.dart';

Future<ChatTarget?> showTargetPicker(BuildContext context, {ChatTarget? current}) => showModalBottomSheet<ChatTarget>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TargetPicker(current: current),
    );

class _TargetPicker extends ConsumerStatefulWidget {
  const _TargetPicker({this.current});
  final ChatTarget? current;
  @override
  ConsumerState<_TargetPicker> createState() => _TargetPickerState();
}

class _TargetPickerState extends ConsumerState<_TargetPicker> {
  String _q = '';

  bool _match(String s) => _q.isEmpty || s.toLowerCase().contains(_q.toLowerCase());

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final agents = ref.watch(agentsListProvider);
    final catalog = ref.watch(catalogProvider);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: TextField(
            autofocus: false,
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(
              hintText: 'Search agents and models',
              prefixIcon: const Icon(Icons.search_rounded),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: nx.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: nx.border)),
            ),
          ),
        ),
        Expanded(
          child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
            _header(context, 'Your agents', 'They remember, use your knowledge and learn from feedback.'),
            ...agents.when(
              loading: () => [const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))],
              error: (e, _) => [ListTile(title: Text(errorText(e)))],
              data: (list) => [
                for (final a in list.where((a) => _match(a.name) || _match(a.description)))
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    selected: widget.current?.agentId == a.id,
                    selectedTileColor: nx.raised,
                    leading: DotFaceAvatar(palette: DotPalette.of(a.color), size: 40, style: AvatarStyle.of(a.avatarStyle)),
                    title: Text(a.name),
                    subtitle: Text('${a.model} · ${a.memoryCount} memories', maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(context, ChatTarget.agent(a)),
                  ),
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  leading: CircleAvatar(backgroundColor: nx.raised, child: Icon(Icons.add_rounded, color: nx.ink)),
                  title: const Text('Create an agent'),
                  onTap: () {
                    Navigator.pop(context);
                    context.go('/agents/new');
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            _header(context, 'Models', 'Chat directly with a model. Nothing is learned.'),
            ...catalog.when(
              loading: () => [const SizedBox.shrink()],
              error: (e, _) => [ListTile(title: Text(errorText(e)))],
              data: (cat) => [
                if (cat.free.enabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: Text(
                      cat.free.remaining > 0
                          ? '${cat.free.remaining} of ${cat.free.dailyLimit} free messages left today'
                          : 'Free messages are used up for today. They reset at midnight UTC.',
                      style: TextStyle(color: cat.free.remaining > 0 ? NxColors.accentLavender : nx.danger, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                for (final p in cat.providers)
                  if (cat.models.any((m) => m.provider == p.id && (_match(m.name) || _match(p.label)))) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
                      child: Row(children: [
                        Text(p.label, style: TextStyle(fontWeight: FontWeight.w600, color: nx.muted)),
                        const Spacer(),
                        if (!p.configured && p.id != 'free')
                          TextButton(
                            onPressed: () {
                              Navigator.pop(context);
                              context.go(p.id == 'anthropic' ? '/connect/claude' : '/keys');
                            },
                            child: Text(p.id == 'anthropic' ? 'Connect Claude' : (p.requiresKey ? 'Add key' : 'Not enabled')),
                          ),
                      ]),
                    ),
                    for (final m in cat.models.where((m) => m.provider == p.id && (_match(m.name) || _match(p.label))))
                      ListTile(
                        enabled: m.available,
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        selected: widget.current?.agentId == null && widget.current?.model == m.id,
                        selectedTileColor: nx.raised,
                        title: Text(m.name),
                        subtitle: Text(m.available ? m.description : 'Unavailable: add your ${p.label} key'),
                        trailing: m.capabilities.contains('reasoning') ? const Icon(Icons.psychology_alt_outlined, size: 18) : null,
                        onTap: () => Navigator.pop(context, ChatTarget.model(m)),
                      ),
                  ],
              ],
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _header(BuildContext context, String title, String sub) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: context.text.titleMedium),
          Text(sub, style: TextStyle(color: context.nx.muted, fontSize: 13)),
        ]),
      );
}
