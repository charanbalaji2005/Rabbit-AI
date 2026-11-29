import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/keys.dart';
import '../core/session.dart';
import '../core/theme.dart';
import 'ui.dart';

/// Step-up: asks for a fresh authenticator code and elevates the session.
/// Returns true when the session is elevated (so the original request can be retried).
Future<bool> promptElevation(AdminSession session) async {
  final ctx = rootNavKey.currentContext;
  if (ctx == null || !session.signedIn) return false;
  final ok = await showAdminDialog<bool>(ctx, (c) => _ElevateDialog(session: session), dismissible: false);
  return ok ?? false;
}

class _ElevateDialog extends StatefulWidget {
  const _ElevateDialog({required this.session});
  final AdminSession session;
  @override
  State<_ElevateDialog> createState() => _ElevateDialogState();
}

class _ElevateDialogState extends State<_ElevateDialog> {
  final _c = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_c.text.trim().length != 6) {
      setState(() => _error = 'Enter the 6-digit code.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.session.elevate(_c.text);
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      setState(() => _error = e.friendly);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: Container(
          width: 52,
          height: 52,
          decoration: const BoxDecoration(shape: BoxShape.circle, gradient: Brand.gradient),
          child: const Icon(Icons.verified_user_rounded, color: Colors.white),
        ),
        title: const Text('Confirm it’s you'),
        content: SizedBox(
          width: 380,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('This action needs a fresh authenticator code. You won’t be asked again for 10 minutes.', textAlign: TextAlign.center, style: TextStyle(color: context.ac.muted)),
            const SizedBox(height: 16),
            TextField(
              controller: _c,
              autofocus: true,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              style: mono(context, size: 24).copyWith(letterSpacing: 8, fontWeight: FontWeight.w700),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(hintText: '000000', errorText: _error),
              onChanged: (v) {
                if (v.length == 6 && !_busy) _submit();
              },
              onSubmitted: (_) => _submit(),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)) : const Text('Confirm'),
          ),
        ],
      );
}

/// Shown during the last minute before the idle sign-out. Any input (or the button) keeps the session.
class IdleWarningDialog extends StatefulWidget {
  const IdleWarningDialog({super.key, required this.session});
  final AdminSession session;
  @override
  State<IdleWarningDialog> createState() => _IdleWarningDialogState();
}

class _IdleWarningDialogState extends State<IdleWarningDialog> {
  int _left = 60;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    widget.session.idleWarning.addListener(_onChange);
    _t = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _left = (_left - 1).clamp(0, 60)));
  }

  void _onChange() {
    if (!widget.session.idleWarning.value && mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _t?.cancel();
    widget.session.idleWarning.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: const Icon(Icons.timer_outlined, color: Brand.amber, size: 36),
        title: const Text('Still there?'),
        content: Text('For security you’ll be signed out in $_left seconds.', textAlign: TextAlign.center),
        actions: [
          TextButton(onPressed: () => widget.session.signOut(reason: 'You signed out.'), child: const Text('Sign out')),
          FilledButton(
            onPressed: () {
              widget.session.touch();
              Navigator.of(context).maybePop();
            },
            child: const Text('Stay signed in'),
          ),
        ],
      );
}
