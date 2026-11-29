import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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

class GoogleAuthButton extends ConsumerStatefulWidget {
  const GoogleAuthButton({super.key, this.onError});
  final ValueChanged<String?>? onError;
  @override
  ConsumerState<GoogleAuthButton> createState() => _GoogleAuthButtonState();
}

class _GoogleAuthButtonState extends ConsumerState<GoogleAuthButton> {
  bool _loading = false;

  Future<void> _go() async {
    setState(() => _loading = true);
    widget.onError?.call(null);
    try {
      await ref.read(authControllerProvider.notifier).google();
    } on AuthCancelled {
      // User closed the Google sheet: no error.
    } catch (e) {
      widget.onError?.call(errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return SizedBox(
      height: 50,
      width: double.infinity,
      child: OutlinedButton(
        onPressed: _loading ? null : _go,
        style: OutlinedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, side: BorderSide(color: nx.border)),
        child: _loading
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.black))
            : const Row(mainAxisSize: MainAxisSize.min, children: [
                GoogleLogo(size: 20),
                SizedBox(width: 10),
                Text('Continue with Google', style: TextStyle(fontWeight: FontWeight.w600)),
              ]),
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
          const OrDivider(),
          GoogleAuthButton(onError: (m) => setState(() => _error = m)),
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
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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
          GoogleAuthButton(onError: (m) => setState(() => _error = m)),
          const SizedBox(height: 12),
          Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('By creating an account you agree to the ', style: TextStyle(fontSize: 12, color: nx.muted)),
            HoverLink('Terms', underline: true, onTap: () => context.push('/terms'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            Text(' and ', style: TextStyle(fontSize: 12, color: nx.muted)),
            HoverLink('Privacy Policy', underline: true, onTap: () => context.push('/privacy'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            Text('.', style: TextStyle(fontSize: 12, color: nx.muted)),
          ]),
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
