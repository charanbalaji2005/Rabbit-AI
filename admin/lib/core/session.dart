import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config.dart';

class Admin {
  const Admin({required this.id, required this.name, required this.email, required this.role});
  final String id, name, email, role;
  bool get isOwner => role == 'owner';

  factory Admin.fromJson(Map<String, dynamic> j) => Admin(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        email: '${j['email'] ?? ''}',
        role: '${j['role'] ?? 'admin'}',
      );
}

/// Result of the password step.
class LoginStep {
  const LoginStep({required this.stage, required this.pendingToken, this.secret, this.otpauthUrl});
  final String stage; // "totp" | "enroll"
  final String pendingToken;
  final String? secret;
  final String? otpauthUrl;
  bool get enroll => stage == 'enroll';
}

/// Holds the signed-in admin. The token is kept only in memory (in [AdminApi]);
/// reloading the app always means signing in again.
class AdminSession extends ChangeNotifier {
  AdminSession(this.api) {
    api.onUnauthorized = () => _clear('Your admin session ended. Sign in again.');
  }

  final AdminApi api;
  Admin? admin;
  String? sessionId;
  DateTime? expiresAt;
  DateTime? elevatedUntil;
  String? ip;

  /// True right after TOTP enrolment while the one-time recovery codes are on screen.
  bool showingRecovery = false;

  void finishRecovery() {
    showingRecovery = false;
    notifyListeners();
  }

  /// Shown on the login screen after an automatic sign-out.
  String? signOutReason;

  /// True during the last minute before the idle sign-out.
  final idleWarning = ValueNotifier<bool>(false);
  Timer? _idleTimer;
  Timer? _warnTimer;
  DateTime? _lastTouch;

  bool get signedIn => api.token != null && admin != null;
  bool get elevated => elevatedUntil != null && elevatedUntil!.isAfter(DateTime.now());

  Future<LoginStep> login(String email, String password) async {
    final j = await api.post('/auth/login', {'email': email.trim(), 'password': password}) as Map<String, dynamic>;
    return LoginStep(
      stage: '${j['stage']}',
      pendingToken: '${j['pendingToken']}',
      secret: j['secret'] as String?,
      otpauthUrl: j['otpauthUrl'] as String?,
    );
  }

  /// First-time admin access: single-use setup code + a new admin password. Always leads to TOTP enrolment.
  Future<LoginStep> setup(String email, String setupCode, String password) async {
    final j = await api.post('/auth/setup', {'email': email.trim(), 'setupCode': setupCode.trim().toUpperCase(), 'password': password}) as Map<String, dynamic>;
    return LoginStep(
      stage: '${j['stage'] ?? 'enroll'}',
      pendingToken: '${j['pendingToken']}',
      secret: j['secret'] as String?,
      otpauthUrl: j['otpauthUrl'] as String?,
    );
  }

  /// Completes sign-in. Returns recovery codes the first time (after enrolment).
  Future<List<String>?> verify(String pendingToken, String code) async {
    final j = await api.post('/auth/verify', {'pendingToken': pendingToken, 'code': code.trim()}) as Map<String, dynamic>;
    api.token = j['token'] as String;
    admin = Admin.fromJson((j['admin'] as Map).cast<String, dynamic>());
    expiresAt = DateTime.tryParse('${j['expiresAt']}');
    signOutReason = null;
    final codes = (j['recoveryCodes'] as List?)?.map((e) => '$e').toList();
    showingRecovery = codes != null && codes.isNotEmpty;
    touch();
    notifyListeners();
    unawaited(refreshMe().catchError((_) {}));
    return codes;
  }

  Future<void> refreshMe() async {
    final j = await api.get('/auth/me') as Map<String, dynamic>;
    admin = Admin.fromJson((j['admin'] as Map).cast<String, dynamic>());
    final s = (j['session'] as Map?)?.cast<String, dynamic>();
    if (s != null) {
      sessionId = '${s['id']}';
      expiresAt = DateTime.tryParse('${s['expiresAt']}');
      elevatedUntil = DateTime.tryParse('${s['elevatedUntil']}');
      ip = s['ip'] as String?;
    }
    notifyListeners();
  }

  Future<void> elevate(String code) async {
    final j = await api.post('/auth/elevate', {'code': code.trim()}) as Map<String, dynamic>;
    elevatedUntil = DateTime.tryParse('${j['elevatedUntil']}');
    notifyListeners();
  }

  Future<void> signOut({String? reason}) async {
    if (api.token != null) {
      try {
        await api.post('/auth/logout');
      } catch (_) {}
    }
    _clear(reason);
  }

  void _clear(String? reason) {
    api.token = null;
    admin = null;
    sessionId = null;
    expiresAt = null;
    elevatedUntil = null;
    showingRecovery = false;
    signOutReason = reason;
    _idleTimer?.cancel();
    _warnTimer?.cancel();
    _lastTouch = null;
    idleWarning.value = false;
    notifyListeners();
  }

  /// Any user input resets the idle timers.
  void touch() {
    if (!signedIn) return;
    // Pointer moves fire constantly; resetting the timers every few seconds is plenty.
    final now = DateTime.now();
    if (!idleWarning.value && _lastTouch != null && now.difference(_lastTouch!) < const Duration(seconds: 5)) return;
    _lastTouch = now;
    if (idleWarning.value) idleWarning.value = false;
    _idleTimer?.cancel();
    _warnTimer?.cancel();
    _warnTimer = Timer(AdminConfig.idleTimeout - AdminConfig.idleWarning, () => idleWarning.value = true);
    _idleTimer = Timer(AdminConfig.idleTimeout, () => signOut(reason: 'Signed out after 15 minutes of inactivity.'));
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _warnTimer?.cancel();
    idleWarning.dispose();
    super.dispose();
  }
}

/// Overridden in main() with the app's single session.
final sessionProvider = Provider<AdminSession>((ref) => throw UnimplementedError('sessionProvider must be overridden'));
final apiProvider = Provider<AdminApi>((ref) => ref.watch(sessionProvider).api);
