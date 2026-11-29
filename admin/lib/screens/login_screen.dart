import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';

enum _Step { login, setup, code, recovery }

/// Sign in (email + admin password → TOTP), first-time setup (setup code + new admin password
/// → TOTP enrolment) and the one-time recovery codes screen.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  _Step _step = _Step.login;
  bool _forward = true;
  bool _busy = false;
  String? _error;
  LoginStep? _pending;
  List<String> _recovery = const [];

  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _setupCode = TextEditingController();
  final _code = TextEditingController();
  bool _hidePw = true;
  bool _saved = false;

  @override
  void dispose() {
    for (final c in [_email, _password, _confirm, _setupCode, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  void _go(_Step s, {bool forward = true}) => setState(() {
        _forward = forward;
        _step = s;
        _error = null;
      });

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } on ApiError catch (e) {
      setState(() => _error = e.friendly);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  AdminSession get _session => ref.read(sessionProvider);

  Future<void> _login() => _run(() async {
        if (_email.text.trim().isEmpty || _password.text.isEmpty) throw 'Enter your email and admin password.';
        _pending = await _session.login(_email.text, _password.text);
        _code.clear();
        _go(_Step.code);
      });

  Future<void> _setup() => _run(() async {
        final problem = passwordProblem(_password.text, _email.text);
        if (_email.text.trim().isEmpty || _setupCode.text.trim().isEmpty) throw 'Enter your email and the setup code.';
        if (problem != null) throw problem;
        if (_password.text != _confirm.text) throw 'Passwords don’t match.';
        _pending = await _session.setup(_email.text, _setupCode.text, _password.text);
        _code.clear();
        _go(_Step.code);
      });

  Future<void> _verify() => _run(() async {
        final codes = await _session.verify(_pending!.pendingToken, _code.text);
        _password.clear();
        _confirm.clear();
        if (codes != null && codes.isNotEmpty) {
          // The session is live, but the router keeps us here until the codes are acknowledged.
          setState(() => _recovery = codes);
          _go(_Step.recovery);
        }
      });

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final reason = session.signOutReason;
    return Scaffold(
      body: Stack(children: [
        const Positioned.fill(child: _Backdrop()),
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(children: [
                Reveal(
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), gradient: Brand.gradient),
                      child: const Icon(Icons.admin_panel_settings_rounded, color: Colors.white),
                    ),
                    const SizedBox(width: 12),
                    const Flexible(child: Text('Rabbit AI Admin', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.5))),
                  ]),
                ),
                const SizedBox(height: 22),
                if (reason != null && _step == _Step.login)
                  Reveal(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _Banner(text: reason, color: Brand.amber, icon: Icons.lock_clock_rounded),
                    ),
                  ),
                Reveal(
                  index: 1,
                  offset: 30,
                  child: GlassCard(
                    padding: const EdgeInsets.all(24),
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 360),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 380),
                        transitionBuilder: (child, a) {
                          final incoming = child.key == ValueKey(_step);
                          final dir = (_forward ? 1.0 : -1.0) * (incoming ? 1 : -1);
                          return FadeTransition(
                            opacity: a,
                            child: SlideTransition(position: Tween(begin: Offset(0.15 * dir, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
                          );
                        },
                        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                        child: KeyedSubtree(key: ValueKey(_step), child: _body()),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Reveal(
                  index: 2,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(Icons.shield_moon_outlined, size: 15, color: context.ac.faint),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text('Admin sessions are kept in memory only and end after 15 minutes idle.',
                          textAlign: TextAlign.center, style: TextStyle(color: context.ac.faint, fontSize: 12.5)),
                    ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _body() => switch (_step) {
        _Step.login => _loginForm(),
        _Step.setup => _setupForm(),
        _Step.code => _codeForm(),
        _Step.recovery => _recoveryView(),
      };

  Widget _errorBox() => AnimatedSize(
        duration: const Duration(milliseconds: 220),
        child: _error == null ? const SizedBox(width: double.infinity) : Padding(padding: const EdgeInsets.only(bottom: 14), child: _Banner(text: _error!, color: Brand.red, icon: Icons.error_outline_rounded)),
      );

  Widget _title(String t, String sub) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4)),
        const SizedBox(height: 4),
        Text(sub, style: TextStyle(color: context.ac.muted)),
        const SizedBox(height: 20),
      ]);

  Widget _pwField(TextEditingController c, String label, {VoidCallback? onSubmit, ValueChanged<String>? onChanged}) => TextField(
        controller: c,
        obscureText: _hidePw,
        autofillHints: const [AutofillHints.password],
        onChanged: onChanged,
        onSubmitted: onSubmit == null ? null : (_) => onSubmit(),
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.key_rounded),
          suffixIcon: IconButton(
            tooltip: _hidePw ? 'Show password' : 'Hide password',
            onPressed: () => setState(() => _hidePw = !_hidePw),
            icon: Icon(_hidePw ? Icons.visibility_off_outlined : Icons.visibility_outlined),
          ),
        ),
      );

  Widget _primary(String label, VoidCallback? onPressed) => SizedBox(
        width: double.infinity,
        height: 50,
        child: FilledButton(
          onPressed: _busy ? null : onPressed,
          child: _busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      );

  Widget _loginForm() => AutofillGroup(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title('Sign in', 'Use your admin password, then your authenticator code.'),
          _errorBox(),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline_rounded)),
          ),
          const SizedBox(height: 12),
          _pwField(_password, 'Admin password', onSubmit: _login),
          const SizedBox(height: 18),
          _primary('Continue', _login),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () {
              _password.clear();
              _go(_Step.setup);
            },
            icon: const Icon(Icons.vpn_key_outlined, size: 18),
            label: const Text('Set up admin access'),
          ),
        ]),
      );

  Widget _setupForm() => AutofillGroup(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            IconButton(tooltip: 'Back', onPressed: () => _go(_Step.login, forward: false), icon: const Icon(Icons.arrow_back_rounded)),
            const SizedBox(width: 4),
            const Expanded(child: Text('Set up admin access', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4))),
          ]),
          const SizedBox(height: 4),
          Text('Use the single-use setup code from `npm run admin:setup` or from an owner. It expires after 30 minutes.', style: TextStyle(color: context.ac.muted)),
          const SizedBox(height: 18),
          _errorBox(),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline_rounded))),
          const SizedBox(height: 12),
          TextField(
            controller: _setupCode,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [_SetupCodeFormatter()],
            style: mono(context, size: 15),
            decoration: const InputDecoration(labelText: 'Setup code', hintText: 'XXXX-XXXX-XXXX-XXXX', prefixIcon: Icon(Icons.confirmation_number_outlined)),
          ),
          const SizedBox(height: 12),
          _pwField(_password, 'New admin password', onChanged: (_) => setState(() {})),
          const SizedBox(height: 8),
          _StrengthMeter(password: _password.text, email: _email.text),
          const SizedBox(height: 12),
          _pwField(_confirm, 'Confirm admin password', onSubmit: _setup),
          const SizedBox(height: 18),
          _primary('Continue to authenticator', _setup),
        ]),
      );

  Widget _codeForm() {
    final p = _pending;
    final enroll = p?.enroll ?? false;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(tooltip: 'Back', onPressed: () => _go(_Step.login, forward: false), icon: const Icon(Icons.arrow_back_rounded)),
        const SizedBox(width: 4),
        Expanded(child: Text(enroll ? 'Set up your authenticator' : 'Two-step verification', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4))),
      ]),
      const SizedBox(height: 4),
      Text(
        enroll
            ? 'Scan this QR code with an authenticator app (Google Authenticator, 1Password, Authy…), then enter the 6-digit code it shows.'
            : 'Enter the 6-digit code from your authenticator app, or one of your recovery codes.',
        style: TextStyle(color: context.ac.muted),
      ),
      const SizedBox(height: 18),
      _errorBox(),
      if (enroll && p?.otpauthUrl != null) ...[
        Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.8, end: 1),
            duration: const Duration(milliseconds: 600),
            curve: Curves.elasticOut,
            builder: (context, s, child) => Transform.scale(scale: s, child: child),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), boxShadow: [BoxShadow(color: Brand.purple.withValues(alpha: 0.25), blurRadius: 24)]),
              child: QrImageView(data: p!.otpauthUrl!, size: 190, backgroundColor: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (p.secret != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: context.ac.raised, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Expanded(child: SelectableText(p.secret!, style: mono(context))),
              IconButton(
                tooltip: 'Copy secret',
                onPressed: () async {
                  await copyText(p.secret!);
                  showOk('Secret copied');
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
              ),
            ]),
          ),
        const SizedBox(height: 14),
      ],
      TextField(
        controller: _code,
        autofocus: true,
        textAlign: TextAlign.center,
        style: mono(context, size: 22).copyWith(letterSpacing: 6, fontWeight: FontWeight.w700),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9a-zA-Z-]')), LengthLimitingTextInputFormatter(16)],
        decoration: InputDecoration(hintText: enroll ? '123456' : '123456 or xxxx-xxxx-xxxx'),
        onSubmitted: (_) => _verify(),
      ),
      const SizedBox(height: 18),
      _primary(enroll ? 'Verify and finish setup' : 'Verify', _verify),
    ]);
  }

  Widget _recoveryView() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          Icon(Icons.health_and_safety_rounded, color: Brand.emerald),
          SizedBox(width: 10),
          Expanded(child: Text('Save your recovery codes', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4))),
        ]),
        const SizedBox(height: 6),
        Text('Each code works once if you lose your authenticator. They will not be shown again.', style: TextStyle(color: context.ac.muted)),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: context.ac.raised, borderRadius: BorderRadius.circular(14)),
          child: Wrap(spacing: 18, runSpacing: 8, children: [
            for (final (i, c) in _recovery.indexed) Reveal(index: i, child: SelectableText(c, style: mono(context, size: 15).copyWith(fontWeight: FontWeight.w700))),
          ]),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () async {
            await copyText(_recovery.join('\n'));
            showOk('Recovery codes copied');
          },
          icon: const Icon(Icons.copy_all_rounded),
          label: const Text('Copy all'),
        ),
        const SizedBox(height: 6),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _saved,
          onChanged: (v) => setState(() => _saved = v ?? false),
          title: const Text('I saved these codes somewhere safe'),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        const SizedBox(height: 8),
        // The router redirects to the panel once recovery codes are acknowledged.
        _primary('Enter the admin panel', _saved ? () => ref.read(sessionProvider).finishRecovery() : null),
      ]);
}

