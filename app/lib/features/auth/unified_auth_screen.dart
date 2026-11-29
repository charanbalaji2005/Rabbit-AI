import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/nexora_orb.dart';
import 'auth_forms.dart';
import '../../widgets/motion.dart';

/// One route, two modes. Desktop shows the overlapping-phones composition where the
/// front phone holds the live form; mobile is a single full-screen version of that phone.
class UnifiedAuthScreen extends StatefulWidget {
  const UnifiedAuthScreen({super.key, this.initialMode = AuthMode.login});
  final AuthMode initialMode;
  @override
  State<UnifiedAuthScreen> createState() => _UnifiedAuthScreenState();
}

class _UnifiedAuthScreenState extends State<UnifiedAuthScreen> {
  late AuthMode _mode = widget.initialMode;
  void _set(AuthMode m) => setState(() => _mode = m);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => c.maxWidth >= 1040 && c.maxHeight >= 640
            ? _DesktopAuth(mode: _mode, onMode: _set)
            : _MobileAuth(mode: _mode, onMode: _set),
      );
}

String _modeLabel(AuthMode m) => m == AuthMode.login ? 'Login' : 'Sign Up';
AuthMode _other(AuthMode m) => m == AuthMode.login ? AuthMode.register : AuthMode.login;

class _PhoneHeader extends StatelessWidget {
  const _PhoneHeader({required this.mode, required this.onMode, this.scale = 1});
  final AuthMode mode;
  final ValueChanged<AuthMode> onMode;
  final double scale;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          RabbitLogo(color: Colors.white, size: 18 * scale),
          const Spacer(),
          LiquidPressable(
            onTap: () => onMode(_other(mode)),
            radius: 20 * scale,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 14 * scale, vertical: 7 * scale),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                boxShadow: [BoxShadow(color: NxColors.purple.withValues(alpha: 0.45), blurRadius: 16 * scale)],
              ),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 320),
                curve: Curves.easeOutBack,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  transitionBuilder: (c, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: a, child: c)),
                  child: Row(key: ValueKey(mode), mainAxisSize: MainAxisSize.min, children: [
                    Text(_modeLabel(_other(mode)), style: TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 13 * scale)),
                    SizedBox(width: 4 * scale),
                    Icon(Icons.arrow_forward_rounded, size: 14 * scale, color: Colors.black),
                  ]),
                ),
              ),
            ),
          ),
        ]),
        SizedBox(height: 26 * scale),
        ShimmerText('Brilliance.',
            colors: const [Colors.white, Color(0xFFC9C3FF), Color(0xFF9FF3E8)],
            style: TextStyle(fontSize: 34 * scale, fontWeight: FontWeight.w700, letterSpacing: -1)),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 380),
          switchInCurve: Curves.easeOutBack,
          transitionBuilder: (c, a) => ClipRect(
            child: FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, 0.9), end: Offset.zero).animate(a), child: c)),
          ),
          child: Text(_modeLabel(mode),
              key: ValueKey(mode),
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 22 * scale, fontWeight: FontWeight.w300)),
        ),
      ]);
}

