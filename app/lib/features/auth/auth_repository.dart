import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/demo_mode.dart';

@immutable
class AuthUser {
  const AuthUser({required this.id, required this.name, required this.email, this.image});
  final String id;
  final String name;
  final String email;
  final String? image;

  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? '',
        email: j['email'] as String,
        image: j['image'] as String?,
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'email': email, 'image': image};

  String get displayName => name.trim().isEmpty ? email.split('@').first : name.trim();
  String get firstName => displayName.split(RegExp(r'\s+')).first;
  String get initial => displayName.characters.first.toUpperCase();
  AuthUser copyWith({String? name}) => AuthUser(id: id, name: name ?? this.name, email: email, image: image);
}

class AuthCancelled implements Exception {}

/// Email + password accounts must confirm a 6-digit code sent to their inbox before signing in.
class VerificationRequired implements Exception {
  VerificationRequired(this.email);
  final String email;
}

/// Talks to Better Auth on the Worker. The bearer plugin returns the session token in
/// the `set-auth-token` header; the app stores it in secure storage.
class AuthRepository {
  AuthRepository(this._api);
  final ApiClient _api;

  GoogleSignIn get _google => GoogleSignIn(
        scopes: const ['email', 'profile'],
        clientId: !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && AppConfig.googleIosClientId.isNotEmpty
            ? AppConfig.googleIosClientId
            : null,
        serverClientId: kIsWeb || AppConfig.googleServerClientId.isEmpty ? null : AppConfig.googleServerClientId,
      );

  static const _cachedUserKey = 'cached_user_v1';

  /// The last signed-in user, so the app (and its on-device model) opens without a network.
  /// The server still checks the session on every request; a 401 signs the user out.
  Future<void> _cacheUser(AuthUser? u) async {
    final prefs = await SharedPreferences.getInstance();
    if (u == null) {
      await prefs.remove(_cachedUserKey);
    } else {
      await prefs.setString(_cachedUserKey, jsonEncode(u.toJson()));
    }
  }

  Future<AuthUser?> _cachedUser() async {
    final raw = (await SharedPreferences.getInstance()).getString(_cachedUserKey);
    if (raw == null) return null;
    try {
      return AuthUser.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return null;
    }
  }

  Future<AuthUser?> restore() async {
    final t = await _api.token();
    if (t == null) return null;
    if (t == kDemoToken) {
      final user = AuthUser.fromJson(DemoBackend.instance.userMap);
      await _cacheUser(user);
      return user;
    }
    try {
      final data = await _api.get('/api/auth/get-session');
      if (data is Map && data['user'] is Map) {
        final user = AuthUser.fromJson(Map<String, dynamic>.from(data['user'] as Map));
        await _cacheUser(user);
        return user;
      }
      await _api.setToken(null);
      await _cacheUser(null);
      return null;
    } on ApiException catch (e) {
      if (e.isNetwork) {
        // Offline: keep the user signed in with the cached profile.
        final cached = await _cachedUser();
        if (cached != null) return cached;
        rethrow;
      }
      await _api.setToken(null);
      await _cacheUser(null);
      return null;
    }
  }

  Future<AuthUser> _complete(dynamic data, Map<String, String> headers) async {
    final token = headers['set-auth-token'] ?? (data is Map ? data['token'] as String? : null);
    if (token == null) throw ApiException(500, 'Sign-in worked, but no session came back. Try again.');
    await _api.setToken(token);
    if (data is Map && data['user'] is Map) {
      final user = AuthUser.fromJson(Map<String, dynamic>.from(data['user'] as Map));
      await _cacheUser(user);
      return user;
    }
    final user = await restore();
    if (user == null) throw ApiException(500, 'Couldn’t load your account. Try again.');
    return user;
  }

  Future<AuthUser> signInWithEmail(String email, String password) async {
    if (isDemoCredentials(email, password)) {
      DemoBackend.instance.reset();
      await _api.setToken(kDemoToken);
      final user = AuthUser.fromJson(DemoBackend.instance.userMap);
      await _cacheUser(user);
      return user;
    }
    try {
      final (data, headers) = await _api.requestWithHeaders('POST', '/api/auth/sign-in/email',
          body: {'email': email.trim(), 'password': password});
      return await _complete(data, headers);
    } on ApiException catch (e) {
      // The server has just emailed a fresh code; continue on the verification screen.
      if (e.code == 'EMAIL_NOT_VERIFIED') throw VerificationRequired(email.trim().toLowerCase());
      rethrow;
    }
  }

  /// Creates the account. No session yet: the server emails a code, confirmed with [verifyEmail].
  Future<AuthUser> register(String name, String email, String password) async {
    final (data, headers) = await _api.requestWithHeaders('POST', '/api/auth/sign-up/email',
        body: {'name': name.trim(), 'email': email.trim(), 'password': password});
    final token = headers['set-auth-token'] ?? (data is Map ? data['token'] as String? : null);
    if (token == null) throw VerificationRequired(email.trim().toLowerCase());
    return _complete(data, headers);
  }

  /// Confirms the emailed code; the server signs the user in and sends the welcome email.
  Future<AuthUser> verifyEmail(String email, String code) async {
    final (data, headers) = await _api.requestWithHeaders('POST', '/api/auth/email-otp/verify-email', body: {'email': email, 'otp': code});
    return _complete(data, headers);
  }

