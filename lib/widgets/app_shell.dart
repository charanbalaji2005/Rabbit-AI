import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../core/util.dart';
import '../features/auth/auth_repository.dart';
import '../features/profile/profile_repository.dart';
import 'common.dart';
import 'glass.dart';
import 'motion.dart';
import 'motion.dart';

enum _Menu { none, nav, profile }

/// Minimal top bar with the circular hamburger and avatar from the reference,
/// each opening an anchored floating panel. Outside tap or Esc closes them.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;
  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  _Menu _menu = _Menu.none;
  static const _barHeight = 72.0;

  void _toggle(_Menu m) => setState(() => _menu = _menu == m ? _Menu.none : m);
  void _close() => setState(() => _menu = _Menu.none);

  void _go(String path) {
    _close();
    context.go(path);
  }

  Future<void> _logout() async {
    _close();
    final ok = await confirmDialog(context, title: 'Log out?', message: 'You’ll need to log in again to reach your agents.', confirmLabel: 'Log out');
    if (ok) await ref.read(authControllerProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final user = ref.watch(authControllerProvider).valueOrNull;
    final avatar = ref.watch(profileProvider).valueOrNull?.avatarData;
    final width = MediaQuery.sizeOf(context).width;
    final panelWidth = (width - 24).clamp(220.0, width >= 700 ? 300.0 : 260.0);

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: Stack(children: [
              Column(children: [
                const SizedBox(height: _barHeight),
                Expanded(child: widget.child),
              ]),
              if (_menu != _Menu.none)
                Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _close)),
              Positioned(
                top: _barHeight - 8,
                left: 14,
                child: _Panel(
                  visible: _menu == _Menu.nav,
                  alignment: Alignment.topLeft,
                  width: panelWidth,
                  child: _menu == _Menu.nav ? _NavPanel(location: widget.location, onGo: _go) : const SizedBox(height: 280),
                ),
              ),
              Positioned(
                top: _barHeight - 8,
                right: 14,
                child: _Panel(
                  visible: _menu == _Menu.profile,
                  alignment: Alignment.topRight,
                  width: panelWidth + 20,
                  child: _menu != _Menu.profile ? const SizedBox(height: 320) : _ProfilePanel(
                    name: user?.displayName ?? '',
                    email: user?.email ?? '',
                    initial: user?.initial ?? '?',
                    avatar: avatar,
                    onGo: _go,
                    onLogout: _logout,
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: _barHeight,
                child: DecoratedBox(
                  decoration: const BoxDecoration(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(children: [
                      CircleControl(
                        tooltip: _menu == _Menu.nav ? 'Close menu' : 'Open menu',
                        onTap: () => _toggle(_Menu.nav),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          child: Icon(_menu == _Menu.nav ? Icons.close_rounded : Icons.menu_rounded,
                              key: ValueKey(_menu == _Menu.nav), color: nx.ink.withValues(alpha: 0.75)),
                        ),
                      ),
                      const Spacer(),
                      ThemeToggle(
                        mode: ref.watch(themeModeProvider),
                        onChanged: (m) => ref.read(themeModeProvider.notifier).set(m),
                      ),
                      const SizedBox(width: 10),
                      CircleControl(
                        tooltip: _menu == _Menu.profile ? 'Close profile menu' : 'Profile menu',
                        onTap: () => _toggle(_Menu.profile),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 160),
                          child: _menu == _Menu.profile
                              ? Icon(Icons.close_rounded, key: const ValueKey('x'), color: nx.ink.withValues(alpha: 0.75))
                              : NxAvatar(
                                  key: const ValueKey('a'),
                                  initial: user?.initial ?? '?',
                                  dataUri: avatar,
                                  size: 34,
                                  color: const Color(0xFF1F3A52),
                                ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.visible, required this.alignment, required this.width, required this.child});
  final bool visible;
  final Alignment alignment;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: visible ? 1 : 0,
          child: AnimatedScale(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            scale: visible ? 1 : 0.94,
            alignment: alignment,
            child: SizedBox(
              width: width,
              child: GlassPanel(
                radius: 24,
                padding: const EdgeInsets.all(8),
                child: Material(type: MaterialType.transparency, child: child),
              ),
            ),
          ),
        ),
      );
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.icon, required this.label, required this.onTap, this.selected = false, this.trailing, this.color});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final Widget? trailing;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        hoverColor: nx.raised,
        child: Ink(
          decoration: BoxDecoration(color: selected ? nx.raised : Colors.transparent, borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(children: [
              LiquidIcon(icon, size: 20, color: color ?? nx.ink, active: selected),
              const SizedBox(width: 12),
              Expanded(child: Text(label, style: TextStyle(fontSize: 15, color: color ?? nx.ink))),
              if (trailing != null) trailing!,
            ]),
          ),
        ),
      ),
    );
  }
}

