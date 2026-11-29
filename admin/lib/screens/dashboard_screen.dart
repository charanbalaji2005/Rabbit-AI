import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/charts.dart';
import '../widgets/ui.dart';

/// Scrollable page body with consistent padding and a max width.
class PageScroll extends StatelessWidget {
  const PageScroll({super.key, required this.children, this.maxWidth = 1280});
  final List<Widget> children;
  final double maxWidth;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < 600 ? 14 : 28, vertical: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      );
}

/// Responsive grid of equal cards.
class CardGrid extends StatelessWidget {
  const CardGrid({super.key, required this.children, this.minWidth = 230});
  final List<Widget> children;
  final double minWidth;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / minWidth).floor().clamp(1, 6);
        final w = (c.maxWidth - (cols - 1) * 14) / cols;
        return Wrap(spacing: 14, runSpacing: 14, children: [for (final ch in children) SizedBox(width: w, child: ch)]);
      });
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, required this.child, this.icon, this.trailing});
  final String title;
  final Widget child;
  final IconData? icon;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => GlassCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (icon != null) ...[Icon(icon, size: 18, color: context.ac.ink), const SizedBox(width: 8)],
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
            ?trailing,
          ]),
          const SizedBox(height: 14),
          child,
        ]),
      );
}

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(apiProvider);
    final admin = ref.watch(sessionProvider).admin;
    return AsyncView<Map<String, dynamic>>(
      load: () async => (await api.get('/stats') as Map).cast<String, dynamic>(),
      builder: (context, d, reload) {
        final t = (d['totals'] as Map? ?? const {}).cast<String, dynamic>();
        final free = (d['freeTier'] as Map? ?? const {}).cast<String, dynamic>();
        final usage = (d['usage'] as Map? ?? const {}).cast<String, dynamic>();
        List<ChartPoint> series(String k) => [for (final p in asList(d[k])) ('${p['day']}', asInt(p['count']))];
        final stats = <Widget>[
          StatCard(label: 'Users', value: asInt(t['users']), icon: Icons.people_alt_rounded, sub: '+${asInt(t['users7d'])} this week · +${asInt(t['users30d'])} in 30d'),
          StatCard(label: 'Messages', value: asInt(t['messages']), icon: Icons.chat_bubble_rounded, color: Brand.purple, sub: '${fmtInt(asInt(t['messages24h']))} in the last 24h'),
          StatCard(label: 'Conversations', value: asInt(t['conversations']), icon: Icons.forum_rounded, color: Brand.teal),
          StatCard(label: 'Agents', value: asInt(t['agents']), icon: Icons.smart_toy_rounded, color: Brand.indigo, sub: '${fmtInt(asInt(t['knowledgeSources']))} knowledge sources'),
          StatCard(label: 'Memories', value: asInt(t['memories']), icon: Icons.psychology_rounded, color: Brand.purple),
          StatCard(label: 'Active API keys', value: asInt(t['apiKeysActive']), icon: Icons.vpn_key_rounded, color: Brand.amber),
          StatCard(label: 'Fine-tune jobs', value: asInt(t['finetuneJobs']), icon: Icons.model_training_rounded, color: Brand.teal),
          StatCard(label: 'Resume grades', value: asInt(t['resumeGrades']), icon: Icons.description_rounded, color: Brand.indigo),
          StatCard(label: 'Attachments', value: asInt(t['attachments']), icon: Icons.attach_file_rounded, color: Brand.purple),
          StatCard(label: 'Admins', value: asInt(t['admins']), icon: Icons.admin_panel_settings_rounded, color: Brand.emerald),
          StatCard(label: 'Banned users', value: asInt(t['bannedUsers']), icon: Icons.block_rounded, color: Brand.red),
        ];
        final byProvider = asList(usage['byProvider']);
        final top = asList(d['topUsers']);
        final signIn = asList(d['signInMethods']);
        final limit = asInt(free['dailyLimit']);
        return PageScroll(children: [
          PageHeader('Welcome back${admin == null ? '' : ', ${admin.name.split(' ').first}'}',
              subtitle: 'Everything happening across Rabbit AI.',
              actions: [OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh_rounded), label: const Text('Refresh'))]),
          CardGrid(children: [for (final (i, s) in stats.indexed) Reveal(index: i, child: s)]),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (context, c) {
            final charts = [
              Reveal(index: 6, child: SectionCard(title: 'Signups · 30 days', icon: Icons.person_add_alt_rounded, child: BarChart(points: series('signups')))),
              Reveal(index: 7, child: SectionCard(title: 'Messages · 30 days', icon: Icons.show_chart_rounded, child: LineChart(points: series('messages')))),
            ];
            return c.maxWidth > 900
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: charts[0]), const SizedBox(width: 14), Expanded(child: charts[1])])
                : Column(children: [charts[0], const SizedBox(height: 14), charts[1]]);
          }),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (context, c) {
            final cards = [
              Reveal(
                index: 8,
                child: SectionCard(
                  title: 'Usage by provider · 30 days',
                  icon: Icons.hub_rounded,
                  child: BreakdownList(
                    items: [for (final p in byProvider) ('${p['provider']}', asInt(p['count']))],
                    trailing: (i) => '${asInt(byProvider[i]['errors'])} err · ${asInt(byProvider[i]['avgMs'])} ms',
                  ),
                ),
              ),
              Reveal(
                index: 9,
                child: SectionCard(
                  title: 'Free tier today',
                  icon: Icons.bolt_rounded,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: _Mini(label: 'Messages', value: asInt(free['todayMessages']))),
                      Expanded(child: _Mini(label: 'Users', value: asInt(free['todayUsers']))),
                      Expanded(child: _Mini(label: 'Limit / user', value: limit)),
                    ]),
                    const SizedBox(height: 14),
                    ...asList(usage['byStatus']).map((s) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(children: [
                            StatusChip('${s['status']}', color: '${s['status']}' == 'ok' || '${s['status']}' == 'complete' ? Brand.emerald : Brand.amber),
                            const Spacer(),
                            Text(fmtInt(asInt(s['count'])), style: const TextStyle(fontWeight: FontWeight.w700)),
                          ]),
                        )),
                  ]),
                ),
              ),
              Reveal(
                index: 10,
                child: SectionCard(
                  title: 'Sign-in methods',
                  icon: Icons.login_rounded,
                  child: signIn.isEmpty
                      ? const EmptyView('No accounts yet')
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          BreakdownList(items: [for (final m in signIn) (signInMethod('${m['provider']}').$1, asInt(m['users']))]),
                          const SizedBox(height: 8),
                          Text('Users per method. One user can have several.', style: TextStyle(color: context.ac.faint, fontSize: 12)),
                        ]),
                ),
              ),
              Reveal(
                index: 11,
                child: SectionCard(
                  title: 'Most active users',
                  icon: Icons.emoji_events_rounded,
                  child: top.isEmpty
                      ? const EmptyView('No activity yet')
                      : Column(children: [
                          for (final (i, u) in top.indexed)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              leading: CircleAvatar(
                                radius: 15,
                                backgroundColor: i == 0 ? Brand.amber : context.ac.raised,
                                child: Text('${i + 1}', style: TextStyle(fontWeight: FontWeight.w800, color: i == 0 ? Colors.white : context.ac.muted, fontSize: 12)),
                              ),
                              title: Text('${u['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${u['email']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: Text(fmtInt(asInt(u['messages'])), style: const TextStyle(fontWeight: FontWeight.w800)),
                              onTap: () => context.go('/users/${u['id']}'),
                            ),
                        ]),
                ),
              ),
            ];
            Widget row(List<Widget> ws) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final (i, w) in ws.indexed) ...[if (i > 0) const SizedBox(width: 14), Expanded(child: w)],
                ]);
            if (c.maxWidth > 1400) return row(cards);
            if (c.maxWidth > 900) return Column(children: [row(cards.sublist(0, 2)), const SizedBox(height: 14), row(cards.sublist(2))]);
            return Column(children: [for (final (i, w) in cards.indexed) ...[if (i > 0) const SizedBox(height: 14), w]]);
          }),
        ]);
      },
    );
  }
}

class _Mini extends StatelessWidget {
  const _Mini({required this.label, required this.value});
  final String label;
  final int value;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(color: context.ac.muted, fontSize: 12.5)),
        AnimatedCount(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      ]);
}
