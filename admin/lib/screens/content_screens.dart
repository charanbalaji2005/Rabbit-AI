import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';
import 'users_screen.dart';

/// Shared scaffold for paginated, searchable admin lists.
class _ListPage extends ConsumerStatefulWidget {
  const _ListPage({
    required this.title,
    required this.subtitle,
    required this.path,
    required this.itemsKey,
    required this.columns,
    required this.row,
    this.searchHint,
    this.filters,
    this.filterParam,
    this.extraQuery,
    this.empty = 'Nothing here yet.',
  });
  final String title, subtitle, path, itemsKey, empty;
  final List<String> columns;
  final DataRow Function(BuildContext context, Map<String, dynamic> item, AdminApi api, VoidCallback reload) row;
  final String? searchHint;

  /// value → label; the first is the default.
  final Map<String, String>? filters;
  final String? filterParam;
  final Map<String, Object?> Function(String filter)? extraQuery;

  @override
  ConsumerState<_ListPage> createState() => _ListPageState();
}

class _ListPageState extends ConsumerState<_ListPage> {
  String _q = '';
  late String _filter = widget.filters?.keys.first ?? '';
  int _page = 1;
  int _rev = 0;
  static const _size = 25;

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    return PageScroll(children: [
      PageHeader(widget.title, subtitle: widget.subtitle, actions: [
        if (widget.searchHint != null)
          SearchBox(hint: widget.searchHint!, onChanged: (v) => setState(() {
                _q = v;
                _page = 1;
              })),
      ]),
      if (widget.filters != null) ...[
        Reveal(
          index: 1,
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<String>(
              segments: [for (final e in widget.filters!.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {_filter},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() {
                _filter = s.first;
                _page = 1;
              }),
            ),
          ),
        ),
        const SizedBox(height: 14),
      ],
      AsyncView<Map<String, dynamic>>(
        deps: '$_q|$_filter|$_page|$_rev',
        load: () async {
          final query = <String, Object?>{'q': _q, 'page': _page, 'pageSize': _size};
          if (widget.filterParam != null) query[widget.filterParam!] = _filter;
          if (widget.extraQuery != null) query.addAll(widget.extraQuery!(_filter));
          return (await api.get(widget.path, query: query) as Map).cast<String, dynamic>();
        },
        builder: (context, d, _) {
          final items = asList(d[widget.itemsKey]);
          if (items.isEmpty) return EmptyView(widget.empty);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Reveal(
              index: 2,
              child: GridTable(columns: widget.columns, rows: [for (final i in items) widget.row(context, i, api, () => setState(() => _rev++))]),
            ),
            Pager(page: _page, pageSize: asInt(d['pageSize']) == 0 ? _size : asInt(d['pageSize']), total: asInt(d['total']), onPage: (p) => setState(() => _page = p)),
          ]);
        },
      ),
    ]);
  }
}

Widget _owner(BuildContext context, Map<String, dynamic> i) => Text('${i['ownerEmail'] ?? '—'}', style: TextStyle(color: context.ac.muted, fontSize: 13));

Widget _danger(String tooltip, IconData icon, VoidCallback onTap) => IconButton(tooltip: tooltip, onPressed: onTap, icon: Icon(icon, color: Brand.red, size: 20));

class AgentsScreen extends StatelessWidget {
  const AgentsScreen({super.key});
  @override
  Widget build(BuildContext context) => _ListPage(
        title: 'Agents',
        subtitle: 'Every agent across all users. Instructions and knowledge text are not shown.',
        path: '/agents',
        itemsKey: 'agents',
        searchHint: 'Search agent or owner',
        empty: 'No agents yet.',
        columns: const ['Agent', 'Owner', 'Model', 'Knowledge', 'Memories', 'Examples', 'API keys', 'Learning', 'Updated', ''],
        row: (context, a, api, reload) => DataRow(cells: [
          DataCell(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${a['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            if ('${a['description'] ?? ''}'.isNotEmpty)
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 240), child: Text('${a['description']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.ac.faint, fontSize: 12))),
          ])),
          DataCell(_owner(context, a), onTap: () => context.go('/users/${a['ownerId']}')),
          DataCell(Text('${a['provider']} · ${a['model']}', style: mono(context, size: 12))),
          DataCell(Text(fmtInt(asInt(a['knowledgeSources'])))),
          DataCell(Text(fmtInt(asInt(a['memories'])))),
          DataCell(Text(fmtInt(asInt(a['examples'])))),
          DataCell(Text(fmtInt(asInt(a['apiKeys'])))),
          DataCell(a['learningEnabled'] == true ? const StatusChip('on', color: Brand.emerald) : const StatusChip('off')),
          DataCell(Text(fmtAgo(a['updatedAt']))),
          DataCell(_danger('Delete agent', Icons.delete_outline_rounded, () async {
            if (await typeToConfirm(context, title: 'Delete agent?', message: 'This deletes “${a['name']}” with its knowledge, memories, examples and API keys.', expected: '${a['name']}')) {
              if (await runAction(() => api.post('/agents/${a['id']}/delete'), 'Agent deleted')) reload();
            }
          })),
        ]),
      );
}