class _MobileAuth extends StatelessWidget {
  const _MobileAuth({required this.mode, required this.onMode});
  final AuthMode mode;
  final ValueChanged<AuthMode> onMode;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final login = mode == AuthMode.login;
    return Scaffold(
      backgroundColor: nx.surface,
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(children: [
          Container(
            color: Colors.black,
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                  child: Reveal(child: _PhoneHeader(mode: mode, onMode: onMode)),
                ),
                const Reveal(index: 2, offset: 30, child: OrbDome(height: 150)),
                const SizedBox(height: 32),
              ]),
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -32),
            child: Reveal(
              index: 3,
              offset: 60,
              child: Container(
              decoration: BoxDecoration(
                color: nx.surface,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
              ),
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    AuthModeToggle(mode: mode, onChanged: onMode),
                    const SizedBox(height: 24),
                    DirectionalSwitcher(
                      forward: !login,
                      alignment: Alignment.topLeft,
                      child: Column(
                        key: ValueKey(mode),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(login ? 'Welcome back' : 'Create your account', style: context.text.headlineMedium),
                          const SizedBox(height: 4),
                          Text(login ? 'Continue to your AI workspace.' : 'Unlock your AI workspace.',
                              style: TextStyle(color: nx.muted)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 460),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: DirectionalSwitcher(
                        forward: !login,
                        child: login ? const LoginForm(key: ValueKey('l')) : const RegisterForm(key: ValueKey('r')),
                      ),
                    ),
                    const SizedBox(height: 28),
                    const Center(child: _LegalLinks()),
                    // Keep the links clear of the gesture bar (the sheet is shifted up 32px).
                    SizedBox(height: (MediaQuery.paddingOf(context).bottom - 16).clamp(0, double.infinity)),
                  ]),
                ),
              ),
            ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _LegalLinks extends StatelessWidget {
  const _LegalLinks();
  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: context.nx.muted, fontSize: 13, fontWeight: FontWeight.w600);
    Widget link(IconData icon, String label, String route) => Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: context.nx.muted),
          const SizedBox(width: 6),
          HoverLink(label, onTap: () => context.push(route), style: style),
        ]);
    return Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 18, runSpacing: 4, children: [
      link(Icons.shield_outlined, 'Privacy Policy', '/privacy'),
      link(Icons.gavel_rounded, 'Terms of Service', '/terms'),
    ]);
  }
}

class _DesktopAuth extends StatelessWidget {
  const _DesktopAuth({required this.mode, required this.onMode});
  final AuthMode mode;
  final ValueChanged<AuthMode> onMode;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(builder: (context, c) {
        return Stack(children: [
          // Oversized clipped wordmark behind everything.
          Positioned(
            left: -c.maxHeight * 0.06,
            top: 0,
            bottom: 0,
            child: ExcludeSemantics(
              child: RotatedBox(
                quarterTurns: 3,
                child: Text('RABBIT',
                    style: TextStyle(
                      fontSize: c.maxHeight * 0.34,
                      fontWeight: FontWeight.w800,
                      height: 1,
                      letterSpacing: -6,
                      color: nx.ink.withValues(alpha: 0.045),
                    )),
              ),
            ),
          ),
          Row(children: [
            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(88, 56, 32, 40),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  InkWell(onTap: () => context.go('/welcome'), child: const RabbitLogo(size: 28)),
                  const Spacer(),
                  const Reveal(offset: 40, child: Padding(padding: EdgeInsets.only(left: 120), child: RabbitOrb(size: 190))),
                  const Spacer(),
                  Reveal(
                    index: 1,
                    offset: 30,
                    child: ShimmerText('Brilliance.',
                        style: TextStyle(fontSize: (c.maxWidth * 0.062).clamp(64, 108), fontWeight: FontWeight.w700, letterSpacing: -3, height: 1)),
                  ),
                  const SizedBox(height: 14),
                  Reveal(index: 2, child: Text('Agents that learn\nyour way.',
                      style: TextStyle(fontSize: 38, fontWeight: FontWeight.w300, color: nx.muted, height: 1.15, letterSpacing: -1))),
                  const SizedBox(height: 22),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Text(
                      'Bring your own AI models, create personalized agents, teach them your knowledge, and shape intelligent assistants around the way you work.',
                      style: TextStyle(fontSize: 17, color: nx.muted, height: 1.55),
                    ),
                  ),
                  const Spacer(),
                  const Align(alignment: Alignment.centerLeft, child: _LegalLinks()),
                ]),
              ),
            ),
            Expanded(flex: 6, child: _Phones(mode: mode, onMode: onMode)),
          ]),
        ]);
      }),
    );
  }
}

