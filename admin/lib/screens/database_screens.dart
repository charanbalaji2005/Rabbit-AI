import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

/// Overview, table sizes and maintenance.
class DatabaseScreen extends ConsumerStatefulWidget {
  const DatabaseScreen({super.key});
  @override
  ConsumerState<DatabaseScreen> createState() => _DatabaseScreenState();
}

class _DatabaseScreenState extends ConsumerState<DatabaseScreen> {
  int _rev = 0;

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    final owner = ref.watch(sessionProvider).admin?.isOwner ?? false;
    return PageScroll(children: [
      PageHeader('Database', subtitle: 'Neon Postgres: health, tables and maintenance. Secret columns are always redacted.', actions: [
        if (owner) FilledButton.icon(onPressed: () => context.go('/database/sql'), icon: const Icon(Icons.terminal_rounded), label: const Text('SQL console')),
        OutlinedButton.icon(onPressed: () => setState(() => _rev++), icon: const Icon(Icons.refresh_rounded), label: const Text('Refresh')),
      ]),
      AsyncView<Map<String, dynamic>>(
        deps: 'o$_rev',
        skeletonLines: 3,
        load: () async => (await api.get('/db/overview') as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final db = (d['database'] as Map? ?? const {}).cast<String, dynamic>();
          final migrations = asList(d['migrations']);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CardGrid(children: [
              Reveal(index: 0, child: GlassCard(child: _Metric(icon: Icons.sd_storage_rounded, label: 'Database size', value: fmtBytes(asInt(db['sizeBytes'])), sub: '${db['name'] ?? ''}'))),
              Reveal(index: 1, child: StatCard(label: 'Tables', value: asInt(d['tables']), icon: Icons.table_chart_rounded, color: Brand.purple)),
              Reveal(index: 2, child: StatCard(label: 'Connections', value: asInt(d['connections']), icon: Icons.cable_rounded, color: Brand.teal)),
              Reveal(index: 3, child: StatCard(label: 'Migrations applied', value: migrations.length, icon: Icons.history_rounded, color: Brand.amber)),
            ]),
            const SizedBox(height: 10),
            Reveal(
              index: 4,
              child: Text('${db['version'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: mono(context, size: 12, color: context.ac.faint)),
            ),
            if (migrations.isNotEmpty) ...[
              const SizedBox(height: 10),
              Reveal(
                index: 5,
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Migration history', style: TextStyle(fontWeight: FontWeight.w700)),
                  children: [
                    for (final m in migrations)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.check_circle_rounded, color: Brand.emerald, size: 18),
                        title: Text('#${m['id']} · ${'${m['hash']}'.substring(0, '${m['hash']}'.length.clamp(0, 12))}', style: mono(context, size: 12)),
                        trailing: Text(fmtDate(m['createdAt'] is num ? DateTime.fromMillisecondsSinceEpoch(asInt(m['createdAt'])).toIso8601String() : m['createdAt'])),
                      ),
                  ],
                ),
              ),
            ],
          ]);
        },
      ),
      const SizedBox(height: 16),
      Reveal(index: 6, child: _Maintenance(onDone: () => setState(() => _rev++))),
      const SizedBox(height: 16),
      AsyncView<Map<String, dynamic>>(
        deps: 't$_rev',
        load: () async => (await api.get('/db/tables') as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final tables = asList(d['tables'])..sort((a, b) => asInt(b['totalBytes']).compareTo(asInt(a['totalBytes'])));
          final maxBytes = tables.isEmpty ? 1 : asInt(tables.first['totalBytes']).clamp(1, 1 << 62);
          return SectionCard(
            title: 'Tables',
            icon: Icons.table_rows_rounded,
            child: Column(children: [
              for (final (i, t) in tables.indexed)
                Reveal(
                  index: i,
                  offset: 8,
                  child: PressScale(
                    onTap: () => context.go('/database/tables/${t['name']}'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: LayoutBuilder(builder: (context, box) {
                        final narrow = box.maxWidth < 560;
                        return Row(children: [
                        const Icon(Icons.table_chart_outlined, size: 18, color: Brand.indigo),
                        const SizedBox(width: 10),
                        SizedBox(width: narrow ? box.maxWidth - 240 : 200, child: Text('${t['name']}', overflow: TextOverflow.ellipsis, style: mono(context).copyWith(fontWeight: FontWeight.w700))),
                        if (!narrow) Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0, end: asInt(t['totalBytes']) / maxBytes),
                              duration: Duration(milliseconds: 600 + i * 40),
                              curve: Curves.easeOutCubic,
                              builder: (context, f, _) => LinearProgressIndicator(value: f, minHeight: 7, backgroundColor: context.ac.raised, color: Brand.purple),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(width: 90, child: Text('~${fmtInt(asInt(t['rows']))} rows', textAlign: TextAlign.right, style: TextStyle(color: context.ac.muted, fontSize: 12.5))),
                        SizedBox(width: 80, child: Text(fmtBytes(asInt(t['totalBytes'])), textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
                        const Icon(Icons.chevron_right_rounded),
                      ]);
                      }),
                    ),
                  ),
                ),
            ]),
          );
        },
      ),
    ]);
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.icon, required this.label, required this.value, this.sub});
  final IconData icon;
  final String label, value;
  final String? sub;
  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: Brand.gradient),
          child: Icon(icon, color: Colors.white),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: context.ac.muted, fontSize: 13, fontWeight: FontWeight.w600)),
            Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            if (sub != null && sub!.isNotEmpty) Text(sub!, style: TextStyle(color: context.ac.faint, fontSize: 12)),
          ]),
        ),
      ]);
}

