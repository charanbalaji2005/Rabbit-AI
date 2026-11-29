import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rabbit_admin/core/api.dart';
import 'package:rabbit_admin/core/keys.dart';
import 'package:rabbit_admin/core/session.dart';
import 'package:rabbit_admin/core/theme.dart';
import 'package:rabbit_admin/screens/server_keys_screen.dart';

const _ts = '2026-11-29T10:00:00Z';
// Key hints contain "…", so bodies must be sent as UTF-8 (http.Response defaults to Latin-1).
const _json = {'content-type': 'application/json; charset=utf-8'};

Map<String, dynamic> _listing() => {
      'autoFailover': true,
      'providers': [
        {
          'provider': 'groq',
          'label': 'Groq',
          'envKey': {'configured': true, 'keyHint': 'gsk…ENV1', 'status': 'active', 'cooldownUntil': null, 'lastError': null, 'isActive': false},
          'keys': [
            {
              'id': 'k1', 'label': 'Primary', 'keyHint': 'gsk…a1B2', 'priority': 0, 'enabled': true, 'status': 'cooldown',
              'cooldownUntil': DateTime.now().toUtc().add(const Duration(minutes: 5)).toIso8601String(),
              'lastError': '429 rate limit reached', 'lastErrorAt': _ts, 'lastUsedAt': _ts, 'successCount': 40, 'failureCount': 3, 'createdAt': _ts, 'isActive': false,
            },
            {
              'id': 'k2', 'label': 'Backup', 'keyHint': 'gsk…c3D4', 'priority': 1, 'enabled': true, 'status': 'active',
              'cooldownUntil': null, 'lastError': null, 'lastErrorAt': null, 'lastUsedAt': _ts, 'successCount': 12, 'failureCount': 0, 'createdAt': _ts, 'isActive': true,
            },
          ],
        },
        {
          'provider': 'gemini',
          'label': 'Gemini',
          'envKey': {'configured': false, 'keyHint': null, 'status': null, 'cooldownUntil': null, 'lastError': null, 'isActive': false},
          'keys': <Object>[],
        },
      ],
    };

void main() {
  testWidgets('lists pools with live cooldown, serving key and env fallback; Add key posts the right body', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final posts = <String, Object?>{};
    final api = AdminApi(
      baseUrl: 'https://api.test',
      client: MockClient((r) async {
        if (r.method == 'GET' && r.url.path == '/admin/api/server-keys') return http.Response(jsonEncode(_listing()), 200, headers: _json);
        if (r.method == 'POST' && r.url.path == '/admin/api/server-keys') {
          posts['body'] = jsonDecode(r.body);
          return http.Response(jsonEncode({'key': {'id': 'k3'}}), 201, headers: _json);
        }
        return http.Response('{}', 200);
      }),
    )..token = 'adm_t';
    final session = AdminSession(api);
    // Signed in as the owner so owner-only actions are enabled.
    session.admin = const Admin(id: 'u1', name: 'Owner', email: 'o@example.com', role: 'owner');

    await tester.pumpWidget(ProviderScope(
      overrides: [sessionProvider.overrideWithValue(session)],
      child: MaterialApp(
        theme: buildAdminTheme(Brightness.light, googleFonts: false),
        scaffoldMessengerKey: messengerKey,
        home: const Scaffold(body: ServerKeysScreen()),
      ),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Groq'), findsOneWidget);
    expect(find.text('Gemini'), findsOneWidget);
    expect(find.text('Primary'), findsOneWidget);
    expect(find.textContaining('Cooldown 4m'), findsOneWidget); // live countdown to cooldownUntil
    expect(find.text('Serving'), findsOneWidget);
    expect(find.text('Environment key · last fallback'), findsNWidgets(2));
    expect(find.text('Not set'), findsOneWidget);

    // Add a key to Gemini.
    await tester.tap(find.text('Add key').last);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.enterText(find.widgetWithText(TextField, 'Label'), 'Gemini backup');
    await tester.enterText(find.widgetWithText(TextField, 'API key'), 'AIzaSyTESTKEY123456');
    await tester.tap(find.text('Make active now'));
    await tester.pump();
    await tester.tap(find.text('Test and add'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(posts['body'], {'provider': 'gemini', 'label': 'Gemini backup', 'apiKey': 'AIzaSyTESTKEY123456', 'makeActive': true});
    await tester.pump(const Duration(seconds: 25)); // let the auto-refresh timer and snackbars settle
  });
}
