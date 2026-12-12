import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'config.dart';
import 'demo_mode.dart';

class ApiException implements Exception {
  ApiException(this.status, this.message, {this.code});
  final int status;
  final String message;

  /// Machine-readable error code from the server, e.g. EMAIL_NOT_VERIFIED.
  final String? code;
  bool get isNetwork => status == 0;
  @override
  String toString() => message;
}

class SseEvent {
  const SseEvent(this.event, this.data);
  final String event;
  final Map<String, dynamic> data;
}

/// Session token lives in the platform keychain/keystore, never in plain prefs.
class TokenStore {
  static const _key = 'nexora_session_token';
  final _storage = const FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));
  Future<String?> read() => _storage.read(key: _key);
  Future<void> write(String token) => _storage.write(key: _key, value: token);
  Future<void> clear() => _storage.delete(key: _key);
}

class ApiClient {
  ApiClient(this._tokens);
  final TokenStore _tokens;
  final http.Client _http = http.Client();
  final _unauthorized = StreamController<void>.broadcast();
  String? _token;
  bool _tokenLoaded = false;

  /// Short-lived token from the chat-lock PIN; sent so the server opens locked chats.
  String? unlockToken;
  DateTime? unlockExpires;
  bool get unlocked => unlockToken != null && (unlockExpires?.isAfter(DateTime.now()) ?? false);
  void clearUnlock() {
    unlockToken = null;
    unlockExpires = null;
  }

  /// Fires whenever the server rejects the session, so the app can sign out.
  Stream<void> get onUnauthorized => _unauthorized.stream;

  Future<bool> get isDemo async => (await token()) == kDemoToken;

  Future<String?> token() async {
    if (!_tokenLoaded) {
      _token = await _tokens.read();
      _tokenLoaded = true;
    }
    return _token;
  }

  Future<void> setToken(String? value) async {
    _token = value;
    _tokenLoaded = true;
    if (value == null) {
      await _tokens.clear();
    } else {
      await _tokens.write(value);
    }
  }

  Uri uri(String path, [Map<String, String>? query]) {
    final u = Uri.parse('${AppConfig.apiBaseUrl}$path');
    return (query == null || query.isEmpty) ? u : u.replace(queryParameters: query);
  }

  Future<Map<String, String>> _headers({String accept = 'application/json'}) async {
    final t = await token();
    return {
      'Content-Type': 'application/json',
      'Accept': accept,
      if (t != null) 'Authorization': 'Bearer $t',
      if (unlocked) 'x-chat-unlock': unlockToken!,
    };
  }