class _Maintenance extends ConsumerWidget {
  const _Maintenance({required this.onDone});
  final VoidCallback onDone;

  Future<void> _run(BuildContext context, AdminApi api, String action, String title, String message, {int? defaultDays, int minDays = 0}) async {
    int? days;
    if (defaultDays != null) {
      final v = await promptText(context, title: title, label: 'Delete rows older than (days, at least $minDays)', initial: '$defaultDays', confirm: 'Next');
      if (v == null) return;
      days = int.tryParse(v);
      if (days == null || days < minDays) {
        showErr('Enter a number of days ≥ $minDays.');
        return;
      }
    }
    if (!context.mounted) return;
    if (!await confirmAction(context, title: title, message: days == null ? message : '$message\nOlder than $days days.', confirm: 'Run', danger: action != 'analyze')) return;
    try {
      final r = (await api.post('/db/maintenance', {'action': action, 'days': ?days}) as Map).cast<String, dynamic>();
      showOk('${r['message'] ?? 'Done'}${r['affected'] != null ? ' (${fmtInt(asInt(r['affected']))} rows)' : ''}');
      onDone();
    } catch (e) {
      if (!(e is ApiError && e.elevationRequired)) showErr(e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(apiProvider);
    Widget tile(IconData icon, String title, String sub, VoidCallback onTap, {bool danger = false}) => GlassCard(
          onTap: onTap,
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Icon(icon, color: danger ? Brand.red : Brand.indigo),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(sub, style: TextStyle(color: context.ac.faint, fontSize: 12)),
              ]),
            ),
            const Icon(Icons.play_arrow_rounded),
          ]),
        );
    return SectionCard(
      title: 'Maintenance',
      icon: Icons.build_circle_outlined,
      trailing: const StatusChip('needs authenticator', icon: Icons.verified_user_outlined),
      child: CardGrid(minWidth: 300, children: [
        tile(Icons.analytics_outlined, 'Analyze', 'Refresh planner statistics', () => _run(context, api, 'analyze', 'Run ANALYZE?', 'Updates query planner statistics. Safe to run any time.')),
        tile(Icons.timer_off_outlined, 'Purge expired sessions', 'Remove app sessions past expiry', () => _run(context, api, 'purge_expired_sessions', 'Purge expired sessions?', 'Deletes app sessions that have already expired.'), danger: true),
        tile(Icons.mark_email_unread_outlined, 'Purge expired verifications', 'Old reset / verification tokens', () => _run(context, api, 'purge_expired_verifications', 'Purge expired verifications?', 'Deletes expired password-reset and verification tokens.'), danger: true),
        tile(Icons.query_stats_rounded, 'Purge usage logs', 'Older than N days (≥ 7)', () => _run(context, api, 'purge_usage_logs', 'Purge usage logs?', 'Deletes request logs. Charts lose this history.', defaultDays: 90, minDays: 7), danger: true),
        tile(Icons.bolt_outlined, 'Purge free-tier counters', 'Older than N days (≥ 2)', () => _run(context, api, 'purge_free_usage', 'Purge free-tier counters?', 'Deletes old daily free-message counters.', defaultDays: 30, minDays: 2), danger: true),
      ]),
    );
  }
}