/// Returns why [pw] is not acceptable as an admin password, or null.
String? passwordProblem(String pw, String email) {
  if (pw.length < 12) return 'Use at least 12 characters.';
  final local = email.trim().toLowerCase().split('@').first;
  final lower = pw.toLowerCase();
  if (email.trim().isNotEmpty && (lower.contains(email.trim().toLowerCase()) || (local.length >= 4 && lower.contains(local)))) {
    return 'The password must not contain your email.';
  }
  return null;
}

/// 0..4 estimate from length and character variety.
int passwordScore(String pw) {
  if (pw.isEmpty) return 0;
  var kinds = 0;
  for (final r in [RegExp('[a-z]'), RegExp('[A-Z]'), RegExp('[0-9]'), RegExp(r'[^a-zA-Z0-9]')]) {
    if (r.hasMatch(pw)) kinds++;
  }
  var s = 0;
  if (pw.length >= 12) s++;
  if (pw.length >= 16) s++;
  if (kinds >= 3) s++;
  if (kinds == 4 && pw.length >= 14) s++;
  return math.min(4, s);
}

class _StrengthMeter extends StatelessWidget {
  const _StrengthMeter({required this.password, required this.email});
  final String password, email;
  @override
  Widget build(BuildContext context) {
    final problem = password.isEmpty ? null : passwordProblem(password, email);
    final score = problem != null ? math.min(1, passwordScore(password)) : passwordScore(password);
    const labels = ['Too weak', 'Weak', 'Fair', 'Strong', 'Excellent'];
    const colors = [Brand.red, Brand.red, Brand.amber, Brand.emerald, Brand.teal];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        for (var i = 0; i < 4; i++)
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              margin: EdgeInsets.only(right: i < 3 ? 6 : 0),
              height: 6,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), color: i < score ? colors[score] : context.ac.raised),
            ),
          ),
      ]),
      const SizedBox(height: 6),
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: Text(
          password.isEmpty ? 'At least 12 characters, not containing your email.' : (problem ?? labels[score]),
          key: ValueKey('$problem$score${password.isEmpty}'),
          style: TextStyle(fontSize: 12.5, color: password.isEmpty ? context.ac.faint : (problem != null ? Brand.red : colors[score]), fontWeight: FontWeight.w600),
        ),
      ),
    ]);
  }
}

