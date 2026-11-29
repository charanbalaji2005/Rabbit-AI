import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';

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

  String get displayName => name.trim().isEmpty ? email.split('@').first : name.trim();
  String get firstName => displayName.split(RegExp(r'\s+')).first;
  String get initial => displayName.characters.first.toUpperCase();
  AuthUser copyWith({String? name}) => AuthUser(id: id, name: name ?? this.name, email: email, image: image);
}

class AuthCancelled implements Exception {}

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

  Future<AuthUser?> restore() async {
    if (await _api.token() == null) return null;
    try {
      final data = await _api.get('/api/auth/get-session');
      if (data is Map && data['user'] is Map) return AuthUser.fromJson(Map<String, dynamic>.from(data['user'] as Map));
      await _api.setToken(null);
      return null;
    } on ApiException catch (e) {
      if (e.isNetwork) rethrow;
      await _api.setToken(null);
      return null;
    }
  }

  Future<AuthUser> _complete(dynamic data, Map<String, String> headers) async {
    final token = headers['set-auth-token'] ?? (data is Map ? data['token'] as String? : null);
    if (token == null) throw ApiException(500, 'Sign-in worked, but no session came back. Try again.');
    await _api.setToken(token);
    if (data is Map && data['user'] is Map) return AuthUser.fromJson(Map<String, dynamic>.from(data['user'] as Map));
    final user = await restore();
    if (user == null) throw ApiException(500, 'Couldn’t load your account. Try again.');
    return user;
  }

  Future<AuthUser> signInWithEmail(String email, String password) async {
    final (data, headers) = await _api.requestWithHeaders('POST', '/api/auth/sign-in/email',
        body: {'email': email.trim(), 'password': password});
    return _complete(data, headers);
  }

  Future<AuthUser> register(String name, String email, String password) async {
    final (data, headers) = await _api.requestWithHeaders('POST', '/api/auth/sign-up/email',
        body: {'name': name.trim(), 'email': email.trim(), 'password': password});
    return _complete(data, headers);
  }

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

  Future<void> requestPasswordReset(String email) async {
    await _api.post('/api/auth/request-password-reset', {
      'email': email.trim(),
      'redirectTo': '${AppConfig.apiBaseUrl}/reset-password',
    });
  }

  Future<void> signOut() async {
    try {
      await _api.post('/api/auth/sign-out');
    } catch (_) {/* local sign-out still proceeds */}
    await _api.setToken(null);
    try {
      await _google.signOut();
    } catch (_) {}
  }

  Future<void> deleteAccount() async {
    await _api.delete('/v1/account');
    await _api.setToken(null);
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