/// Paginated read-only view of one table.
class TableBrowserScreen extends ConsumerStatefulWidget {
  const TableBrowserScreen({super.key, required this.table});
  final String table;
  @override
  ConsumerState<TableBrowserScreen> createState() => _TableBrowserScreenState();
}

class _TableBrowserScreenState extends ConsumerState<TableBrowserScreen> {
  int _page = 1;
  static const _size = 50;

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    return PageScroll(maxWidth: 1600, children: [
      Reveal(
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => context.go('/database'), icon: const Icon(Icons.arrow_back_rounded), label: const Text('Database')),
        ),
      ),
      PageHeader(widget.table, subtitle: 'Read-only browser. Long text is shortened and vectors are hidden.'),
      AsyncView<Map<String, dynamic>>(
        deps: _page,
        load: () async => (await api.get('/db/tables/${Uri.encodeComponent(widget.table)}', query: {'page': _page, 'pageSize': _size}) as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final cols = asList(d['columns']);
          final rows = asList(d['rows']);
          final redacted = ((d['redacted'] as List?) ?? const []).map((e) => '$e').toSet();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Reveal(
              index: 1,
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final c in cols)
                  Tooltip(
                    message: '${c['type']}${c['nullable'] == true ? ' · nullable' : ''}',
                    child: StatusChip('${c['name']}', color: redacted.contains('${c['name']}') ? Brand.red : Brand.indigo, icon: redacted.contains('${c['name']}') ? Icons.visibility_off_rounded : null),
                  ),
              ]),
            ),
            const SizedBox(height: 12),
            if (rows.isEmpty)
              const EmptyView('This table is empty.', icon: Icons.table_chart_outlined)
            else
              Reveal(
                index: 2,
                child: GridTable(
                  columns: [for (final c in cols) '${c['name']}'],
                  rows: [
                    for (final r in rows)
                      DataRow(cells: [
                        for (final c in cols) DataCell(_Cell(value: r['${c['name']}'], redacted: redacted.contains('${c['name']}'))),
                      ]),
                  ],
                ),
              ),
            Pager(page: _page, pageSize: asInt(d['pageSize']) == 0 ? _size : asInt(d['pageSize']), total: asInt(d['total']), onPage: (p) => setState(() => _page = p)),
          ]);
        },
      ),
    ]);
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.value, this.redacted = false});
  final Object? value;
  final bool redacted;
  @override
  Widget build(BuildContext context) {
    if (redacted) return const StatusChip('redacted', color: Brand.red, icon: Icons.lock_rounded);
    if (value == null) return Text('null', style: mono(context, size: 12, color: context.ac.faint));
    final v = value;
    final text = v is Map || v is List ? jsonEncode(v) : '$v';
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Tooltip(
        message: text.length > 60 ? text : '',
        waitDuration: const Duration(milliseconds: 500),
        child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: mono(context, size: 12, color: v is bool ? (v ? Brand.emerald : Brand.red) : null)),
      ),
    );
  }
}

/// Owner-only, read-only SQL console.
class SqlConsoleScreen extends ConsumerStatefulWidget {
  const SqlConsoleScreen({super.key});
  @override
  ConsumerState<SqlConsoleScreen> createState() => _SqlConsoleScreenState();
}

class _SqlConsoleScreenState extends ConsumerState<SqlConsoleScreen> {
  final _sql = TextEditingController(text: 'select id, name, email, created_at\nfrom "user"\norder by created_at desc\nlimit 20');
  bool _busy = false;
  Map<String, dynamic>? _result;
  String? _error;
  final List<String> _history = [];