  Future<void> resendCode(String email) => _api.post('/api/auth/email-otp/send-verification-otp', {'email': email, 'type': 'email-verification'});

  Future<AuthUser> signInWithGoogle() async {
    final GoogleSignInAccount? account;
    try {
      account = await _google.signIn();
    } catch (_) {
      throw ApiException(0, 'Google sign-in couldn’t start. Check the Google configuration on this device.');
    }
    if (account == null) throw AuthCancelled();
    final auth = await account.authentication;
    final idToken = auth.idToken;
    if (idToken == null) {
      throw ApiException(0, 'Google didn’t return an ID token. Set GOOGLE_SERVER_CLIENT_ID to your Web client ID.');
    }
    final (data, headers) = await _api.requestWithHeaders('POST', '/api/auth/sign-in/social', body: {
      'provider': 'google',
      'idToken': {'token': idToken, if (auth.accessToken != null) 'accessToken': auth.accessToken},
    });
    return _complete(data, headers);
  }

  /// GitHub has no native SDK flow: open the backend's OAuth bridge in a browser tab, get a
  /// one-time code back on rabbitai://auth, and redeem it with the PKCE verifier.
  Future<AuthUser> signInWithGithub() async {
    final mobile = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
    if (!mobile) throw ApiException(0, 'GitHub sign-in is available in the Android and iOS apps.');

    final rnd = Random.secure();
    final verifier = base64Url.encode(List<int>.generate(48, (_) => rnd.nextInt(256))).replaceAll('=', '');
    final challenge = base64Url.encode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');

    final String result;
    try {
      result = await FlutterWebAuth2.authenticate(
        url: _api.uri('/auth/mobile/github', {'challenge': challenge}).toString(),
        callbackUrlScheme: 'rabbitai',
      );
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED') throw AuthCancelled();
      throw ApiException(0, 'GitHub sign-in couldn’t start. Try again.');
    }

    final params = Uri.parse(result).queryParameters;
    final error = params['error'];
    if (error != null) {
      throw ApiException(0, switch (error) {
        'not_configured' => 'GitHub sign-in isn’t set up on the server yet.',
        'access_denied' => 'GitHub sign-in was cancelled.',
        'email_not_found' => 'Your GitHub account has no verified email. Add one on GitHub and try again.',
        _ => 'GitHub sign-in didn’t finish. Try again.',
      });
    }
    final code = params['code'];
    if (code == null || code.isEmpty) throw ApiException(0, 'GitHub sign-in didn’t finish. Try again.');

    final data = await _api.post('/auth/mobile/exchange', {'code': code, 'verifier': verifier});
    final token = data is Map ? data['token'] as String? : null;
    if (token == null) throw ApiException(500, 'Sign-in worked, but no session came back. Try again.');
    await _api.setToken(token);
    final user = await restore();
    if (user == null) throw ApiException(500, 'Couldn’t load your account. Try again.');
    return user;
  }

  Future<void> requestPasswordReset(String email) async {
    await _api.post('/api/auth/request-password-reset', {
      'email': email.trim(),
      'redirectTo': '${AppConfig.apiBaseUrl}/reset-password',
    });
  }

  Future<void> signOut() async {
    final demo = await _api.isDemo;
    if (demo) {
      DemoBackend.instance.reset();
    } else {
      try {
        await _api.post('/api/auth/sign-out');
      } catch (_) {/* local sign-out still proceeds */}
    }
    await _api.setToken(null);
    await _cacheUser(null);
    try {
      await _google.signOut();
    } catch (_) {}
  }

  Future<void> deleteAccount() async {
    if (await _api.isDemo) {
      DemoBackend.instance.reset();
    } else {
      await _api.delete('/v1/account');
    }
    await _api.setToken(null);
    await _cacheUser(null);
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(ref.read(apiProvider)));

class AuthController extends AsyncNotifier<AuthUser?> {
  StreamSubscription<void>? _sub;
  AuthRepository get _repo => ref.read(authRepositoryProvider);

  @override
  Future<AuthUser?> build() async {
    _sub ??= ref.read(apiProvider).onUnauthorized.listen((_) async {
      if (state.valueOrNull != null) {
        await ref.read(apiProvider).setToken(null);
        await (await SharedPreferences.getInstance()).remove(AuthRepository._cachedUserKey);
        state = const AsyncData(null);
      }
    });
    ref.onDispose(() => _sub?.cancel());
    return _repo.restore();
  }

  Future<void> retry() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_repo.restore);
  }

  Future<void> signIn(String email, String password) async => state = AsyncData(await _repo.signInWithEmail(email, password));
  Future<void> register(String name, String email, String password) async =>
      state = AsyncData(await _repo.register(name, email, password));
  Future<void> google() async => state = AsyncData(await _repo.signInWithGoogle());
  Future<void> github() async => state = AsyncData(await _repo.signInWithGithub());
  Future<void> verifyEmail(String email, String code) async => state = AsyncData(await _repo.verifyEmail(email, code));

  Future<void> signOut() async {
    await _repo.signOut();
    state = const AsyncData(null);
  }

  Future<void> deleteAccount() async {
    await _repo.deleteAccount();
    state = const AsyncData(null);
  }

  void updateName(String name) {
    final u = state.valueOrNull;
    if (u != null) state = AsyncData(u.copyWith(name: name));
  }
}

final authControllerProvider = AsyncNotifierProvider<AuthController, AuthUser?>(AuthController.new);
