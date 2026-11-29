import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../../core/api_client.dart';
import 'auth_forms.dart';
import 'auth_repository.dart';

/// "Check your email": the 6-digit code that finishes creating an email + password account.
/// Google accounts never see this screen (Google has already verified the address).
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key, required this.email});
  final String email;
  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  static const _length = 6;
  static const _cooldown = 60;
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;
  int _wait = _cooldown;
  Timer? _timer;

  /// Set when the server reports the code email couldn't be delivered (e.g. email in test mode).
  String? _deliveryProblem;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(_changed);
    _startCooldown();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
    _checkDelivery();
  }

  /// The server sends codes in the background; ask shortly afterwards whether the email went out.
  Future<void> _checkDelivery() async {
    for (final wait in const [Duration(seconds: 3), Duration(seconds: 6)]) {
      await Future<void>.delayed(wait);
      if (!mounted || widget.email.isEmpty) return;
      try {
        final r = await ref.read(apiProvider).get('/email/delivery', query: {'email': widget.email}) as Map;
        if (!mounted) return;
        if (r['status'] == 'failed') {
          setState(() => _deliveryProblem = r['reason'] as String? ?? 'We couldn’t send the code to this address.');
          return;
        }
        if (r['status'] == 'sent') {
          if (_deliveryProblem != null) setState(() => _deliveryProblem = null);
          return;
        }
      } catch (_) {
        return; // older server without this endpoint: nothing to show
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _wait = _cooldown);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _wait = math.max(0, _wait - 1));
      if (_wait == 0) t.cancel();
    });
  }

  void _changed() {
    final digits = _ctl.text.replaceAll(RegExp(r'\D'), '');
    if (digits != _ctl.text) {
      // Pasted "482 913" or similar: keep just the digits.
      final clean = digits.substring(0, math.min(_length, digits.length));
      _ctl.value = TextEditingValue(text: clean, selection: TextSelection.collapsed(offset: clean.length));
      return;
    }
    // Keep the error visible after a wrong code clears the boxes; hide it once typing resumes.
    if (_error != null && digits.isNotEmpty) _error = null;
    setState(() {});
    if (digits.length == _length && !_busy) _verify();
  }

  Future<void> _verify() async {
    final code = _ctl.text;
    if (code.length != _length || widget.email.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    HapticFeedback.lightImpact();
    try {
      await ref.read(authControllerProvider.notifier).verifyEmail(widget.email, code);
      // The router moves signed-in users on to the app; celebrate on the way.
      if (mounted) celebrate(context);
    } catch (e) {
      HapticFeedback.heavyImpact();
      setState(() {
        _error = errorText(e).toLowerCase().contains('otp') || errorText(e).toLowerCase().contains('invalid')
            ? 'That code isn’t right, or it has expired. Check the newest email.'
            : errorText(e);
        _ctl.clear();
      });
      _focus.requestFocus();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    if (_wait > 0) return;
    try {
      await ref.read(authRepositoryProvider).resendCode(widget.email);
      _startCooldown();
      if (mounted) showSnack(context, 'New code sent to ${widget.email}.');
      _checkDelivery();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final code = _ctl.text;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: LiquidIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onPressed: () => context.go('/auth?mode=register')),
                ),
                const SizedBox(height: 12),
                const Reveal(child: Center(child: _MailBadge())),
                const SizedBox(height: 22),
                const Reveal(
                  index: 1,
                  child: ShimmerText('Check your email', textAlign: TextAlign.center, style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -1)),
                ),
                const SizedBox(height: 8),
                Reveal(
                  index: 2,
                  child: Text.rich(
                    TextSpan(children: [
                      const TextSpan(text: 'We sent a 6-digit code to\n'),
                      TextSpan(text: widget.email, style: TextStyle(fontWeight: FontWeight.w700, color: nx.ink)),
                    ]),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, height: 1.5, color: nx.muted),
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  child: _deliveryProblem == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 18),
                          child: Reveal(
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: nx.danger.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: nx.danger.withValues(alpha: 0.3)),
                              ),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Icon(Icons.mark_email_unread_outlined, color: nx.danger, size: 20),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Text('The code email didn’t go out', style: TextStyle(fontWeight: FontWeight.w700, color: nx.danger)),
                                      const SizedBox(height: 2),
                                      Text(_deliveryProblem!, style: TextStyle(fontSize: 13, height: 1.4, color: nx.ink)),
                                    ]),
                                  ),
                                ]),
                                const SizedBox(height: 12),
                                const SocialAuthButtons(dense: true),
                              ]),
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: 26),
                Reveal(
                  index: 3,
                  child: GestureDetector(
                    onTap: () => _focus.requestFocus(),
                    child: Shake(
                      trigger: _error,
                      child: Stack(alignment: Alignment.center, children: [
                        // The real input is invisible; the boxes mirror it (works with paste and SMS/email autofill).
                        Opacity(
                          opacity: 0,
                          child: TextField(
                            controller: _ctl,
                            focusNode: _focus,
                            keyboardType: TextInputType.number,
                            autofillHints: const [AutofillHints.oneTimeCode],
                            maxLength: _length,
                            enabled: !_busy,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            decoration: const InputDecoration(counterText: ''),
                          ),
                        ),
                        IgnorePointer(
                          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            for (var i = 0; i < _length; i++)
                              _CodeCell(
                                digit: i < code.length ? code[i] : null,
                                active: _focus.hasFocus && i == code.length && !_busy,
                                error: _error != null,
                                busy: _busy,
                                index: i,
                              ),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  child: _error == null
                      ? const SizedBox(height: 18)
                      : Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 4),
                          child: Row(children: [
                            Icon(Icons.error_outline_rounded, size: 18, color: nx.danger),
                            const SizedBox(width: 8),
                            Expanded(child: Text(_error!, style: TextStyle(color: nx.danger, fontSize: 13))),
                          ]),
                        ),
                ),
                const SizedBox(height: 8),
                Reveal(
                  index: 4,
                  child: GlowCta(onPressed: code.length == _length ? _verify : null, loading: _busy, label: 'Verify and continue', icon: Icons.verified_rounded, height: 56),
                ),
                const SizedBox(height: 18),
                Reveal(
                  index: 5,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      child: _wait > 0
                          ? Row(key: const ValueKey('wait'), mainAxisSize: MainAxisSize.min, children: [
                              SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(value: 1 - _wait / _cooldown, strokeWidth: 2, color: NxColors.purple, backgroundColor: nx.border),
                              ),
                              const SizedBox(width: 8),
                              Text('Resend code in ${_wait}s', style: TextStyle(color: nx.muted, fontSize: 13.5)),
                            ])
                          : HoverLink('Didn’t get it? Resend code', key: const ValueKey('resend'), onTap: _resend, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Reveal(
                  index: 6,
                  child: Center(
                    child: HoverLink('Use a different email', onTap: () => context.go('/auth?mode=register'), style: TextStyle(fontSize: 13, color: nx.muted)),
                  ),
                ),
                const SizedBox(height: 16),
                Reveal(
                  index: 7,
                  child: Text('Check your spam folder if it hasn’t arrived in a minute. The code expires after 10 minutes.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: nx.faint, height: 1.4)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gradient envelope that floats and pulses gently.
class _MailBadge extends StatefulWidget {
  const _MailBadge();
  @override
  State<_MailBadge> createState() => _MailBadgeState();
}

class _MailBadgeState extends State<_MailBadge> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 3));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final t = math.sin(_c.value * math.pi * 2);
          return Transform.translate(
            offset: Offset(0, -5 * t),
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [NxColors.indigo, NxColors.purple, NxColors.teal]),
                boxShadow: [BoxShadow(color: NxColors.purple.withValues(alpha: 0.3 + 0.12 * t), blurRadius: 30 + 8 * t, offset: const Offset(0, 12))],
              ),
              child: child,
            ),
          );
        },
        child: const Icon(Icons.mark_email_unread_rounded, color: Colors.white, size: 42),
      );
}

