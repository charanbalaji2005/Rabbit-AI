import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rabbit_admin/core/api.dart';

void main() {
  group('ApiError.parse', () {
    test('reads error and code from JSON', () {
      final e = ApiError.parse(403, '{"error":"Confirm first","code":"elevation_required"}');
      expect(e.status, 403);
      expect(e.message, 'Confirm first');
      expect(e.elevationRequired, isTrue);
      expect(e.ownerRequired, isFalse);
    });

    test('owner_required has a friendly message', () {
      final e = ApiError.parse(403, '{"error":"x","code":"owner_required"}');
      expect(e.ownerRequired, isTrue);
      expect(e.friendly, 'Only the owner can do this.');
    });

    test('falls back to a status message for non-JSON bodies', () {
      expect(ApiError.parse(429, '<html>').message, contains('Too many'));
      expect(ApiError.parse(500, '').message, contains('server'));
    });
  });

  group('AdminApi', () {
    test('sends the bearer token and builds /admin/api URLs with query', () async {
      late http.BaseRequest seen;
      final api = AdminApi(
        baseUrl: 'https://api.test/',
        client: MockClient((r) async {
          seen = r;
          return http.Response('{"ok":true}', 200);
        }),
      )..token = 'adm_123';
      final r = await api.get('/users', query: {'q': 'ann', 'page': 2, 'empty': ''});
      expect(r, {'ok': true});
      expect(seen.url.toString(), 'https://api.test/admin/api/users?q=ann&page=2');
      expect(seen.headers['Authorization'], 'Bearer adm_123');
    });

    test('elevation_required prompts once, then retries the request', () async {
      var calls = 0;
      var prompts = 0;
      final api = AdminApi(
        baseUrl: 'https://api.test',
        client: MockClient((r) async {
          calls++;
          if (calls == 1) return http.Response(jsonEncode({'error': 'Step up', 'code': 'elevation_required'}), 403);
          return http.Response('{"ok":true}', 200);
        }),
      )
        ..token = 't'
        ..onElevationRequired = () async {
          prompts++;
          return true;
        };
      final r = await api.post('/users/u1/delete', {'confirmEmail': 'a@b.c'});
      expect(r, {'ok': true});
      expect(calls, 2);
      expect(prompts, 1);
    });

    test('cancelled elevation surfaces the 403', () async {
      final api = AdminApi(
        baseUrl: 'https://api.test',
        client: MockClient((r) async => http.Response(jsonEncode({'error': 'Step up', 'code': 'elevation_required'}), 403)),
      )
        ..token = 't'
        ..onElevationRequired = () async => false;
      await expectLater(api.post('/settings'), throwsA(isA<ApiError>().having((e) => e.elevationRequired, 'elevationRequired', true)));
    });

    test('401 clears the in-memory token and notifies', () async {
      var notified = false;
      final api = AdminApi(baseUrl: 'https://api.test', client: MockClient((r) async => http.Response('{"error":"expired"}', 401)))
        ..token = 't'
        ..onUnauthorized = () => notified = true;
      await expectLater(api.get('/stats'), throwsA(isA<ApiError>()));
      expect(api.token, isNull);
      expect(notified, isTrue);
    });

    test('401 on the login route does not sign out', () async {
      var notified = false;
      final api = AdminApi(baseUrl: 'https://api.test', client: MockClient((r) async => http.Response('{"error":"Invalid email or password."}', 401)))..onUnauthorized = () => notified = true;
      await expectLater(api.post('/auth/login', {'email': 'a', 'password': 'b'}), throwsA(isA<ApiError>().having((e) => e.message, 'message', 'Invalid email or password.')));
      expect(notified, isFalse);
    });
  });
}
