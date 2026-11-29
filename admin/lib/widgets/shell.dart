import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import 'security_dialogs.dart';
import 'ui.dart';

class NavItem {
  const NavItem(this.path, this.label, this.icon, {this.ownerOnly = false});
  final String path, label;
  final IconData icon;
  final bool ownerOnly;
}

const navItems = [
  NavItem('/', 'Dashboard', Icons.space_dashboard_rounded),
  NavItem('/users', 'Users', Icons.people_alt_rounded),
  NavItem('/agents', 'Agents', Icons.smart_toy_rounded),
  NavItem('/api-keys', 'API keys', Icons.vpn_key_rounded),
  NavItem('/conversations', 'Conversations', Icons.forum_rounded),
  NavItem('/finetune', 'Fine-tune jobs', Icons.model_training_rounded),
  NavItem('/usage', 'Usage', Icons.insights_rounded),
  NavItem('/database', 'Database', Icons.storage_rounded),
  NavItem('/server-keys', 'AI keys', Icons.key_rounded),
  NavItem('/settings', 'Settings', Icons.tune_rounded, ownerOnly: true),
  NavItem('/emails', 'Update emails', Icons.campaign_rounded, ownerOnly: true),
  NavItem('/audit', 'Audit log', Icons.receipt_long_rounded),
  NavItem('/security', 'Security', Icons.shield_rounded),
  NavItem('/system', 'System', Icons.memory_rounded),
];

int _selected(String location) {
  var best = 0;
  for (var i = 1; i < navItems.length; i++) {
    if (location == navItems[i].path || location.startsWith('${navItems[i].path}/')) best = i;
  }
  return best;
}

/// Sidebar on wide screens, drawer on narrow ones; also hosts the idle-timeout dialog.
class AdminShell extends ConsumerStatefulWidget {
  const AdminShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;
  @override
  ConsumerState<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends ConsumerState<AdminShell> {
  late final AdminSession _session = ref.read(sessionProvider);
  bool _dialogOpen = false;

  @override
  void initState() {
    super.initState();
    _session.idleWarning.addListener(_onIdle);
  }

  @override
  void dispose() {
    _session.idleWarning.removeListener(_onIdle);
    super.dispose();
  }

  Future<void> _onIdle() async {
    if (!_session.idleWarning.value || _dialogOpen || !mounted) return;
    _dialogOpen = true;
    await showAdminDialog<void>(context, (_) => IdleWarningDialog(session: _session), dismissible: false);
    _dialogOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final sel = _selected(widget.location);
    // Page transitions come from the routes; the nested navigator must not be duplicated here.
    final content = widget.child;
    if (wide) {
      return Scaffold(
        body: Row(children: [
          // Floating glass sidebar over the backdrop.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
            child: SizedBox(width: 252, child: LiquidGlass(radius: 26, blur: 26, child: _Sidebar(selected: sel))),
          ),
          Expanded(child: content),
        ]),
      );
    }
    return Scaffold(
      extendBodyBehindAppBar: false,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: LiquidGlass(
              radius: 999,
              blur: 22,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(children: [
                Builder(builder: (ctx) => IconButton(tooltip: 'Menu', icon: const Icon(Icons.menu_rounded), onPressed: () => Scaffold.of(ctx).openDrawer())),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    child: Text(navItems[sel].label, key: ValueKey(sel), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                  ),
                ),
                const _ElevationChip(),
                const ThemeToggle(),
              ]),
            ),
          ),
        ),
      ),
      drawer: Drawer(
        width: 290,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: SafeArea(child: LiquidGlass(radius: 26, blur: 28, child: _Sidebar(selected: sel, inDrawer: true))),
        ),
      ),
      body: content,
    );
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.selected, this.inDrawer = false});
  final int selected;
  final bool inDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final admin = session.admin;
        final items = navItems.where((n) => !n.ownerOnly || (admin?.isOwner ?? false)).toList();
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
            child: Row(children: [
              const InkTile(icon: Icons.admin_panel_settings_rounded, size: 36, radius: 11),
              const SizedBox(width: 10),
              const Expanded(child: Text('Rabbit Admin', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.4))),
              if (!inDrawer) const ThemeToggle(),
            ]),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.symmetric(horizontal: 10), children: [
              // A single glass pill slides between items instead of each tile lighting up.
              Stack(children: [
                _SlidingHighlight(index: items.indexWhere((n) => navItems.indexOf(n) == selected)),
                Column(children: [
                  for (final (i, n) in items.indexed)
                    Reveal(
                      index: i,
                      offset: 8,
                      child: _NavTile(item: n, active: navItems.indexOf(n) == selected, onTap: () {
                        if (inDrawer) Navigator.of(context).pop();
                        context.go(n.path);
                      }),
                    ),
                ]),
              ]),
            ]),
          ),
          if (admin != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: GlassCard(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: roleColor(admin.role).withValues(alpha: 0.15),
                      child: Text(admin.name.isEmpty ? '?' : admin.name[0].toUpperCase(), style: TextStyle(color: roleColor(admin.role), fontWeight: FontWeight.w800)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(admin.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(admin.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.ac.faint, fontSize: 12)),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: Wrap(spacing: 6, runSpacing: 6, children: [
                        StatusChip(admin.role, color: roleColor(admin.role), icon: Icons.workspace_premium_rounded),
                        const _ElevationChip(),
                      ]),
                    ),
                    IconButton(
                      tooltip: 'Sign out',
                      onPressed: () async {
                        if (await confirmAction(context, title: 'Sign out?', message: 'Your admin session will end on the server.')) {
                          await session.signOut(reason: 'You signed out.');
                        }
                      },
                      icon: const Icon(Icons.logout_rounded, size: 20),
                    ),
                  ]),
                ]),
              ),
            ),
        ]);
      },
    );
  }
}