class _Phones extends StatelessWidget {
  const _Phones({required this.mode, required this.onMode});
  final AuthMode mode;
  final ValueChanged<AuthMode> onMode;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final h = (c.maxHeight - 80).clamp(560.0, 760.0);
        final w = h * 0.5;
        final stackW = w * 1.72;
        Widget phone(AuthMode m) {
          final isLogin = m == AuthMode.login;
          final active = m == mode;
          return AnimatedPositioned(
            key: ValueKey(m),
            duration: const Duration(milliseconds: 620),
            curve: Curves.easeOutBack,
            left: isLogin ? 0 : w * 0.72,
            top: isLogin ? h * 0.11 : 0,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: active ? 0 : 1),
              duration: const Duration(milliseconds: 620),
              curve: Curves.easeOutBack,
              builder: (context, v, child) => Opacity(
                opacity: (1 - 0.3 * v).clamp(0.0, 1.0),
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0009)
                    ..rotateY((isLogin ? 0.2 : -0.2) * v)
                    ..rotateZ((isLogin ? -0.03 : 0.03) * v),
                  child: Transform.scale(scale: 1 - 0.07 * v, child: child),
                ),
              ),
              child: _PhoneFrame(
                width: w,
                height: h,
                mode: m,
                active: active,
                onMode: onMode,
              ),
            ),
          );
        }

        final order = mode == AuthMode.login ? [AuthMode.register, AuthMode.login] : [AuthMode.login, AuthMode.register];
        return Center(
          child: SizedBox(
            width: stackW,
            height: h * 1.11,
            child: Stack(clipBehavior: Clip.none, children: order.map(phone).toList()),
          ),
        );
      });
}

class _PhoneFrame extends StatelessWidget {
  const _PhoneFrame({required this.width, required this.height, required this.mode, required this.active, required this.onMode});
  final double width, height;
  final AuthMode mode;
  final bool active;
  final ValueChanged<AuthMode> onMode;

  @override
  Widget build(BuildContext context) {
    final scale = width / 360;
    final screen = ClipRRect(
      borderRadius: BorderRadius.circular(40 * scale),
      child: ColoredBox(
        color: Colors.black,
        child: Column(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(22 * scale, 26 * scale, 22 * scale, 0),
            child: _PhoneHeader(mode: mode, onMode: onMode, scale: scale),
          ),
          Expanded(
            child: Stack(children: [
              Positioned(top: 0, left: 0, right: 0, child: OrbDome(height: 150 * scale)),
              Positioned.fill(
                top: 110 * scale,
                child: Container(
                  margin: EdgeInsets.fromLTRB(10 * scale, 0, 10 * scale, 26 * scale),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28 * scale)),
                  child: Theme(
                    data: NxTheme.light(),
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(16 * scale, 22 * scale, 16 * scale, 16 * scale),
                      child: mode == AuthMode.login ? const LoginForm(dense: true) : const RegisterForm(dense: true),
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 9 * scale,
                left: width * 0.33,
                right: width * 0.33,
                child: Container(height: 4, decoration: BoxDecoration(color: Colors.white54, borderRadius: BorderRadius.circular(4))),
              ),
            ]),
          ),
        ]),
      ),
    );

    final frame = Container(
      width: width,
      height: height,
      padding: EdgeInsets.all(7 * scale),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B1D),
        borderRadius: BorderRadius.circular(47 * scale),
        border: Border.all(color: const Color(0xFF3A3A3E), width: 1.5),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: active ? 0.32 : 0.18), blurRadius: 60, offset: const Offset(0, 30)),
          BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 8, offset: const Offset(0, 4)),
        ],
      ),
      child: screen,
    );

    if (active) return frame;
    // The phone behind is a live preview; tapping it brings that mode forward.
    return Semantics(
      button: true,
      label: 'Switch to ${_modeLabel(mode)}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onMode(mode),
          child: IgnorePointer(child: ExcludeFocus(child: frame)),
        ),
      ),
    );
  }
}
