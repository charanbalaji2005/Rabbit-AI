import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexora_ai/core/api_client.dart';
import 'package:nexora_ai/core/demo_mode.dart';
import 'package:nexora_ai/core/theme.dart';
import 'package:nexora_ai/features/auth/auth_forms.dart';
import 'package:nexora_ai/features/auth/auth_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemTokenStore extends TokenStore {
  String? _val;
  @override
  Future<String?> read() async => _val;
  @override
  Future<void> write(String token) async => _val = token;
  @override
  Future<void> clear() async => _val = null;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DemoBackend.instance.reset();
  });

  test('demo credentials match and DemoBackend serves core routes and streaming chat', () async {
    expect(isDemoCredentials(kDemoEmail, kDemoPassword), isTrue);
    expect(isDemoCredentials('  DEMO@RABBITAI.APP ', kDemoPassword), isTrue);
    expect(isDemoCredentials(kDemoEmail, 'wrong'), isFalse);

    final store = _MemTokenStore();
    final api = ApiClient(store);
    final auth = AuthRepository(api);

    final user = await auth.signInWithEmail(kDemoEmail, kDemoPassword);
    expect(user.email, kDemoEmail);
    expect(await api.isDemo, isTrue);

    final restored = await auth.restore();
    expect(restored?.email, kDemoEmail);

    final profile = await api.get('/v1/profile') as Map;
    expect((profile['user'] as Map)['email'], kDemoEmail);

    final models = await api.get('/v1/models') as Map;
    expect((models['models'] as List), isNotEmpty);

    final agents = await api.get('/v1/agents') as Map;
    expect((agents['agents'] as List).length, greaterThanOrEqualTo(2));

    final convs = await api.get('/v1/conversations', query: {'archived': 'false'}) as Map;
    expect((convs['conversations'] as List), isNotEmpty);

    final client = http.Client();
    final events = await api.stream('/v1/chat', {'message': 'Hello demo'}, client: client).toList();
    client.close();
    expect(events.first.event, 'meta');
    expect(events.where((e) => e.event == 'delta'), isNotEmpty);
    expect(events.last.event, 'done');

    await auth.signOut();
    expect(await api.token(), isNull);
  });

  testWidgets('LoginForm shows demo credentials and signs in when clicked', (tester) async {
    final store = _MemTokenStore();
    final container = ProviderContainer(
      overrides: [tokenStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: NxTheme.light(),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: SingleChildScrollView(child: LoginForm(dense: true)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.textContaining(kDemoEmail), findsOneWidget);
    expect(find.text('Use demo credentials'), findsOneWidget);

    await tester.ensureVisible(find.text('Use demo credentials'));
    await tester.tap(find.text('Use demo credentials'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final authState = container.read(authControllerProvider);
    expect(authState.valueOrNull?.email, kDemoEmail);
  });
}