class _NavPanel extends StatelessWidget {
  const _NavPanel({required this.location, required this.onGo});
  final String location;
  final ValueChanged<String> onGo;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(padding: EdgeInsets.fromLTRB(12, 10, 12, 10), child: RabbitLogo(size: 20)),
        for (final (i, item) in [
        _MenuItem(icon: Icons.grid_view_rounded, label: 'Dashboard', selected: location.startsWith('/agents'), onTap: () => onGo('/agents')),
        _MenuItem(icon: Icons.edit_square, label: 'New Chat', selected: location == '/app', onTap: () => onGo('/app?n=${DateTime.now().millisecondsSinceEpoch}')),
        _MenuItem(icon: Icons.history_rounded, label: 'History', selected: location == '/history', onTap: () => onGo('/history')),
        _MenuItem(icon: Icons.fact_check_outlined, label: 'Resume Grader', selected: location == '/resume', onTap: () => onGo('/resume')),
        _MenuItem(icon: Icons.hub_outlined, label: 'GitHub', selected: location == '/github', onTap: () => onGo('/github')),
        _MenuItem(icon: Icons.key_rounded, label: 'Provider Keys', selected: location == '/keys', onTap: () => onGo('/keys')),
        _MenuItem(icon: Icons.data_object_rounded, label: 'Developer Docs', selected: location == '/docs', onTap: () => onGo('/docs')),
        ].indexed)
          Reveal(index: i, offset: 8, child: item),
      ]);
}

class _ProfilePanel extends StatelessWidget {
  const _ProfilePanel({required this.name, required this.email, required this.initial, required this.avatar, required this.onGo, required this.onLogout});
  final String name, email, initial;
  final String? avatar;
  final ValueChanged<String> onGo;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => onGo('/profile'),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            NxAvatar(initial: initial, dataUri: avatar, size: 34, color: const Color(0xFF1F3A52)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: nx.muted)),
              ]),
            ),
          ]),
        ),
      ),
      for (final (i, item) in [
      _MenuItem(icon: Icons.person_outline_rounded, label: 'Profile & Settings', onTap: () => onGo('/profile')),
      _MenuItem(icon: Icons.psychology_alt_outlined, label: 'Memory', onTap: () => onGo('/memory')),
      _MenuItem(icon: Icons.auto_awesome, label: 'Connect Claude', onTap: () => onGo('/connect/claude')),
      _MenuItem(icon: Icons.smart_toy_outlined, label: 'Create an agent', onTap: () => onGo('/agents/new')),
      _MenuItem(icon: Icons.help_outline_rounded, label: 'Help', onTap: () => onGo('/docs')),
      _MenuItem(icon: Icons.shield_outlined, label: 'Privacy Policy', onTap: () => onGo('/privacy')),
      _MenuItem(icon: Icons.logout_rounded, label: 'Log Out', onTap: onLogout),
      ].indexed)
        Reveal(index: i, offset: 8, child: item),
    ]);
  }
}
