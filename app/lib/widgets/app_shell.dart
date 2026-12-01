import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../core/util.dart';
import '../features/auth/auth_repository.dart';
import '../features/profile/profile_repository.dart';
import '../features/update/update_service.dart';
import 'common.dart';
import 'glass.dart';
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

  bool _updateNoticeShown = false;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    // Once per launch: tell the user when a newer release is out.
    ref.listen(availableUpdateProvider, (_, next) {
      final r = next.valueOrNull;
      if (r == null || _updateNoticeShown || !mounted) return;
      _updateNoticeShown = true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text('Rabbit AI v${r.version} is available. See what’s new in Settings.'),
        action: SnackBarAction(label: 'View', onPressed: () => context.go('/profile')),
      ));
    });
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
              // Dim + blur the page behind an open menu so the glass panel stays legible.
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: _menu == _Menu.none,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _close,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: _menu == _Menu.none ? 0 : 1),
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      builder: (context, v, _) => v <= 0.01
                          ? const SizedBox.expand()
                          : BackdropFilter(
                              filter: ui.ImageFilter.blur(sigmaX: 14 * v, sigmaY: 14 * v),
                              child: ColoredBox(color: nx.bg.withValues(alpha: 0.55 * v)),
                            ),
                    ),
                  ),
                ),
              ),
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
                    seed: user?.id,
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
                                  seed: user?.id,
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
                overlay: true,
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
  const _MenuItem({required this.icon, required this.label, required this.onTap, this.selected = false, this.paintSelection = true});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final bool paintSelection;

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
          decoration: BoxDecoration(color: selected && paintSelection ? nx.raised : Colors.transparent, borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(children: [
              LiquidIcon(icon, size: 20, color: nx.ink, active: selected),
              const SizedBox(width: 12),
              Expanded(
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: DefaultTextStyle.of(context).style.merge(TextStyle(fontSize: 15, color: nx.ink, fontWeight: selected ? FontWeight.w700 : FontWeight.w400)),
                  child: Text(label),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _NavPanel extends StatefulWidget {
  const _NavPanel({required this.location, required this.onGo});
  final String location;
  final ValueChanged<String> onGo;
  @override
  State<_NavPanel> createState() => _NavPanelState();
}

/// Nav menu with a liquid-glass selection pill. Tap an option and the pill glides there before
/// navigating. Or hold the pill and drag it up or down: it follows your finger, stretches like
/// jelly with the drag speed, ticks a haptic on every option it crosses, and on release springs
/// onto the nearest option (with a slight overshoot) and opens it.
class _NavPanelState extends State<_NavPanel> {
  static const _itemHeight = 48.0;
  int? _tapped;

  /// Pill top while dragging (null when not dragging).
  double? _dragTop;
  double _grab = 0;
  double _stretch = 0;
  int? _hover;

  List<(IconData, String, bool Function(String), String Function())> get _items => [
        (Icons.grid_view_rounded, 'Dashboard', (l) => l.startsWith('/agents'), () => '/agents'),
        (Icons.edit_square, 'New Chat', (l) => l == '/app', () => '/app?n=${DateTime.now().millisecondsSinceEpoch}'),
        (Icons.history_rounded, 'History', (l) => l == '/history', () => '/history'),
        (Icons.fact_check_outlined, 'Resume Grader', (l) => l == '/resume', () => '/resume'),
        (Icons.hub_outlined, 'GitHub', (l) => l == '/github', () => '/github'),
        (Icons.key_rounded, 'Provider Keys', (l) => l == '/keys', () => '/keys'),
        (Icons.data_object_rounded, 'Developer Docs', (l) => l == '/docs', () => '/docs'),
      ];

  int get _current => _items.indexWhere((it) => it.$3(widget.location));
  int get _sel => _tapped ?? _hover ?? _current;

  void _tap(int i, String path) {
    if (_tapped != null) return;
    setState(() => _tapped = i);
    Future.delayed(const Duration(milliseconds: 420), () {
      if (mounted) widget.onGo(path);
    });
  }

  void _dragStart(DragStartDetails d) {
    final sel = _sel;
    if (_tapped != null || sel < 0) return;
    final top = sel * _itemHeight;
    final y = d.localPosition.dy;
    // Only the pill itself is grabbable (with a little slop for fingers).
    if (y < top - 6 || y > top + _itemHeight + 6) return;
    HapticFeedback.lightImpact();
    setState(() {
      _grab = y - top;
      _dragTop = top;
      _hover = sel;
    });
  }

  void _dragUpdate(DragUpdateDetails d) {
    if (_dragTop == null) return;
    final max = (_items.length - 1) * _itemHeight;
    final top = (d.localPosition.dy - _grab).clamp(-10.0, max + 10);
    final hover = (top / _itemHeight).round().clamp(0, _items.length - 1);
    if (hover != _hover) HapticFeedback.selectionClick();
    setState(() {
      _dragTop = top;
      _hover = hover;
      _stretch = (d.delta.dy.abs() / 18).clamp(0.0, 0.35);
    });
  }

  void _dragEnd() {
    if (_dragTop == null) return;
    final target = _hover ?? _current;
    setState(() {
      _dragTop = null;
      _stretch = 0;
    });
    HapticFeedback.mediumImpact();
    if (target >= 0 && target != _current) {
      _tap(target, _items[target].$4());
    } else {
      setState(() => _hover = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final items = _items;
    final sel = _sel;
    final dragging = _dragTop != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(padding: EdgeInsets.fromLTRB(12, 10, 12, 10), child: RabbitLogo(size: 20)),
      GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: _dragStart,
        onVerticalDragUpdate: _dragUpdate,
        onVerticalDragEnd: (_) => _dragEnd(),
        onVerticalDragCancel: _dragEnd,
        child: Stack(clipBehavior: Clip.none, children: [
          if (sel >= 0)
            AnimatedPositioned(
              duration: dragging ? Duration.zero : const Duration(milliseconds: 480),
              curve: Curves.easeOutBack,
              top: (_dragTop ?? sel * _itemHeight) + 2,
              left: 0,
              right: 0,
              height: _itemHeight - 4,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: _stretch),
                duration: const Duration(milliseconds: 140),
                builder: (context, st, child) => Transform(
                  alignment: Alignment.center,
                  // Jelly: taller and narrower the faster you drag; lifts slightly while held.
                  transform: Matrix4.diagonal3Values((dragging ? 1.03 : 1) - st * 0.12, (dragging ? 1.06 : 1) + st, 1),
                  child: child,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(color: Colors.black.withValues(alpha: dragging ? 0.16 : 0.07), blurRadius: dragging ? 22 : 10, offset: Offset(0, dragging ? 8 : 3)),
                      if (dragging) BoxShadow(color: NxColors.purple.withValues(alpha: 0.28), blurRadius: 18, spreadRadius: -4),
                    ],
                  ),
                  child: LiquidGlass(
                    radius: 16,
                    blur: 18,
                    tint: Colors.white.withValues(alpha: dark ? 0.12 : 0.55),
                    interactive: true,
                    child: Stack(children: [
                      // Gradient rim that lights up while held.
                      Positioned.fill(
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 200),
                          opacity: dragging ? 1 : 0,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: NxColors.purple.withValues(alpha: 0.55), width: 1.4),
                            ),
                          ),
                        ),
                      ),
                      // Grip hint: this pill can be dragged.
                      Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 220),
                            scale: dragging ? 1.15 : 1,
                            child: Icon(Icons.drag_indicator_rounded, size: 18, color: nx.ink.withValues(alpha: dragging ? 0.7 : 0.3)),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (i, it) in items.indexed)
              SizedBox(
                height: _itemHeight,
                child: Reveal(
                  index: i,
                  offset: 8,
                  child: AnimatedSlide(
                    // The option under the pill nudges right while dragging.
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    offset: Offset(dragging && i == _hover ? 0.03 : 0, 0),
                    child: _MenuItem(
                      icon: it.$1,
                      label: it.$2,
                      selected: i == sel,
                      paintSelection: false,
                      onTap: () => _tap(i, it.$4()),
                    ),
                  ),
                ),
              ),
          ]),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
        child: Row(children: [
          Icon(Icons.swipe_vertical_rounded, size: 14, color: nx.faint),
          const SizedBox(width: 6),
          Flexible(child: Text('Hold and drag the highlight to switch', style: TextStyle(fontSize: 11.5, color: nx.faint))),
        ]),
      ),
    ]);
  }
}

class _ProfilePanel extends StatelessWidget {
  const _ProfilePanel({required this.name, required this.email, required this.initial, required this.avatar, required this.onGo, required this.onLogout, this.seed});
  final String name, email, initial;
  final String? seed;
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
            NxAvatar(initial: initial, dataUri: avatar, seed: seed, size: 34, color: const Color(0xFF1F3A52)),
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
