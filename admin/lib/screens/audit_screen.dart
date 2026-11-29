import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';
import 'users_screen.dart';

Color _actionColor(String a) {
  if (a.contains('fail') || a.contains('denied') || a.contains('locked')) return Brand.red;
  if (a.contains('delete') || a.contains('ban') || a.contains('revoke') || a.contains('purge')) return Brand.amber;
  if (a.startsWith('auth.')) return Brand.teal;
  return Brand.indigo;
}

IconData _actionIcon(String a) {
  if (a.startsWith('auth.')) return Icons.login_rounded;
  if (a.startsWith('user')) return Icons.person_rounded;
  if (a.startsWith('db')) return Icons.storage_rounded;
  if (a.startsWith('settings')) return Icons.tune_rounded;
  return Icons.bolt_rounded;
}

class AuditScreen extends ConsumerStatefulWidget {
  const AuditScreen({super.key});
  @override
  ConsumerState<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends ConsumerState<AuditScreen> {
  String _q = '';
  String _action = '';
  int _page = 1;
  static const _size = 50;
  final _actionCtl = TextEditingController();

  @override
  void dispose() {
    _actionCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    return PageScroll(children: [
      PageHeader('Audit log', subtitle: 'Every admin sign-in and action. Append-only.', actions: [
        SizedBox(
          width: 200,
          child: TextField(
            controller: _actionCtl,
            decoration: const InputDecoration(hintText: 'Action, e.g. user.ban', prefixIcon: Icon(Icons.filter_alt_outlined), isDense: true),
            onSubmitted: (v) => setState(() {
              _action = v.trim();
              _page = 1;
            }),
          ),
        ),
        SearchBox(hint: 'Search admin, target, details', width: 280, onChanged: (v) => setState(() {
              _q = v;
              _page = 1;
            })),
      ]),
      AsyncView<Map<String, dynamic>>(
        deps: '$_q|$_action|$_page',
        load: () async => (await api.get('/audit', query: {'q': _q, 'action': _action, 'page': _page, 'pageSize': _size}) as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final entries = asList(d['entries']);
          if (entries.isEmpty) return const EmptyView('No audit entries match.', icon: Icons.receipt_long_rounded);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, e) in entries.indexed) Reveal(index: i, offset: 10, child: _AuditTile(entry: e)),
            Pager(page: _page, pageSize: asInt(d['pageSize']) == 0 ? _size : asInt(d['pageSize']), total: asInt(d['total']), onPage: (p) => setState(() => _page = p)),
          ]);
        },
      ),
    ]);
  }
}

class _AuditTile extends StatelessWidget {
  const _AuditTile({required this.entry});
  final Map<String, dynamic> entry;
  @override
  Widget build(BuildContext context) {
    final action = '${entry['action']}';
    final color = _actionColor(action);
    final details = entry['details'];
    final hasDetails = details is Map ? details.isNotEmpty : details != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassCard(
        padding: EdgeInsets.zero,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            enabled: hasDetails,
            shape: const RoundedRectangleBorder(),
            leading: CircleAvatar(radius: 17, backgroundColor: color.withValues(alpha: 0.14), child: Icon(_actionIcon(action), size: 18, color: color)),
            title: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              StatusChip(action, color: color),
              if (entry['targetType'] != null) Text('${entry['targetType']} ${entry['targetId'] ?? ''}', style: mono(context, size: 12, color: context.ac.muted)),
            ]),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${entry['adminEmail'] ?? 'unknown'} · ${entry['ip'] ?? '—'} · ${fmtDate(entry['createdAt'])} (${fmtAgo(entry['createdAt'])})', style: TextStyle(color: context.ac.faint, fontSize: 12)),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: context.ac.raised, borderRadius: BorderRadius.circular(12)),
                child: SelectableText(const JsonEncoder.withIndent('  ').convert(details), style: mono(context, size: 12)),
              ),
              if (entry['userAgent'] != null) ...[
                const SizedBox(height: 6),
                Text('${entry['userAgent']}', style: TextStyle(color: context.ac.faint, fontSize: 11.5)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
