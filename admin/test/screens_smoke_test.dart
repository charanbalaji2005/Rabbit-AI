import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rabbit_admin/core/api.dart';
import 'package:rabbit_admin/core/session.dart';
import 'package:rabbit_admin/main.dart';

final _days = [for (var i = 0; i < 30; i++) {'day': '2026-11-${(i + 1).toString().padLeft(2, '0')}', 'count': i * 3 % 17, 'errors': i % 4}];
const _admin = {'id': 'u1', 'name': 'Owner Person', 'email': 'owner@example.com', 'role': 'owner'};
const _user = {
  'id': 'u1', 'name': 'Owner Person', 'email': 'owner@example.com', 'emailVerified': true, 'role': 'owner', 'banned': false, 'banReason': null,
  'createdAt': '2026-11-01T10:00:00Z', 'lastActiveAt': '2026-11-28T10:00:00Z', 'agents': 2, 'conversations': 5, 'messages': 40,
};
const _ts = '2026-11-01T00:00:00Z';

Object? _respond(String path) => switch (path) {
      '/admin/api/auth/verify' => {'token': 'adm_t', 'expiresAt': '2026-12-01T00:00:00Z', 'admin': _admin},
      '/admin/api/auth/me' => {'admin': _admin, 'session': {'id': 's1', 'createdAt': _ts, 'expiresAt': '2026-11-29T12:00:00Z', 'elevatedUntil': null, 'ip': '1.2.3.4'}},
      '/admin/api/auth/logout' => {'ok': true},
      '/admin/api/auth/sessions' => {
          'sessions': [
            {'id': 's1', 'ip': '1.2.3.4', 'userAgent': 'Chrome', 'createdAt': _ts, 'lastSeenAt': _ts, 'expiresAt': '2026-11-29T12:00:00Z', 'current': true},
            {'id': 's2', 'ip': '5.6.7.8', 'userAgent': 'Firefox', 'createdAt': _ts, 'lastSeenAt': _ts, 'expiresAt': '2026-11-29T12:00:00Z', 'current': false},
          ]
        },
      '/admin/api/stats' => {
          'totals': {
            'users': 12, 'users7d': 3, 'users30d': 9, 'bannedUsers': 1, 'admins': 1, 'conversations': 40, 'messages': 900, 'messages24h': 33, 'agents': 7,
            'knowledgeSources': 4, 'memories': 20, 'apiKeysActive': 2, 'finetuneJobs': 1, 'resumeGrades': 3, 'attachments': 8,
          },
          'signups': _days,
          'messages': _days,
          'usage': {
            'byProvider': [{'provider': 'free', 'count': 50, 'errors': 2, 'avgMs': 800}],
            'byStatus': [{'status': 'ok', 'count': 48}, {'status': 'error', 'count': 2}],
          },
          'freeTier': {'todayMessages': 10, 'todayUsers': 3, 'dailyLimit': 50},
          'topUsers': [{'id': 'u1', 'name': 'Owner Person', 'email': 'owner@example.com', 'messages': 40}],
        },
      '/admin/api/users' => {'users': [_user], 'total': 1, 'page': 1, 'pageSize': 25},
      '/admin/api/users/u1' => {
          'user': _user,
          'profile': {'country': 'IN', 'website': null, 'linkedin': null, 'languages': ['en'], 'memoryEnabled': true, 'chatLockEnabled': false},
          'providerKeys': [{'provider': 'openai', 'keyHint': 'abcd', 'enabled': true, 'createdAt': _ts}],
          'sessions': [{'id': 'x', 'ipAddress': '1.1.1.1', 'userAgent': 'Dart/3', 'createdAt': _ts, 'expiresAt': '2026-12-02T00:00:00Z'}],
          'accounts': [{'providerId': 'google', 'createdAt': _ts}],
          'usage': {'last30d': 30, 'byProvider': [{'provider': 'free', 'count': 30}]},
          'freeToday': 4,
        },
      '/admin/api/agents' => {
          'agents': [
            {
              'id': 'a1', 'name': 'Helper', 'description': 'Answers questions', 'provider': 'free', 'model': 'llama-3.3-70b', 'ownerId': 'u1', 'ownerEmail': 'owner@example.com',
              'learningEnabled': true, 'createdAt': _ts, 'updatedAt': _ts, 'knowledgeSources': 1, 'memories': 2, 'examples': 3, 'apiKeys': 1,
            }
          ],
          'total': 1, 'page': 1, 'pageSize': 25,
        },
      '/admin/api/api-keys' => {
          'keys': [
            {'id': 'k1', 'name': 'prod', 'keyPrefix': 'rbt_ab', 'agentId': 'a1', 'agentName': 'Helper', 'ownerEmail': 'owner@example.com', 'scopes': ['chat'], 'requestCount': 9, 'lastUsedAt': null, 'expiresAt': null, 'revokedAt': null, 'createdAt': _ts}
          ],
          'total': 1, 'page': 1, 'pageSize': 25,
        },
      '/admin/api/conversations' => {
          'conversations': [
            {'id': 'c1', 'title': 'Hi there', 'ownerEmail': 'owner@example.com', 'provider': 'free', 'model': 'llama', 'messageCount': 4, 'shared': true, 'locked': true, 'createdAt': _ts, 'updatedAt': _ts}
          ],
          'total': 1, 'page': 1, 'pageSize': 25,
        },
      '/admin/api/finetune-jobs' => {
          'jobs': [
            {'id': 'j1', 'agentName': 'Helper', 'ownerEmail': 'owner@example.com', 'provider': 'openai', 'baseModel': 'gpt-4o-mini', 'status': 'failed', 'fineTunedModel': null, 'error': 'quota', 'exampleCount': 12, 'createdAt': _ts}
          ],
          'total': 1, 'page': 1, 'pageSize': 25,
        },
      '/admin/api/usage' => {
          'days': 30, 'total': 100, 'errors': 5, 'avgMs': 700, 'byDay': _days,
          'byProvider': [{'provider': 'free', 'count': 90, 'errors': 5, 'avgMs': 700}],
          'byModel': [{'provider': 'free', 'model': 'llama', 'count': 90}],
          'bySource': [{'source': 'chat', 'count': 90}],
        },
      '/admin/api/db/overview' => {
          'database': {'name': 'neondb', 'sizeBytes': 12345678, 'version': 'PostgreSQL 17.2 on x86_64'},
          'connections': 3, 'tables': 20,
          'migrations': [{'id': 1, 'hash': 'abcdef1234567890', 'createdAt': 1795870509743}],
        },
      '/admin/api/db/tables' => {
          'tables': [
            {'name': 'user', 'rows': 12, 'totalBytes': 65536, 'indexBytes': 32768},
            {'name': 'messages', 'rows': 900, 'totalBytes': 1048576, 'indexBytes': 100000},
          ]
        },
      '/admin/api/db/tables/user' => {
          'table': 'user',
          'columns': [{'name': 'id', 'type': 'text', 'nullable': false}, {'name': 'email', 'type': 'text', 'nullable': false}, {'name': 'secret', 'type': 'text', 'nullable': true}],
          'rows': [{'id': 'u1', 'email': 'owner@example.com', 'secret': '••• redacted'}],
          'total': 1, 'page': 1, 'pageSize': 50, 'redacted': ['secret'],
        },
      '/admin/api/settings' => {
          'settings': {'maintenanceMode': false, 'maintenanceMessage': '', 'registrationOpen': true, 'freeDailyMessages': null},
          'defaults': {'freeDailyMessages': 50},
        },
      '/admin/api/audit' => {
          'entries': [
            {'id': 'e1', 'adminEmail': 'owner@example.com', 'action': 'auth.login', 'targetType': null, 'targetId': null, 'details': {'method': 'totp'}, 'ip': '1.2.3.4', 'userAgent': 'Chrome', 'createdAt': _ts},
            {'id': 'e2', 'adminEmail': 'owner@example.com', 'action': 'user.ban', 'targetType': 'user', 'targetId': 'u9', 'details': {'reason': 'spam'}, 'ip': '1.2.3.4', 'userAgent': null, 'createdAt': _ts},
          ],
          'total': 2, 'page': 1, 'pageSize': 50,
        },
      '/admin/api/system' => {
          'env': {'appEnv': 'production', 'freeTierGroq': true, 'freeGemini': true, 'serverOpenAI': false, 'workersAI': false, 'email': false, 'googleSignIn': true, 'ipAllowlist': false},
          'version': '1.0.0', 'serverTime': _ts,
        },
      '/admin/api/server-keys' => {
          'autoFailover': true,
          'providers': [
            {
              'provider': 'groq', 'label': 'Groq',
              'envKey': {'configured': true, 'keyHint': 'gsk…ENV1', 'status': 'active', 'cooldownUntil': null, 'lastError': null, 'isActive': false},
              'keys': [
                {'id': 'p1', 'label': 'Backup 1', 'keyHint': 'gsk…a1B2', 'priority': 0, 'enabled': true, 'status': 'active', 'cooldownUntil': null, 'lastError': null, 'lastErrorAt': null, 'lastUsedAt': _ts, 'successCount': 5, 'failureCount': 0, 'createdAt': _ts, 'isActive': true},
              ],
            },
          ],
        },
      _ => null,
    };