/// Formats setup codes as XXXX-XXXX-XXXX-XXXX while typing.
class _SetupCodeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final raw = newValue.text.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    final clipped = raw.length > 16 ? raw.substring(0, 16) : raw;
    final b = StringBuffer();
    for (var i = 0; i < clipped.length; i++) {
      if (i > 0 && i % 4 == 0) b.write('-');
      b.write(clipped[i]);
    }
    final s = b.toString();
    return TextEditingValue(text: s, selection: TextSelection.collapsed(offset: s.length));
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.color, required this.icon});
  final String text;
  final Color color;
  final IconData icon;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        key: ValueKey(text),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 480),
        builder: (context, v, child) => Transform.translate(offset: Offset(math.sin(v * math.pi * 5) * 6 * (1 - v), 0), child: child),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14), border: Border.all(color: color.withValues(alpha: 0.35))),
          child: Row(children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13.5))),
          ]),
        ),
      );
}

/// Slowly drifting brand blobs behind the login card.
class _Backdrop extends StatefulWidget {
  const _Backdrop();
  @override
  State<_Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<_Backdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 18));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!reducedMotion(context) && !_c.isAnimating) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value * math.pi * 2;
          Widget blob(Color c, double ax, double ay, double ph) => Align(
                alignment: Alignment(ax * math.cos(t + ph), ay * math.sin(t + ph)),
                child: Container(
                  width: 420,
                  height: 420,
                  decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c.withValues(alpha: 0.22), c.withValues(alpha: 0)])),
                ),
              );
          return Stack(children: [blob(Brand.indigo, 0.8, 0.7, 0), blob(Brand.purple, 0.7, 0.8, 2.1), blob(Brand.teal, 0.9, 0.6, 4.2)]);
        },
      );
}