class ApiKeysScreen extends StatelessWidget {
  const ApiKeysScreen({super.key});
  @override
  Widget build(BuildContext context) => _ListPage(
        title: 'Agent API keys',
        subtitle: 'Keys users created for their own apps. Only the prefix is ever visible.',
        path: '/api-keys',
        itemsKey: 'keys',
        filters: const {'active': 'Active', 'revoked': 'Revoked', 'all': 'All'},
        filterParam: 'status',
        empty: 'No API keys.',
        columns: const ['Key', 'Agent', 'Owner', 'Scopes', 'Requests', 'Last used', 'Expires', 'Status', ''],
        row: (context, k, api, reload) {
          final revoked = k['revokedAt'] != null;
          final expired = parseDate(k['expiresAt'])?.isBefore(DateTime.now()) ?? false;
          return DataRow(cells: [
            DataCell(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${k['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${k['keyPrefix']}••••', style: mono(context, size: 12, color: context.ac.faint)),
            ])),
            DataCell(Text('${k['agentName'] ?? '—'}')),
            DataCell(_owner(context, k)),
            DataCell(Wrap(spacing: 4, children: [for (final s in (k['scopes'] as List? ?? const [])) StatusChip('$s')])),
            DataCell(Text(fmtInt(asInt(k['requestCount'])))),
            DataCell(Text(fmtAgo(k['lastUsedAt']))),
            DataCell(Text(k['expiresAt'] == null ? 'never' : fmtDate(k['expiresAt']))),
            DataCell(revoked
                ? StatusChip('revoked ${fmtAgo(k['revokedAt'])}', color: Brand.red)
                : expired
                    ? const StatusChip('expired', color: Brand.amber)
                    : const StatusChip('active', color: Brand.emerald)),
            DataCell(revoked
                ? const SizedBox.shrink()
                : _danger('Revoke key', Icons.key_off_rounded, () async {
                    if (await confirmAction(context, title: 'Revoke “${k['name']}”?', message: 'Apps using this key stop working immediately. This can’t be undone.', confirm: 'Revoke', danger: true)) {
                      if (await runAction(() => api.post('/api-keys/${k['id']}/revoke'), 'Key revoked')) reload();
                    }
                  })),
          ]);
        },
      );
}

class ConversationsScreen extends StatelessWidget {
  const ConversationsScreen({super.key});
  @override
  Widget build(BuildContext context) => _ListPage(
        title: 'Conversations',
        subtitle: 'Metadata only. Message text is private and never shown here.',
        path: '/conversations',
        itemsKey: 'conversations',
        searchHint: 'Search title or owner',
        filters: const {'all': 'All', 'shared': 'Shared links'},
        extraQuery: (f) => {'shared': f == 'shared' ? 'true' : null},
        empty: 'No conversations.',
        columns: const ['Title', 'Owner', 'Model', 'Messages', 'Flags', 'Updated', ''],
        row: (context, c, api, reload) => DataRow(cells: [
          DataCell(ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Text('${c['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)))),
          DataCell(_owner(context, c)),
          DataCell(Text('${c['provider']} · ${c['model']}', style: mono(context, size: 12))),
          DataCell(Text(fmtInt(asInt(c['messageCount'])))),
          DataCell(Wrap(spacing: 4, children: [
            if (c['shared'] == true) const StatusChip('shared', color: Brand.teal, icon: Icons.link_rounded),
            if (c['locked'] == true) const StatusChip('locked', color: Brand.purple, icon: Icons.lock_rounded),
          ])),
          DataCell(Text(fmtAgo(c['updatedAt']))),
          DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
            if (c['shared'] == true)
              IconButton(
                tooltip: 'Remove share link',
                onPressed: () async {
                  if (await confirmAction(context, title: 'Remove the public link?', message: 'Anyone with the link loses access.', confirm: 'Unshare')) {
                    if (await runAction(() => api.post('/conversations/${c['id']}/unshare'), 'Share link removed')) reload();
                  }
                },
                icon: const Icon(Icons.link_off_rounded, size: 20),
              ),
            _danger('Delete conversation', Icons.delete_outline_rounded, () async {
              if (await confirmAction(context, title: 'Delete this conversation?', message: 'All of its messages and attachments are deleted permanently.', confirm: 'Delete', danger: true)) {
                if (await runAction(() => api.post('/conversations/${c['id']}/delete'), 'Conversation deleted')) reload();
              }
            }),
          ])),
        ]),
      );
}

class FinetuneScreen extends StatelessWidget {
  const FinetuneScreen({super.key});
  @override
  Widget build(BuildContext context) => _ListPage(
        title: 'Fine-tune jobs',
        subtitle: 'Weight fine-tunes users started with their own provider keys.',
        path: '/finetune-jobs',
        itemsKey: 'jobs',
        empty: 'No fine-tune jobs yet.',
        columns: const ['Agent', 'Owner', 'Provider', 'Base model', 'Examples', 'Status', 'Result', 'Started'],
        row: (context, j, api, reload) {
          final status = '${j['status']}';
          final color = switch (status) { 'succeeded' => Brand.emerald, 'failed' || 'cancelled' => Brand.red, _ => Brand.amber };
          return DataRow(cells: [
            DataCell(Text('${j['agentName'] ?? '—'}', style: const TextStyle(fontWeight: FontWeight.w700))),
            DataCell(_owner(context, j)),
            DataCell(Text('${j['provider']}')),
            DataCell(Text('${j['baseModel']}', style: mono(context, size: 12))),
            DataCell(Text(fmtInt(asInt(j['exampleCount'])))),
            DataCell(StatusChip(status, color: color)),
            DataCell(ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text('${j['fineTunedModel'] ?? j['error'] ?? '—'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: mono(context, size: 12, color: j['error'] != null ? Brand.red : null)),
            )),
            DataCell(Text(fmtDate(j['createdAt']))),
          ]);
        },
      );
}
