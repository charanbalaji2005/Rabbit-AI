import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/charts.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

/// Debounced search box.
class SearchBox extends StatefulWidget {
  const SearchBox({super.key, required this.hint, required this.onChanged, this.width = 320});
  final String hint;
  final ValueChanged<String> onChanged;
  final double width;
  @override
  State<SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<SearchBox> {
  Timer? _t;
  final _c = TextEditingController();
  @override
  void dispose() {
    _t?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: widget.width,
        child: TextField(
          controller: _c,
          decoration: InputDecoration(
            hintText: widget.hint,
            prefixIcon: const Icon(Icons.search_rounded),
            isDense: true,
            suffixIcon: _c.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    onPressed: () {
                      _c.clear();
                      setState(() {});
                      widget.onChanged('');
                    },
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
          ),
          onChanged: (v) {
            setState(() {});
            _t?.cancel();
            _t = Timer(const Duration(milliseconds: 350), () => widget.onChanged(v.trim()));
          },
        ),
      );
}

class UsersScreen extends ConsumerStatefulWidget {
  const UsersScreen({super.key});
  @override
  ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  String _q = '';
  String _filter = 'all';
  int _page = 1;
  static const _size = 25;

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    return PageScroll(children: [
      PageHeader('Users', subtitle: 'Search, inspect and moderate accounts.', actions: [
        SearchBox(hint: 'Search name or email', onChanged: (v) => setState(() {
              _q = v;
              _page = 1;
            })),
      ]),
      Reveal(
        index: 1,
        child: Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'all', label: Text('All'), icon: Icon(Icons.people_outline_rounded)),
              ButtonSegment(value: 'banned', label: Text('Banned'), icon: Icon(Icons.block_rounded)),
              ButtonSegment(value: 'admins', label: Text('Admins'), icon: Icon(Icons.admin_panel_settings_outlined)),
              ButtonSegment(value: 'unverified', label: Text('Unverified'), icon: Icon(Icons.mark_email_unread_outlined)),
            ],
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
      AsyncView<Map<String, dynamic>>(
        deps: '$_q|$_filter|$_page',
        load: () async => (await api.get('/users', query: {'q': _q, 'page': _page, 'pageSize': _size, 'filter': _filter}) as Map).cast<String, dynamic>(),
        builder: (context, d, reload) {
          final users = asList(d['users']);
          if (users.isEmpty) return const EmptyView('No users match.', icon: Icons.person_search_rounded);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Reveal(
              index: 2,
              child: GridTable(
                columns: const ['User', 'Role', 'Status', 'Agents', 'Chats', 'Messages', 'Joined', 'Last active'],
                rows: [
                  for (final u in users)
                    DataRow(
                      onSelectChanged: (_) => context.go('/users/${u['id']}'),
                      cells: [
                        DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                          CircleAvatar(radius: 15, backgroundColor: roleColor('${u['role']}').withValues(alpha: 0.15), child: Text('${u['name']}'.isEmpty ? '?' : '${u['name']}'[0].toUpperCase(), style: TextStyle(color: roleColor('${u['role']}'), fontWeight: FontWeight.w800, fontSize: 12))),
                          const SizedBox(width: 10),
                          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${u['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            Text('${u['email']}', style: TextStyle(color: context.ac.faint, fontSize: 12)),
                          ]),
                        ])),
                        DataCell(StatusChip('${u['role']}', color: roleColor('${u['role']}'))),
                        DataCell(Wrap(spacing: 4, children: [
                          if (u['banned'] == true) const StatusChip('banned', color: Brand.red, icon: Icons.block_rounded),
                          if (u['emailVerified'] == true) const StatusChip('verified', color: Brand.emerald) else const StatusChip('unverified', color: Brand.amber),
                        ])),
                        DataCell(Text(fmtInt(asInt(u['agents'])))),
                        DataCell(Text(fmtInt(asInt(u['conversations'])))),
                        DataCell(Text(fmtInt(asInt(u['messages'])))),
                        DataCell(Text(fmtDate(u['createdAt']))),
                        DataCell(Text(fmtAgo(u['lastActiveAt']))),
                      ],
                    ),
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

class UserDetailScreen extends ConsumerStatefulWidget {
  const UserDetailScreen({super.key, required this.userId});
  final String userId;
  @override
  ConsumerState<UserDetailScreen> createState() => _UserDetailScreenState();
}

class _UserDetailScreenState extends ConsumerState<UserDetailScreen> {
  int _rev = 0;
  void _refresh() => setState(() => _rev++);

  String get _base => '/users/${widget.userId}';

  Future<void> _act(Future<void> Function() f, String ok) async {
    if (await runAction(f, ok)) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    final me = ref.watch(sessionProvider).admin;
    return AsyncView<Map<String, dynamic>>(
      deps: _rev,
      load: () async => (await api.get(_base) as Map).cast<String, dynamic>(),
      builder: (context, d, _) {
        final u = (d['user'] as Map).cast<String, dynamic>();
        final profile = (d['profile'] as Map?)?.cast<String, dynamic>();
        final usage = (d['usage'] as Map? ?? const {}).cast<String, dynamic>();
        final role = '${u['role']}';
        final banned = u['banned'] == true;
        final isSelf = me?.id == u['id'];
        final email = '${u['email']}';

        final actions = <Widget>[
          if (!banned)
            OutlinedButton.icon(
              onPressed: isSelf
                  ? null
                  : () async {
                      final reason = await promptText(context, title: 'Ban $email?', label: 'Reason (shown in the audit log)', confirm: 'Ban user', danger: true);
                      if (reason != null) await _act(() => api.post('$_base/ban', {'reason': reason}), 'User banned and signed out');
                    },
              icon: const Icon(Icons.block_rounded, color: Brand.red),
              label: const Text('Ban'),
            )
          else
            OutlinedButton.icon(
              onPressed: () async {
                if (await confirmAction(context, title: 'Unban $email?', message: 'They will be able to sign in again.')) {
                  await _act(() => api.post('$_base/unban'), 'User unbanned');
                }
              },
              icon: const Icon(Icons.lock_open_rounded, color: Brand.emerald),
              label: const Text('Unban'),
            ),
          OutlinedButton.icon(
            onPressed: () async {
              if (await confirmAction(context, title: 'Sign out everywhere?', message: 'All of $email’s sessions (app, CLI and browser) will end.')) {
                await _act(() => api.post('$_base/revoke-sessions'), 'Sessions revoked');
              }
            },
            icon: const Icon(Icons.devices_other_rounded),
            label: const Text('Revoke sessions'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              if (await confirmAction(context, title: 'Reset today’s free usage?', message: 'Their free-tier counter for today goes back to zero.')) {
                await _act(() => api.post('$_base/reset-free-usage'), 'Free usage reset');
              }
            },
            icon: const Icon(Icons.restart_alt_rounded),
            label: const Text('Reset free usage'),
          ),
          if (u['emailVerified'] != true)
            OutlinedButton.icon(
              onPressed: () async {
                if (await confirmAction(context, title: 'Mark email verified?', message: 'Only do this if you have confirmed they own $email.')) {
                  await _act(() => api.post('$_base/verify-email'), 'Email marked verified');
                }
              },
              icon: const Icon(Icons.mark_email_read_rounded),
              label: const Text('Verify email'),
            ),
          if (me?.isOwner ?? false)
            PopupMenuButton<String>(
              tooltip: 'Change role',
              enabled: !isSelf,
              onSelected: (r) async {
                if (await confirmAction(context, title: 'Make $email ${r == 'user' ? 'a regular user' : 'an $r'}?', message: r == 'user' ? 'They lose admin panel access.' : 'They gain access to the admin panel once they set it up.', danger: r == 'owner')) {
                  await _act(() => api.patch('$_base/role', {'role': r}), 'Role changed to $r');
                }
              },
              itemBuilder: (_) => [
                for (final r in ['user', 'admin', 'owner']) PopupMenuItem(value: r, enabled: r != role, child: Text(r)),
              ],
              child: IgnorePointer(child: OutlinedButton.icon(onPressed: isSelf ? null : () {}, icon: const Icon(Icons.workspace_premium_rounded), label: const Text('Change role'))),
            ),
          if ((me?.isOwner ?? false) && (role == 'admin' || role == 'owner'))
            OutlinedButton.icon(
              onPressed: () => _issueSetupCode(context, api, email),
              icon: const Icon(Icons.qr_code_2_rounded),
              label: const Text('Issue admin setup code'),
            ),
          FilledButton.icon(
            style: dangerButtonStyle(),
            onPressed: isSelf
                ? null
                : () async {
                    if (await typeToConfirm(context, title: 'Delete this account?', message: 'This permanently deletes $email and all their agents, chats, knowledge, keys and memories.', expected: email)) {
                      final ok = await runAction(() => api.post('$_base/delete', {'confirmEmail': email}), 'Account deleted');
                      if (ok && context.mounted) context.go('/users');
                    }
                  },
            icon: const Icon(Icons.delete_forever_rounded),
            label: const Text('Delete'),
          ),
        ];

        final keys = asList(d['providerKeys']);
        final sessions = asList(d['sessions']);
        final accounts = asList(d['accounts']);
        return PageScroll(children: [
          Reveal(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: () => context.go('/users'), icon: const Icon(Icons.arrow_back_rounded), label: const Text('All users')),
            ),
          ),
          const SizedBox(height: 8),
          Reveal(
            index: 1,
            child: GlassCard(
              padding: const EdgeInsets.all(22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 56,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: context.ac.ink),
                    child: Text('${u['name']}'.isEmpty ? '?' : '${u['name']}'[0].toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${u['name']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      SelectableText(email, style: TextStyle(color: context.ac.muted)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        StatusChip(role, color: roleColor(role), icon: Icons.workspace_premium_rounded),
                        if (banned) StatusChip('banned${u['banReason'] != null ? ': ${u['banReason']}' : ''}', color: Brand.red, icon: Icons.block_rounded),
                        StatusChip(u['emailVerified'] == true ? 'email verified' : 'email unverified', color: u['emailVerified'] == true ? Brand.emerald : Brand.amber),
                        if (isSelf) const StatusChip('you', color: Brand.teal),
                      ]),
                    ]),
                  ),
                ]),
                const SizedBox(height: 18),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          CardGrid(minWidth: 180, children: [
            Reveal(index: 2, child: StatCard(label: 'Agents', value: asInt(u['agents']), icon: Icons.smart_toy_rounded)),
            Reveal(index: 3, child: StatCard(label: 'Chats', value: asInt(u['conversations']), icon: Icons.forum_rounded, color: Brand.teal)),
            Reveal(index: 4, child: StatCard(label: 'Messages', value: asInt(u['messages']), icon: Icons.chat_rounded, color: Brand.purple)),
            Reveal(index: 5, child: StatCard(label: 'Requests · 30d', value: asInt(usage['last30d']), icon: Icons.insights_rounded, color: Brand.amber)),
            Reveal(index: 6, child: StatCard(label: 'Free today', value: asInt(d['freeToday']), icon: Icons.bolt_rounded, color: Brand.emerald)),
          ]),
          const SizedBox(height: 14),
          CardGrid(minWidth: 420, children: [
            Reveal(
              index: 7,
              child: SectionCard(
                title: 'Profile',
                icon: Icons.badge_outlined,
                child: Column(children: [
                  _kv(context, 'User ID', '${u['id']}', mono: true),
                  _kv(context, 'Joined', fmtDate(u['createdAt'])),
                  _kv(context, 'Last active', fmtAgo(u['lastActiveAt'])),
                  _kv(context, 'Country', '${profile?['country'] ?? '—'}'),
                  _kv(context, 'Website', '${profile?['website'] ?? '—'}'),
                  _kv(context, 'LinkedIn', '${profile?['linkedin'] ?? '—'}'),
                  _kv(context, 'Languages', ((profile?['languages'] as List?) ?? const []).join(', ').ifEmpty('—')),
                  _kv(context, 'Personal memory', profile?['memoryEnabled'] == false ? 'off' : 'on'),
                  _kv(context, 'Chat lock', profile?['chatLockEnabled'] == true ? 'enabled' : 'off'),
                ]),
              ),
            ),
            Reveal(
              index: 8,
              child: SectionCard(
                title: 'Provider keys',
                icon: Icons.key_rounded,
                child: keys.isEmpty
                    ? const EmptyView('No provider keys', icon: Icons.key_off_rounded)
                    : Column(children: [
                        for (final k in keys)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: k['enabled'] == true,
                            title: Text('${k['provider']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('•••• ${k['keyHint']} · added ${fmtDate(k['createdAt'])}', style: mono(context, size: 12, color: context.ac.faint)),
                            onChanged: (v) async {
                              if (await confirmAction(context, title: '${v ? 'Enable' : 'Disable'} ${k['provider']} key?', message: v ? 'The user can use this key again.' : 'Requests with this key will stop until it is turned back on.')) {
                                await _act(() => api.post('$_base/provider-keys/${k['provider']}/toggle', {'enabled': v}), 'Key ${v ? 'enabled' : 'disabled'}');
                              }
                            },
                          ),
                      ]),
              ),
            ),
            Reveal(
              index: 9,
              child: SectionCard(
                title: 'Sessions (${sessions.length})',
                icon: Icons.devices_rounded,
                child: sessions.isEmpty
                    ? const EmptyView('No active sessions', icon: Icons.devices_other_rounded)
                    : Column(children: [
                        for (final s in sessions)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(sessionClient('${s['userAgent'] ?? ''}').$2),
                            title: Row(children: [
                              Flexible(child: Text('${s['ipAddress'] ?? 'unknown IP'}', style: mono(context), overflow: TextOverflow.ellipsis)),
                              const SizedBox(width: 8),
                              StatusChip(sessionClient('${s['userAgent'] ?? ''}').$1),
                            ]),
                            subtitle: Text('${_shortUa('${s['userAgent'] ?? ''}')}\nstarted ${fmtDate(s['createdAt'])} · expires ${fmtDate(s['expiresAt'])}', style: TextStyle(color: context.ac.faint, fontSize: 12)),
                            isThreeLine: true,
                          ),
                      ]),
              ),
            ),
            Reveal(
              index: 10,
              child: SectionCard(
                title: 'Sign-in methods & usage',
                icon: Icons.login_rounded,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final a in accounts)
                      Builder(builder: (_) {
                        final (label, icon) = signInMethod('${a['providerId']}');
                        return StatusChip('$label · since ${fmtDate(a['createdAt']).split(' ').first}', icon: icon, color: Brand.indigo);
                      }),
                    if (accounts.isEmpty) const Text('—'),
                  ]),
                  const SizedBox(height: 16),
                  BreakdownList(items: [for (final p in asList(usage['byProvider'])) ('${p['provider']}', asInt(p['count']))]),
                ]),
              ),
            ),
          ]),
        ]);
      },
    );
  }

  Future<void> _issueSetupCode(BuildContext context, AdminApi api, String email) async {
    if (!await confirmAction(context, title: 'Issue an admin setup code?', message: '$email can use it once, within its expiry, to set a new admin password and re-enrol their authenticator. Any existing admin password and authenticator for this account are replaced when they use it.')) return;
    try {
      final r = (await api.post('$_base/admin-setup-code') as Map).cast<String, dynamic>();
      if (!context.mounted) return;
      await showAdminDialog<void>(
        context,
        (ctx) => AlertDialog(
          icon: const Icon(Icons.qr_code_2_rounded, color: Brand.indigo, size: 36),
          title: const Text('Admin setup code'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Share this with $email over a trusted channel. It is shown only once.', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(color: ctx.ac.raised, borderRadius: BorderRadius.circular(14)),
                child: SelectableText('${r['setupCode']}', style: mono(ctx, size: 20).copyWith(fontWeight: FontWeight.w800, letterSpacing: 1.5)),
              ),
              const SizedBox(height: 8),
              Text('Expires ${fmtDate(r['expiresAt'])}', style: TextStyle(color: ctx.ac.faint)),
            ]),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await copyText('${r['setupCode']}');
                showOk('Setup code copied');
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copy'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      );
    } catch (e) {
      if (!(e is ApiError && e.elevationRequired)) showErr(e);
    }
  }
}

Widget _kv(BuildContext context, String k, String v, {bool mono = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 130, child: Text(k, style: TextStyle(color: context.ac.muted))),
        Expanded(child: SelectableText(v, style: mono ? TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Consolas', 'Menlo'], fontSize: 12.5, color: context.ac.ink) : const TextStyle(fontWeight: FontWeight.w600))),
      ]),
    );

String _shortUa(String ua) => ua.length > 70 ? '${ua.substring(0, 70)}…' : (ua.isEmpty ? 'unknown device' : ua);

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