  Future<(dynamic, Map<String, String>)> requestWithHeaders(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (await isDemo && !path.startsWith('/api/auth/')) {
      final data = await DemoBackend.instance.handle(method, path, body: body, query: query);
      return (data, const <String, String>{});
    }
    final req = http.Request(method, uri(path, query))..headers.addAll(await _headers());
    if (body != null) req.body = jsonEncode(body);
    http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req).timeout(timeout));
    } on TimeoutException {
      throw ApiException(0, 'Rabbit AI took too long to respond. Try again.');
    } catch (_) {
      throw ApiException(0, 'Can’t reach Rabbit AI. Check your connection and try again.');
    }
    return (_decode(res), res.headers);
  }

  Future<dynamic> request(String method, String path, {Object? body, Map<String, String>? query}) async =>
      (await requestWithHeaders(method, path, body: body, query: query)).$1;

  Future<dynamic> get(String path, {Map<String, String>? query}) => request('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body]) => request('POST', path, body: body ?? const {});
  Future<dynamic> put(String path, Object body) => request('PUT', path, body: body);
  Future<dynamic> patch(String path, Object body) => request('PATCH', path, body: body);
  Future<dynamic> delete(String path) => request('DELETE', path);

  /// Multipart upload (knowledge files, resumes). [fields] are extra form fields.
  Future<dynamic> upload(String path, {required String fileName, required List<int> bytes, Map<String, String> fields = const {}}) async {
    if (await isDemo) {
      return DemoBackend.instance.upload(path, fileName: fileName, bytes: bytes, fields: fields);
    }
    final t = await token();
    final req = http.MultipartRequest('POST', uri(path))
      ..headers.addAll({'Accept': 'application/json', if (t != null) 'Authorization': 'Bearer $t'})
      ..fields.addAll(fields)
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
    http.Response res;
    try {
      res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 120)));
    } on TimeoutException {
      throw ApiException(0, 'The upload took too long. Try a smaller file.');
    } catch (_) {
      throw ApiException(0, 'Can’t reach Rabbit AI. Check your connection and try again.');
    }
    return _decode(res);
  }

  /// Multipart upload with progress (0..1). Close [client] to cancel.
  Future<dynamic> uploadWithProgress(
    String path, {
    required String fileName,
    required List<int> bytes,
    required http.Client client,
    void Function(double progress)? onProgress,
  }) async {
    if (await isDemo) {
      return DemoBackend.instance.upload(path, fileName: fileName, bytes: bytes, onProgress: onProgress);
    }
    final t = await token();
    final form = http.MultipartRequest('POST', uri(path))..files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
    final body = form.finalize();
    final req = http.StreamedRequest('POST', uri(path))
      ..headers.addAll(form.headers)
      ..headers.addAll({'Accept': 'application/json', if (t != null) 'Authorization': 'Bearer $t'})
      ..contentLength = form.contentLength;
    final total = form.contentLength;
    var sent = 0;
    body.listen(
      (chunk) {
        for (var i = 0; i < chunk.length; i += 64 * 1024) {
          final part = chunk.sublist(i, i + 64 * 1024 > chunk.length ? chunk.length : i + 64 * 1024);
          sent += part.length;
          req.sink.add(part);
          onProgress?.call(total == 0 ? 1 : sent / total);
        }
      },
      onDone: () => req.sink.close(),
      onError: req.sink.addError,
      cancelOnError: true,
    );
    http.Response res;
    try {
      res = await http.Response.fromStream(await client.send(req).timeout(const Duration(seconds: 180)));
    } on http.ClientException {
      throw ApiException(-1, 'Upload cancelled.');
    } on TimeoutException {
      throw ApiException(0, 'The upload took too long.');
    }
    return _decode(res);
  }

  /// Plain-text GET (e.g. JSONL dataset export).
  Future<String> getText(String path) async {
    if (await isDemo) {
      return (await DemoBackend.instance.handle('GET', path)).toString();
    }
    final res = await _http.get(uri(path), headers: await _headers(accept: '*/*'));
    if (res.statusCode >= 400) _decode(res);
    return utf8.decode(res.bodyBytes);
  }

  dynamic _decode(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    dynamic data;
    try {
      data = text.isEmpty ? null : jsonDecode(text);
    } catch (_) {
      data = text;
    }
    if (res.statusCode == 401) _unauthorized.add(null);
    if (res.statusCode >= 400) {
      String? message;
      String? code;
      if (data is Map) {
        final e = data['error'];
        message = (e is Map ? e['message'] : e)?.toString() ?? data['message']?.toString();
        code = data['code']?.toString();
      }
      throw ApiException(res.statusCode, message ?? 'Request failed (HTTP ${res.statusCode}).', code: code);
    }
    return data;
  }

  /// POSTs and yields server-sent events. Close [client] to cancel the stream.
  /// Note: on Flutter web, package:http buffers responses; use a fetch-based client there for live streaming.
  Stream<SseEvent> stream(String path, Object body, {required http.Client client}) async* {
    if (await isDemo && path == '/v1/chat') {
      yield* DemoBackend.instance.streamChat(
        body is Map ? Map<String, dynamic>.from(body) : const <String, dynamic>{},
        client: client,
      );
      return;
    }
    final req = http.Request('POST', uri(path))
      ..headers.addAll(await _headers(accept: 'text/event-stream'))
      ..body = jsonEncode(body);
    http.StreamedResponse res;
    try {
      res = await client.send(req);
    } on http.ClientException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'Can’t reach Rabbit AI. Check your connection and try again.');
    }
    if (res.statusCode >= 400) {
      _decode(await http.Response.fromStream(res));
    }
    var event = 'message';
    final data = StringBuffer();
    await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          Map<String, dynamic> json;
          try {
            json = jsonDecode(data.toString()) as Map<String, dynamic>;
          } catch (_) {
            json = {'raw': data.toString()};
          }
          yield SseEvent(event, json);
        }
        event = 'message';
        data.clear();
      } else if (line.startsWith(':')) {
        continue;
      } else if (line.startsWith('event:')) {
        event = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        if (data.isNotEmpty) data.write('\n');
        data.write(line.substring(5).trimLeft());
      }
    }
  }
}

final tokenStoreProvider = Provider<TokenStore>((_) => TokenStore());
final apiProvider = Provider<ApiClient>((ref) => ApiClient(ref.read(tokenStoreProvider)));
