import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';

const _pinKey = 'nexora_chat_lock_pin';
const _storage = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

/// Locked chats are enforced by the server: the PIN buys a 15-minute unlock token.
/// Biometrics (optional) only unlock the PIN stored in the device keychain.
class ChatLock {
  ChatLock(this.api);
  final ApiClient api;

  Future<bool> hasPin() async => ((await api.get('/v1/chat-lock')) as Map)['hasPin'] == true;

  void _take(Map res) {
    api.unlockToken = res['token'] as String?;
    api.unlockExpires = DateTime.tryParse((res['expiresAt'] as String?) ?? '');
  }

  Future<void> unlock(String pin) async => _take(await api.post('/v1/chat-lock/unlock', {'pin': pin}) as Map);
  Future<void> setPin(String pin, {String? current}) async => _take(await api.put('/v1/chat-lock', {'pin': pin, if (current != null) 'currentPin': current}) as Map);
  Future<void> removePin(String pin) async {
    await api.request('DELETE', '/v1/chat-lock', body: {'pin': pin});
    api.clearUnlock();
    await _storage.delete(key: _pinKey);
  }

  Future<bool> biometricsEnabled() async => (await _storage.read(key: _pinKey)) != null;
  Future<void> setBiometrics(String? pin) async => pin == null ? _storage.delete(key: _pinKey) : _storage.write(key: _pinKey, value: pin);

  Future<bool> tryBiometric() async {
    final pin = await _storage.read(key: _pinKey);
    if (pin == null) return false;
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) return false;
      final ok = await auth.authenticate(localizedReason: 'Unlock your locked chats', options: const AuthenticationOptions(stickyAuth: true));
      if (!ok) return false;
      await unlock(pin);
      return true;
    } on PlatformException {
      return false;
    }
  }
}

final chatLockProvider = Provider<ChatLock>((ref) => ChatLock(ref.read(apiProvider)));

/// Makes sure locked chats are unlocked (biometrics first, then PIN). Returns true when unlocked.
Future<bool> ensureUnlocked(BuildContext context, WidgetRef ref) async {
  final lock = ref.read(chatLockProvider);
  if (lock.api.unlocked) return true;
  if (!await lock.hasPin()) return context.mounted && await setupPin(context, ref);
  if (await lock.tryBiometric()) return true;
  if (!context.mounted) return false;
  return (await showLiquidDialog<bool>(context: context, builder: (_) => _PinDialog(mode: _PinMode.unlock, lock: lock))) ?? false;
}

/// First-time PIN setup (asked before the first chat is locked).
Future<bool> setupPin(BuildContext context, WidgetRef ref) async =>
    (await showLiquidDialog<bool>(context: context, builder: (_) => _PinDialog(mode: _PinMode.create, lock: ref.read(chatLockProvider)))) ?? false;

enum _PinMode { create, unlock }

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.mode, required this.lock});
  final _PinMode mode;
  final ChatLock lock;
  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> with SingleTickerProviderStateMixin {
  String _pin = '';
  String? _first;
  String? _error;
  bool _busy = false;
  bool _bio = false;
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  String get _title => widget.mode == _PinMode.unlock ? 'Enter your chat PIN' : (_first == null ? 'Create a chat lock PIN' : 'Confirm your PIN');

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  void _fail(String msg) {
    HapticFeedback.heavyImpact();
    _shake.forward(from: 0);
    setState(() {
      _error = msg;
      _pin = '';
    });
  }

  Future<void> _submit() async {
    if (_pin.length < 4) return;
    if (widget.mode == _PinMode.create) {
      if (_first == null) {
        setState(() {
          _first = _pin;
          _pin = '';
          _error = null;
        });
        return;
      }
      if (_first != _pin) {
        _first = null;
        return _fail('PINs didn’t match. Start again.');
      }
    }
    setState(() => _busy = true);
    try {
      if (widget.mode == _PinMode.create) {
        await widget.lock.setPin(_pin);
      } else {
        await widget.lock.unlock(_pin);
      }
      if (_bio) await widget.lock.setBiometrics(_pin);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _fail(errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _tap(String d) {
    if (_busy || _pin.length >= 8) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    Widget key(String label, {VoidCallback? onTap, IconData? icon}) => Padding(
          padding: const EdgeInsets.all(6),
          child: DepthButton(
            onPressed: onTap ?? () => _tap(label),
            variant: DepthVariant.glass,
            height: 62,
            radius: 31,
            padding: EdgeInsets.zero,
            child: SizedBox(width: 62, child: Center(child: icon != null ? Icon(icon) : Text(label, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w500)))),
          ),
        );
    return Dialog(
      backgroundColor: Colors.transparent,
      child: LiquidGlass(
        radius: 32,
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.lock_rounded, size: 30, color: NxColors.indigo),
          const SizedBox(height: 10),
          AnimatedSwitcher(duration: const Duration(milliseconds: 250), child: Text(_title, key: ValueKey(_title), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          const SizedBox(height: 4),
          Text(widget.mode == _PinMode.create ? '4–8 digits. Locked chats are hidden and need this PIN to open.' : 'Locked chats stay unlocked for 15 minutes.',
              textAlign: TextAlign.center, style: TextStyle(color: nx.muted, fontSize: 13)),
          const SizedBox(height: 18),
          AnimatedBuilder(
            animation: _shake,
            builder: (context, child) => Transform.translate(offset: Offset(10 * math.sin(_shake.value * math.pi * 6) * (1 - _shake.value), 0), child: child),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < (_pin.length < 4 ? 4 : _pin.length); i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: i < _pin.length ? nx.ink : Colors.transparent, border: Border.all(color: nx.ink, width: 1.5)),
                ),
            ]),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            child: _error == null ? const SizedBox(height: 14) : Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: nx.danger, fontSize: 13))),
          ),
          for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']]) Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row) key(d)]),
          Row(mainAxisSize: MainAxisSize.min, children: [
            key('', icon: Icons.backspace_outlined, onTap: () => setState(() => _pin = _pin.isEmpty ? '' : _pin.substring(0, _pin.length - 1))),
            key('0'),
            key('', icon: _busy ? Icons.hourglass_top_rounded : Icons.check_rounded, onTap: _submit),
          ]),
          const SizedBox(height: 6),
          Row(mainAxisSize: MainAxisSize.min, children: [
            LiquidSwitch(value: _bio, onChanged: (v) => setState(() => _bio = v)),
            const SizedBox(width: 10),
            const Text('Use fingerprint / Face ID next time'),
          ]),
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        ]),
      ),
    );
  }
}