Future<void> _visitAll(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final unknown = <String>[];
  final session = AdminSession(AdminApi(
    baseUrl: 'https://api.test',
    client: MockClient((r) async {
      final body = _respond(r.url.path);
      if (body == null) unknown.add(r.url.path);
      return http.Response(jsonEncode(body ?? {}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }),
  ));
  await tester.pumpWidget(ProviderScope(overrides: [sessionProvider.overrideWithValue(session)], child: AdminApp(session: session, googleFonts: false)));
  await tester.pump();
  await tester.runAsync(() => session.verify('pending', '123456'));
  await tester.pump(const Duration(milliseconds: 500));
  const routes = [
    '/', '/users', '/users/u1', '/agents', '/api-keys', '/conversations', '/finetune', '/usage',
    '/database', '/database/tables/user', '/database/sql', '/server-keys', '/settings', '/audit', '/security', '/system',
  ];
  for (final route in routes) {
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull, reason: route);
    // A screen that failed to load would show the error panel instead of its content.
    expect(find.text('Try again'), findsNothing, reason: route);
  }
  expect(unknown, isEmpty);
  await tester.runAsync(() => session.signOut());
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.text('Sign in'), findsOneWidget);
}

void main() {
  testWidgets('every screen renders on desktop', (tester) => _visitAll(tester, const Size(1400, 1000)));
  testWidgets('every screen renders on a phone', (tester) => _visitAll(tester, const Size(390, 844)));
}
