import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';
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
          Material(
            color: Colors.white,
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: () => onMode(_other(mode)),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 14 * scale, vertical: 7 * scale),
                child: Text(_modeLabel(_other(mode)),
                    style: TextStyle(color: Colors.black, fontWeight: FontWeight.w600, fontSize: 13 * scale)),
              ),
            ),
          ),
        ]),
        SizedBox(height: 26 * scale),
        Text('Brilliance.',
            style: TextStyle(color: Colors.white, fontSize: 34 * scale, fontWeight: FontWeight.w700, letterSpacing: -1)),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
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
                  child: _PhoneHeader(mode: mode, onMode: onMode),
                ),
                const OrbDome(height: 150),
                const SizedBox(height: 32),
              ]),
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -32),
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
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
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
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: login ? const LoginForm(key: ValueKey('l')) : const RegisterForm(key: ValueKey('r')),
                      ),
                    ),
                    const SizedBox(height: 24),
                    const _LegalLinks(),
                  ]),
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
    final style = TextStyle(color: context.nx.muted, fontSize: 13);
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      TextButton(onPressed: () => context.push('/privacy'), child: Text('Privacy Policy', style: style)),
      TextButton(onPressed: () => context.push('/terms'), child: Text('Terms of Service', style: style)),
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
                  const Padding(padding: EdgeInsets.only(left: 120), child: RabbitOrb(size: 190)),
                  const Spacer(),
                  Text('Brilliance.',
                      style: TextStyle(fontSize: (c.maxWidth * 0.062).clamp(64, 108), fontWeight: FontWeight.w700, letterSpacing: -3, height: 1)),
                  const SizedBox(height: 14),
                  Text('Agents that learn\nyour way.',
                      style: TextStyle(fontSize: 38, fontWeight: FontWeight.w300, color: nx.muted, height: 1.15, letterSpacing: -1)),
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
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            left: isLogin ? 0 : w * 0.72,
            top: isLogin ? h * 0.11 : 0,
            child: AnimatedScale(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              scale: active ? 1 : 0.95,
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
