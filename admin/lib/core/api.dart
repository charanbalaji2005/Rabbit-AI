import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';

/// An error returned by the admin API (or a network failure, with [status] 0).
class ApiError implements Exception {
  ApiError(this.status, this.message, [this.code]);
  final int status;
  final String message;
  final String? code;

  bool get isNetwork => status == 0;
  bool get elevationRequired => status == 403 && code == 'elevation_required';
  bool get ownerRequired => status == 403 && code == 'owner_required';

  /// Message suitable for a snackbar.
  String get friendly {
    if (ownerRequired) return 'Only the owner can do this.';
    if (elevationRequired) return 'Confirm with your authenticator code to continue.';
    return message;
  }

  /// Parses an error response body. Pure, so it can be unit tested.
  static ApiError parse(int status, String body) {
    String? message;
    String? code;
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        message = j['error']?.toString();
        code = j['code']?.toString();
      }
    } catch (_) {}
    message ??= switch (status) {
      401 => 'Your admin session has ended. Sign in again.',
      403 => 'You don’t have access to this.',
      404 => 'Not found.',
      429 => 'Too many attempts. Wait a few minutes and try again.',
      >= 500 => 'The server had a problem. Try again shortly.',
      _ => 'Request failed ($status).',
    };
    return ApiError(status, message, code);
  }

  @override
  String toString() => message;
}

/// Asks the admin for a TOTP code and elevates the session. Returns true when elevated.
typedef ElevationPrompt = Future<bool> Function();

/// Thin JSON client for `/admin/api`. The bearer token lives only in memory.
class AdminApi {
  AdminApi({http.Client? client, String? baseUrl})
      : _http = client ?? http.Client(),
        baseUrl = baseUrl ?? AdminConfig.apiBaseUrl;

  final http.Client _http;
  final String baseUrl;

  /// In-memory admin token. Never written to disk.
  String? token;

  /// Called when the server rejects the token (401).
  void Function()? onUnauthorized;

  /// Called on `403 elevation_required`; when it returns true the request is retried once.
  ElevationPrompt? onElevationRequired;

  Future<dynamic> get(String path, {Map<String, Object?>? query}) => send('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) => send('POST', path, body: body ?? const {});
  Future<dynamic> put(String path, Object? body) => send('PUT', path, body: body);
  Future<dynamic> patch(String path, Object? body) => send('PATCH', path, body: body);
  Future<dynamic> delete(String path) => send('DELETE', path);

  Uri uri(String path, [Map<String, Object?>? query]) {
    final q = <String, String>{
      for (final e in (query ?? const {}).entries)
        if (e.value != null && e.value.toString().isNotEmpty) e.key: e.value.toString(),
    };
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return Uri.parse('$base/admin/api$path').replace(queryParameters: q.isEmpty ? null : q);
  }

  Future<dynamic> send(String method, String path, {Object? body, Map<String, Object?>? query, bool retried = false}) async {
    final req = http.Request(method, uri(path, query));
    req.headers['Accept'] = 'application/json';
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 40)));
    } on TimeoutException {
      throw ApiError(0, 'The server took too long to respond.');
    } catch (_) {
      throw ApiError(0, 'Can’t reach the server. Check your connection and the API URL.');
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.isEmpty) return <String, dynamic>{};
      try {
        return jsonDecode(res.body);
      } catch (_) {
        throw ApiError(res.statusCode, 'The server sent an unexpected response.');
      }
    }

    final err = ApiError.parse(res.statusCode, res.body);
    final isAuthRoute = path.startsWith('/auth/login') || path.startsWith('/auth/verify') || path.startsWith('/auth/setup');
    if (err.status == 401 && !isAuthRoute) {
      token = null;
      onUnauthorized?.call();
      throw err;
    }
    if (err.elevationRequired && !retried && onElevationRequired != null) {
      if (await onElevationRequired!()) {
        return send(method, path, body: body, query: query, retried: true);
      }
    }
    throw err;
  }
}