  @override
  void dispose() {
    _sql.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _sql.text.trim();
    if (q.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = (await ref.read(apiProvider).post('/db/query', {'sql': q}) as Map).cast<String, dynamic>();
      setState(() {
        _result = r;
        _history.remove(q);
        _history.insert(0, q);
        if (_history.length > 10) _history.removeLast();
      });
    } on ApiError catch (e) {
      setState(() => _error = e.friendly);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(sessionProvider).admin?.isOwner ?? false;
    if (!owner) {
      return const PageScroll(children: [PageHeader('SQL console'), EmptyView('Only the owner can use the SQL console.', icon: Icons.lock_rounded)]);
    }
    final r = _result;
    final cols = ((r?['columns'] as List?) ?? const []).map((e) => '$e').toList();
    final rows = ((r?['rows'] as List?) ?? const []).map((e) => e as List).toList();
    return PageScroll(maxWidth: 1600, children: [
      Reveal(
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => context.go('/database'), icon: const Icon(Icons.arrow_back_rounded), label: const Text('Database')),
        ),
      ),
      const PageHeader('SQL console', subtitle: 'One SELECT / WITH / EXPLAIN / SHOW statement · read-only transaction · 5 s timeout · max 500 rows · secrets redacted.'),
      Reveal(
        index: 1,
        child: GlassCard(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter, control: true): _run,
                const SingleActivator(LogicalKeyboardKey.enter, meta: true): _run,
              },
              child: TextField(
                controller: _sql,
                minLines: 6,
                maxLines: 14,
                style: mono(context, size: 14),
                decoration: InputDecoration(filled: true, fillColor: context.ac.raised, hintText: 'select …'),
              ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  const StatusChip('READ ONLY', color: Brand.emerald, icon: Icons.shield_rounded),
                  Text('Ctrl+Enter to run', style: TextStyle(color: context.ac.faint, fontSize: 12)),
                ]),
              ),
              if (_history.isNotEmpty)
                PopupMenuButton<String>(
                  tooltip: 'History',
                  icon: const Icon(Icons.history_rounded),
                  onSelected: (q) => setState(() => _sql.text = q),
                  itemBuilder: (_) => [for (final h in _history) PopupMenuItem(value: h, child: Text(h.replaceAll('\n', ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: 12)))],
                ),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: _busy ? null : _run,
                icon: _busy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.play_arrow_rounded),
                label: const Text('Run'),
              ),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: _error != null
            ? GlassCard(
                key: ValueKey(_error),
                child: Row(children: [
                  const Icon(Icons.error_outline_rounded, color: Brand.red),
                  const SizedBox(width: 10),
                  Expanded(child: SelectableText(_error!, style: mono(context, color: Brand.red))),
                ]),
              )
            : r == null
                ? const EmptyView('Run a query to see results.', icon: Icons.terminal_rounded)
                : Column(key: ValueKey(r.hashCode), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      StatusChip('${fmtInt(asInt(r['rowCount']))} rows', color: Brand.indigo),
                      StatusChip('${asInt(r['durationMs'])} ms', color: Brand.teal, icon: Icons.timer_outlined),
                      if (r['truncated'] == true) const StatusChip('truncated to 500 rows', color: Brand.amber, icon: Icons.content_cut_rounded),
                      TextButton.icon(
                        onPressed: () async {
                          await copyText(const JsonEncoder.withIndent('  ').convert([for (final row in rows) {for (var i = 0; i < cols.length && i < row.length; i++) cols[i]: row[i]}]));
                          showOk('Results copied as JSON');
                        },
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copy JSON'),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    if (rows.isEmpty)
                      const EmptyView('No rows returned.')
                    else
                      GridTable(
                        columns: cols,
                        rows: [for (final row in rows) DataRow(cells: [for (var i = 0; i < cols.length; i++) DataCell(_Cell(value: i < row.length ? row[i] : null, redacted: i < row.length && row[i] == '••• redacted'))])],
                      ),
                  ]),
      ),
    ]);
  }
}
