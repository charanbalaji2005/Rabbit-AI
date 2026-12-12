import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/demo_mode.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import 'auth_repository.dart';
import 'validators.dart';
import '../../widgets/motion.dart';

enum AuthMode { login, register }

/// Fields cascade in one after another.
List<Widget> _stagger(List<Widget> children) => [for (final (i, c) in children.indexed) Reveal(index: i, offset: 20, child: c)];

/// Segmented [ Login | Register ] switch.
class AuthModeToggle extends StatelessWidget {
  const AuthModeToggle({super.key, required this.mode, required this.onChanged});
  final AuthMode mode;
  final ValueChanged<AuthMode> onChanged;

  @override
  Widget build(BuildContext context) => SlidingSegments<AuthMode>(
        values: const [AuthMode.login, AuthMode.register],
        labels: const ['Login', 'Register'],
        icons: const [Icons.login_rounded, Icons.person_add_alt_1_rounded],
        selected: mode,
        onChanged: onChanged,
      );
}

enum _Social { google, github }

/// Side-by-side [ Google | GitHub ] sign-in buttons. Only one provider runs at a time.
class SocialAuthButtons extends ConsumerStatefulWidget {
  const SocialAuthButtons({super.key, this.onError, this.dense = false});
  final ValueChanged<String?>? onError;
  final bool dense;
  @override
  ConsumerState<SocialAuthButtons> createState() => _SocialAuthButtonsState();
}

class _SocialAuthButtonsState extends ConsumerState<SocialAuthButtons> {
  _Social? _loading;

  Future<void> _go(_Social p) async {
    setState(() => _loading = p);
    widget.onError?.call(null);
    final auth = ref.read(authControllerProvider.notifier);
    try {
      await (p == _Social.google ? auth.google() : auth.github());
    } on AuthCancelled {
      // User closed the sign-in sheet or browser tab: no error.
    } catch (e) {
      widget.onError?.call(errorText(e));
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  Widget _button(_Social p, Widget logo, String label) {
    final nx = context.nx;
    final busy = _loading == p;
    return Expanded(
      child: SizedBox(
        height: widget.dense ? 46 : 50,
        child: OutlinedButton(
          onPressed: _loading == null ? () => _go(p) : null,
          style: OutlinedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            disabledForegroundColor: Colors.black54,
            side: BorderSide(color: nx.border),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: busy
              ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.black))
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  logo,
                  const SizedBox(width: 10),
                  Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Row(children: [
        _button(_Social.google, const GoogleLogo(size: 20), 'Google'),
        SizedBox(width: widget.dense ? 10 : 12),
        _button(_Social.github, const GitHubLogo(size: 20), 'GitHub'),
      ]);
}

/// "By creating an account you agree to the Terms and Privacy Policy." as one centred,
/// naturally wrapping paragraph with inline tappable links.
class _AgreementText extends StatefulWidget {
  const _AgreementText();
  @override
  State<_AgreementText> createState() => _AgreementTextState();
}

class _AgreementTextState extends State<_AgreementText> {
  late final _terms = TapGestureRecognizer()..onTap = () => context.push('/terms');
  late final _privacy = TapGestureRecognizer()..onTap = () => context.push('/privacy');

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final link = TextStyle(
      color: nx.ink,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
      decorationColor: nx.ink.withValues(alpha: 0.35),
    );
    return SizedBox(
      width: double.infinity,
      child: Text.rich(
        TextSpan(style: TextStyle(fontSize: 12, height: 1.5, color: nx.muted), children: [
          const TextSpan(text: 'By creating an account you agree to the '),
          TextSpan(text: 'Terms', style: link, recognizer: _terms, mouseCursor: SystemMouseCursors.click),
          const TextSpan(text: ' and '),
          TextSpan(text: 'Privacy Policy', style: link, recognizer: _privacy, mouseCursor: SystemMouseCursors.click),
          const TextSpan(text: '.'),
        ]),
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner(this.message);
  final String? message;
  @override
  Widget build(BuildContext context) => AnimatedSize(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutBack,
        child: message == null
            ? const SizedBox(width: double.infinity)
            : Shake(
                trigger: message,
                child: Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: context.nx.danger.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(children: [
                  Icon(Icons.error_outline_rounded, size: 18, color: context.nx.danger),
                  const SizedBox(width: 8),
                  Expanded(child: Text(message!, style: TextStyle(color: context.nx.danger, fontSize: 13))),
                ]),
              ),
              ),
      );
}

class LoginForm extends ConsumerStatefulWidget {
  const LoginForm({super.key, this.dense = false});
  final bool dense;
  @override
  ConsumerState<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends ConsumerState<LoginForm> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).signIn(_email.text, _password.text);
    } on VerificationRequired catch (v) {
      if (mounted) context.go('/verify?email=${Uri.encodeComponent(v.email)}');
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _useDemo() {
    if (_loading) return;
    _email.text = kDemoEmail;
    _password.text = kDemoPassword;
    _submit();
  }

  @override
  Widget build(BuildContext context) {
    final gap = SizedBox(height: widget.dense ? 10 : 14);
    final nx = context.nx;
    return Form(
      key: _form,
      child: AutofillGroup(
        child: Column(mainAxisSize: MainAxisSize.min, children: _stagger([
          _ErrorBanner(_error),
          PillField(
            controller: _email,
            hint: 'Email',
            icon: Icons.mail_outline_rounded,
            validator: Validators.email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.next,
            dense: widget.dense,
          ),
          gap,
          PillField(
            controller: _password,
            hint: 'Password',
            icon: Icons.lock_outline_rounded,
            validator: Validators.loginPassword,
            obscure: true,
            autofillHints: const [AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            dense: widget.dense,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => showLiquidDialog<void>(context: context, builder: (_) => ForgotPasswordDialog(initialEmail: _email.text)),
              child: const Text('Forgot password?', style: TextStyle(fontWeight: FontWeight.w500)),
            ),
          ),
          LoadingButton(label: 'Log In', loading: _loading, onPressed: _submit, height: widget.dense ? 46 : 50),
          SizedBox(height: widget.dense ? 10 : 12),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(widget.dense ? 10 : 12),
            decoration: BoxDecoration(
              color: NxColors.indigo.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: NxColors.indigo.withValues(alpha: 0.22)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.bolt_rounded, size: 15, color: NxColors.indigo),
                const SizedBox(width: 6),
                Text('Demo credentials', style: TextStyle(fontSize: widget.dense ? 12 : 12.5, fontWeight: FontWeight.w700, color: nx.ink)),
              ]),
              const SizedBox(height: 4),
              SelectableText(
                'Email: $kDemoEmail\nPassword: $kDemoPassword',
                style: TextStyle(fontSize: widget.dense ? 11.5 : 12, height: 1.35, color: nx.muted),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: widget.dense ? 34 : 38,
                child: OutlinedButton(
                  onPressed: _loading ? null : _useDemo,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: NxColors.indigo.withValues(alpha: 0.35)),
                    foregroundColor: NxColors.indigo,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: Text('Use demo credentials', style: TextStyle(fontSize: widget.dense ? 12 : 13, fontWeight: FontWeight.w600)),
                ),
              ),
            ]),
          ),
          const OrDivider(),
          SocialAuthButtons(dense: widget.dense, onError: (m) => setState(() => _error = m)),
        ])),
      ),
    );
  }
}