class _NavTile extends StatefulWidget {
  const _NavTile({required this.item, required this.active, required this.onTap});
  final NavItem item;
  final bool active;
  final VoidCallback onTap;
  @override
  State<_NavTile> createState() => _NavTileState();
}

class _NavTileState extends State<_NavTile> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final ac = context.ac;
    final a = widget.active;
    return SizedBox(
      height: _navItemHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: PressScale(
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: !a && _hover ? ac.ink.withValues(alpha: 0.05) : Colors.transparent),
              child: Row(children: [
                AnimatedScale(
                  scale: a || _hover ? 1.12 : 1,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  child: Icon(widget.item.icon, size: 20, color: a ? ac.ink : ac.muted),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 200),
                    style: DefaultTextStyle.of(context).style.merge(TextStyle(fontWeight: a ? FontWeight.w800 : FontWeight.w600, color: a ? ac.ink : ac.muted)),
                    child: Text(widget.item.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

const _navItemHeight = 48.0;

/// Glass pill behind the selected nav item; springs to the new item when the route changes.
class _SlidingHighlight extends StatelessWidget {
  const _SlidingHighlight({required this.index});
  final int index;
  @override
  Widget build(BuildContext context) {
    if (index < 0) return const SizedBox.shrink();
    return AnimatedPadding(
      duration: reducedMotion(context) ? Duration.zero : const Duration(milliseconds: 520),
      curve: Curves.easeOutBack,
      padding: EdgeInsets.only(top: index * _navItemHeight + 2),
      child: SizedBox(height: _navItemHeight - 4, child: LiquidGlass(radius: 16, blur: 0, shadow: true, child: const SizedBox.expand())),
    );
  }
}

/// Shows whether the session is elevated, with a live countdown.
class _ElevationChip extends ConsumerWidget {
  const _ElevationChip();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(sessionProvider);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => StreamBuilder<int>(
        stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
        builder: (context, _) {
          if (!s.elevated) return const StatusChip('standard', icon: Icons.lock_outline_rounded);
          final left = s.elevatedUntil!.difference(DateTime.now());
          return StatusChip('elevated ${fmtDuration(left)}', color: Brand.emerald, icon: Icons.lock_open_rounded);
        },
      ),
    );
  }
}
