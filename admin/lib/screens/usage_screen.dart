import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/charts.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

class UsageScreen extends ConsumerStatefulWidget {
  const UsageScreen({super.key});
  @override
  ConsumerState<UsageScreen> createState() => _UsageScreenState();
}

class _UsageScreenState extends ConsumerState<UsageScreen> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    return PageScroll(children: [
      PageHeader('Usage', subtitle: 'Model requests across chat, agents and the public API.', actions: [
        SegmentedButton<int>(
          segments: const [ButtonSegment(value: 7, label: Text('7 days')), ButtonSegment(value: 30, label: Text('30 days')), ButtonSegment(value: 90, label: Text('90 days'))],
          selected: {_days},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _days = s.first),
        ),
      ]),
      AsyncView<Map<String, dynamic>>(
        deps: _days,
        load: () async => (await api.get('/usage', query: {'days': _days}) as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final total = asInt(d['total']);
          final errors = asInt(d['errors']);
          final byDay = asList(d['byDay']);
          final byProvider = asList(d['byProvider']);
          final byModel = asList(d['byModel']);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CardGrid(children: [
              Reveal(index: 0, child: StatCard(label: 'Requests', value: total, icon: Icons.bolt_rounded)),
              Reveal(index: 1, child: StatCard(label: 'Errors', value: errors, icon: Icons.error_outline_rounded, color: Brand.red, sub: total == 0 ? null : '${(errors / total * 100).toStringAsFixed(1)}% error rate')),
              Reveal(index: 2, child: StatCard(label: 'Avg latency (ms)', value: asInt(d['avgMs']), icon: Icons.speed_rounded, color: Brand.teal)),
            ]),
            const SizedBox(height: 14),
            Reveal(
              index: 3,
              child: SectionCard(
                title: 'Requests per day',
                icon: Icons.bar_chart_rounded,
                trailing: const Row(mainAxisSize: MainAxisSize.min, children: [StatusChip('requests', color: Brand.indigo), SizedBox(width: 6), StatusChip('errors', color: Brand.red)]),
                child: BarChart(
                  height: 220,
                  points: [for (final p in byDay) ('${p['day']}', asInt(p['count']))],
                  secondary: [for (final p in byDay) asInt(p['errors'])],
                ),
              ),
            ),
            const SizedBox(height: 14),
            CardGrid(minWidth: 380, children: [
              Reveal(
                index: 4,
                child: SectionCard(
                  title: 'By provider',
                  icon: Icons.hub_rounded,
                  child: BreakdownList(
                    items: [for (final p in byProvider) ('${p['provider']}', asInt(p['count']))],
                    trailing: (i) => '${asInt(byProvider[i]['errors'])} err · ${asInt(byProvider[i]['avgMs'])} ms',
                  ),
                ),
              ),
              Reveal(
                index: 5,
                child: SectionCard(
                  title: 'By source',
                  icon: Icons.call_split_rounded,
                  child: BreakdownList(items: [for (final p in asList(d['bySource'])) ('${p['source']}', asInt(p['count']))]),
                ),
              ),
            ]),
            const SizedBox(height: 14),
            Reveal(
              index: 6,
              child: SectionCard(
                title: 'Top models',
                icon: Icons.model_training_rounded,
                child: byModel.isEmpty
                    ? const EmptyView('No requests in this period')
                    : Column(children: [
                        for (final (i, m) in byModel.indexed)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: Text('${i + 1}'.padLeft(2, '0'), style: mono(context, color: context.ac.faint)),
                            title: Text('${m['model']}', style: mono(context)),
                            subtitle: Text('${m['provider']}'),
                            trailing: Text(fmtInt(asInt(m['count'])), style: const TextStyle(fontWeight: FontWeight.w800)),
                          ),
                      ]),
              ),
            ),
          ]);
        },
      ),
    ]);
  }
}
