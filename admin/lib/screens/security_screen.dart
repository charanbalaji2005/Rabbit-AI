import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/security_dialogs.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

class SecurityScreen extends ConsumerStatefulWidget {
  const SecurityScreen({super.key});
  @override
  ConsumerState<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends ConsumerState<SecurityScreen> {
  int _rev = 0;

  @override
  void initState() {
    super.initState();
    ref.read(sessionProvider).refreshMe().catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final api = session.api;
    return PageScroll(maxWidth: 1000, children: [
      const PageHeader('Security', subtitle: 'Your admin sessions and step-up status.'),
      Reveal(
        index: 1,
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) => StreamBuilder<int>(
            stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
            builder: (context, _) {
              final elevated = session.elevated;
              final left = elevated ? session.elevatedUntil!.difference(DateTime.now()) : Duration.zero;
              final expires = session.expiresAt;
              return GlassCard(
                padding: const EdgeInsets.all(22),
                child: Row(children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 400),
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: elevated ? const LinearGradient(colors: [Brand.emerald, Brand.teal]) : null,
                      color: elevated ? null : context.ac.raised,
                      boxShadow: elevated ? [BoxShadow(color: Brand.emerald.withValues(alpha: 0.4), blurRadius: 20)] : const [],
                    ),
                    child: Icon(elevated ? Icons.lock_open_rounded : Icons.lock_outline_rounded, color: elevated ? Colors.white : context.ac.muted, size: 30),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(elevated ? 'Elevated for ${fmtDuration(left)}' : 'Standard access', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(
                        elevated ? 'Sensitive actions won’t ask for a code until this runs out.' : 'Sensitive actions (deletes, roles, settings, SQL) ask for an authenticator code.',
                        style: TextStyle(color: context.ac.muted),
                      ),
                      if (expires != null) ...[
                        const SizedBox(height: 6),
                        Text('Session ends by ${fmtDate(expires.toIso8601String())} · IP ${session.ip ?? '—'}', style: TextStyle(color: context.ac.faint, fontSize: 12)),
                      ],
                    ]),
                  ),
                  const SizedBox(width: 12),
                  if (!elevated)
                    FilledButton.icon(onPressed: () => promptElevation(session), icon: const Icon(Icons.verified_user_rounded), label: const Text('Elevate')),
                ]),
              );
            },
          ),
        ),
      ),
      const SizedBox(height: 16),
      AsyncView<Map<String, dynamic>>(
        deps: _rev,
        load: () async => (await api.get('/auth/sessions') as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final sessions = asList(d['sessions']);
          return SectionCard(
            title: 'Admin sessions',
            icon: Icons.devices_rounded,
            trailing: IconButton(tooltip: 'Refresh', onPressed: () => setState(() => _rev++), icon: const Icon(Icons.refresh_rounded)),
            child: sessions.isEmpty
                ? const EmptyView('No active sessions')
                : Column(children: [
                    for (final (i, s) in sessions.indexed)
                      Reveal(
                        index: i,
                        offset: 8,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            backgroundColor: (s['current'] == true ? Brand.emerald : Brand.indigo).withValues(alpha: 0.14),
                            child: Icon(Icons.computer_rounded, color: s['current'] == true ? Brand.emerald : Brand.indigo),
                          ),
                          title: Row(children: [
                            Text('${s['ip'] ?? 'unknown IP'}', style: mono(context).copyWith(fontWeight: FontWeight.w700)),
                            if (s['current'] == true) ...[const SizedBox(width: 8), const StatusChip('this device', color: Brand.emerald)],
                          ]),
                          subtitle: Text('${s['userAgent'] ?? ''}\nsigned in ${fmtAgo(s['createdAt'])} · active ${fmtAgo(s['lastSeenAt'])} · ends ${fmtDate(s['expiresAt'])}',
                              maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.ac.faint, fontSize: 12)),
                          isThreeLine: true,
                          trailing: s['current'] == true
                              ? null
                              : IconButton(
                                  tooltip: 'Sign out this session',
                                  onPressed: () async {
                                    if (await confirmAction(context, title: 'End this admin session?', message: 'That device is signed out of the admin panel immediately.', confirm: 'End session', danger: true)) {
                                      if (await runAction(() => api.delete('/auth/sessions/${s['id']}'), 'Session ended')) setState(() => _rev++);
                                    }
                                  },
                                  icon: const Icon(Icons.logout_rounded, color: Brand.red),
                                ),
                        ),
                      ),
                  ]),
          );
        },
      ),
      const SizedBox(height: 16),
      Reveal(
        index: 3,
        child: SectionCard(
          title: 'How this panel protects you',
          icon: Icons.shield_rounded,
          child: Column(children: const [
            _Fact(Icons.memory_rounded, 'Session token is kept in memory only. Reloading or closing the app signs you out.'),
            _Fact(Icons.timer_outlined, 'Automatic sign-out after 15 minutes without input, on this device and on the server (30 minutes).'),
            _Fact(Icons.password_rounded, 'Separate admin password plus authenticator code on every sign-in.'),
            _Fact(Icons.verified_user_outlined, 'Step-up code required again for destructive actions, roles, settings and SQL.'),
            _Fact(Icons.receipt_long_rounded, 'Every sign-in, failure and action is written to the append-only audit log.'),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: Brand.red),
          onPressed: () async {
            if (await confirmAction(context, title: 'Sign out?', message: 'Your admin session ends on the server.', confirm: 'Sign out')) {
              await session.signOut(reason: 'You signed out.');
            }
          },
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Sign out'),
        ),
      ),
    ]);
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: Brand.emerald),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}
