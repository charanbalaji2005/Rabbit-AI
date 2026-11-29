import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/core/api_client.dart';
import 'package:nexora_ai/core/router.dart';
import 'package:nexora_ai/core/theme.dart';
import 'package:nexora_ai/features/share/shared_chat_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Signed out (no token); serves one shared chat.
class _FakeApi extends ApiClient {
  _FakeApi() : super(TokenStore());
  @override
  Future<String?> token() async => null;
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    if (path == '/api/share/AbCdEfGhIjKlMnOp') {
      return {
        'title': 'RDJ biography',
        'model': 'gemini-3.8-flash',
        'sharedBy': 'Charan',
        'sharedAt': '2026-11-29T10:00:00Z',
        'messages': [
          {'role': 'user', 'content': 'Tell me about RDJ', 'model': null},
          {'role': 'assistant', 'content': '**Robert Downey Jr.** is an actor.', 'model': 'gemini-3.8-flash'},
        ],
      };
    }
    throw ApiException(404, 'This link isn’t available.');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a shared link opens the chat for signed-out users, and continuing goes to sign-up', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    final container = ProviderContainer(overrides: [apiProvider.overrideWithValue(_FakeApi())]);
    addTearDown(container.dispose);
    final router = container.read(routerProvider);
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      // NxColors without NxTheme: the test sandbox can't download the Manrope font.
      child: MaterialApp.router(theme: ThemeData(extensions: const [NxColors.light]), routerConfig: router),
    ));
    router.go('/s/AbCdEfGhIjKlMnOp'); // as if opened from https://…/s/… or rabbitai://open/s/…
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(SharedChatScreen), findsOneWidget);
    expect(find.text('Tell me about RDJ'), findsOneWidget);
    expect(find.textContaining('Shared by Charan'), findsOneWidget);

    await t.tap(find.text('Sign up to continue this chat'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(router.routerDelegate.currentConfiguration.uri.path, '/auth');
  });

  testWidgets('a revoked link shows a friendly message', (t) async {
    final container = ProviderContainer(overrides: [apiProvider.overrideWithValue(_FakeApi())]);
    addTearDown(container.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: ThemeData(extensions: const [NxColors.light]), home: const SharedChatScreen(token: 'gone-gone-gone-1')),
    ));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('owner may have stopped sharing'), findsOneWidget);
  });
}