class RegisterForm extends ConsumerStatefulWidget {
  const RegisterForm({super.key, this.dense = false});
  final bool dense;
  @override
  ConsumerState<RegisterForm> createState() => _RegisterFormState();
}

class _RegisterFormState extends ConsumerState<RegisterForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _email, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).register(_name.text, _email.text, _password.text);
    } on VerificationRequired catch (v) {
      if (mounted) context.go('/verify?email=${Uri.encodeComponent(v.email)}');
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gap = SizedBox(height: widget.dense ? 10 : 14);
    return Form(
      key: _form,
      child: AutofillGroup(
        child: Column(mainAxisSize: MainAxisSize.min, children: _stagger([
          _ErrorBanner(_error),
          PillField(
            controller: _name,
            hint: 'Full name',
            icon: Icons.person_outline_rounded,
            validator: Validators.name,
            autofillHints: const [AutofillHints.name],
            textInputAction: TextInputAction.next,
            dense: widget.dense,
          ),
          gap,
          PillField(
            controller: _email,
            hint: 'Email',
            icon: Icons.mail_outline_rounded,
            validator: Validators.email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.next,
            dense: widget.dense,
          ),
          gap,
          PillField(
            controller: _password,
            hint: 'Password',
            icon: Icons.lock_outline_rounded,
            validator: Validators.newPassword,
            obscure: true,
            autofillHints: const [AutofillHints.newPassword],
            textInputAction: TextInputAction.next,
            dense: widget.dense,
          ),
          gap,
          PillField(
            controller: _confirm,
            hint: 'Confirm password',
            icon: Icons.lock_reset_rounded,
            validator: (v) => v != _password.text ? 'Passwords don’t match' : null,
            obscure: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            dense: widget.dense,
          ),
          SizedBox(height: widget.dense ? 14 : 18),
          LoadingButton(label: 'Create Account', loading: _loading, onPressed: _submit, height: widget.dense ? 46 : 50),
          const OrDivider(),
          SocialAuthButtons(dense: widget.dense, onError: (m) => setState(() => _error = m)),
          SizedBox(height: widget.dense ? 12 : 16),
          const _AgreementText(),
        ])),
      ),
    );
  }
}

class ForgotPasswordDialog extends ConsumerStatefulWidget {
  const ForgotPasswordDialog({super.key, this.initialEmail = ''});
  final String initialEmail;
  @override
  ConsumerState<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends ConsumerState<ForgotPasswordDialog> {
  late final _email = TextEditingController(text: widget.initialEmail);
  final _form = GlobalKey<FormState>();
  bool _loading = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).requestPasswordReset(_email.text);
      setState(() => _sent = true);
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_sent ? 'Check your inbox' : 'Reset your password'),
      content: SizedBox(
        width: 380,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: _sent
              ? Text('If an account exists for ${_email.text.trim()}, a reset link is on its way. It expires in one hour.',
                  key: const ValueKey('sent'))
              : Form(
                  key: _form,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Enter your account email and we’ll send you a link to choose a new password.'),
                    const SizedBox(height: 16),
                    PillField(
                      controller: _email,
                      hint: 'Email',
                      icon: Icons.mail_outline_rounded,
                      validator: Validators.email,
                      keyboardType: TextInputType.emailAddress,
                      onSubmitted: (_) => _send(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!, style: TextStyle(color: context.nx.danger, fontSize: 13)),
                    ],
                  ]),
                ),
        ),
      ),
      actions: _sent
          ? [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Back to log in'))]
          : [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(
                onPressed: _loading ? null : _send,
                child: _loading
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Send reset link'),
              ),
            ],
    );
  }
}