/// One digit box: glass when empty, springs in when a digit lands, brand glow on the active box.
class _CodeCell extends StatelessWidget {
  const _CodeCell({required this.digit, required this.active, required this.error, required this.busy, required this.index});
  final String? digit;
  final bool active, error, busy;
  final int index;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final filled = digit != null;
    final border = error ? nx.danger : (active ? NxColors.purple : (filled ? NxColors.indigo.withValues(alpha: 0.5) : nx.border));
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: 48,
      height: 60,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: filled ? NxColors.purple.withValues(alpha: 0.07) : nx.surface.withValues(alpha: 0.6),
        border: Border.all(color: border, width: active || error ? 2 : 1.3),
        boxShadow: active ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.3), blurRadius: 14)] : const [],
      ),
      alignment: Alignment.center,
      child: busy
          ? _Dot(index: index)
          : AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: FadeTransition(opacity: a, child: c)),
              child: filled
                  ? Text(digit!, key: ValueKey('d$digit'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: nx.ink))
                  : active
                      ? const _Caret(key: ValueKey('caret'))
                      : const SizedBox.shrink(key: ValueKey('empty')),
            ),
    );
  }
}

class _Caret extends StatefulWidget {
  const _Caret({super.key});
  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _c, child: Container(width: 2, height: 26, color: NxColors.purple));
}

/// While verifying, the boxes ripple with a travelling dot.
class _Dot extends StatefulWidget {
  const _Dot({required this.index});
  final int index;
  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final v = 0.5 + 0.5 * math.sin((_c.value - widget.index / 6) * math.pi * 2);
          return Transform.scale(scale: 0.6 + 0.6 * v, child: Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle, color: NxColors.purple.withValues(alpha: 0.4 + 0.6 * v))));
        },
      );
}
