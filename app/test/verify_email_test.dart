import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/core/api_client.dart';
import 'package:nexora_ai/core/theme.dart';
import 'package:nexora_ai/features/auth/auth_repository.dart';
import 'package:nexora_ai/features/auth/verify_email_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mimics the server: sign-up gives no session, sign-in before verifying is refused with
/// EMAIL_NOT_VERIFIED, and only the right code returns a session token.
class _FakeAuthApi extends ApiClient {
  _FakeAuthApi() : super(TokenStore());
  final calls = <String>[];
  String? savedToken;

  @override
  Future<void> setToken(String? value) async => savedToken = value;

  @override
  Future<(dynamic, Map<String, String>)> requestWithHeaders(String method, String path, {Object? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 30)}) async {
    calls.add(path);
    final b = (body as Map?) ?? {};
    switch (path) {
      case '/api/auth/sign-up/email':
        return ({'token': null, 'user': {'id': 'u1', 'name': b['name'], 'email': b['email']}}, <String, String>{});
      case '/api/auth/sign-in/email':
        throw ApiException(403, 'Email not verified', code: 'EMAIL_NOT_VERIFIED');
      case '/api/auth/email-otp/verify-email':
        if (b['otp'] != '482913') throw ApiException(400, 'Invalid OTP');
        return ({'status': true, 'token': 'session-token', 'user': {'id': 'u1', 'name': 'Ada', 'email': b['email']}}, <String, String>{});
    }
    throw ApiException(404, 'unexpected $path');
  }

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    calls.add(path);
    return {'success': true};
  }

  @override
  Future<String?> token() async => savedToken;

  /// What GET /email/delivery reports.
  Map<String, Object?> delivery = {'status': 'sent'};
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    if (path == '/email/delivery') return delivery;
    throw ApiException(404, 'unexpected $path');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('sign-up and unverified sign-in both ask for the email code', () async {
    final repo = AuthRepository(_FakeAuthApi());
    await expectLater(repo.register('Ada', ' Ada@Example.com ', 'correct-horse-9'),
        throwsA(isA<VerificationRequired>().having((v) => v.email, 'email', 'ada@example.com')));
    await expectLater(repo.signInWithEmail('ada@example.com', 'correct-horse-9'), throwsA(isA<VerificationRequired>()));
  });

  test('the right code signs in and stores the session; resend hits the OTP endpoint', () async {
    final api = _FakeAuthApi();
    final repo = AuthRepository(api);
    await expectLater(repo.verifyEmail('ada@example.com', '000000'), throwsA(isA<ApiException>()));
    expect(api.savedToken, isNull);
    final user = await repo.verifyEmail('ada@example.com', '482913');
    expect(user.email, 'ada@example.com');
    expect(api.savedToken, 'session-token');
    await repo.resendCode('ada@example.com');
    expect(api.calls.last, '/api/auth/email-otp/send-verification-otp');
  });

  testWidgets('verify screen: wrong code shows an error, right code signs in automatically', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    final api = _FakeAuthApi();
    final container = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(container.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      // NxColors without NxTheme: the test sandbox can't download the Manrope font.
      child: MaterialApp(theme: ThemeData(extensions: const [NxColors.light]), home: const VerifyEmailScreen(email: 'ada@example.com')),
    ));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('ada@example.com', findRichText: true), findsOneWidget);
    expect(find.textContaining('Resend code in'), findsOneWidget);

    await t.enterText(find.byType(TextField), '000000');
    await t.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('isn’t right'), findsOneWidget);

    await t.enterText(find.byType(TextField), '482 913'); // pasted with a space
    await t.pump(const Duration(milliseconds: 600));
    expect(container.read(authControllerProvider).valueOrNull?.email, 'ada@example.com');
    expect(api.savedToken, 'session-token');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('explains when the code email could not be delivered', (t) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    final api = _FakeAuthApi()..delivery = {'status': 'failed', 'reason': 'Rabbit AI can’t email this address yet: email sending is still in test mode.'};
    final container = ProviderContainer(overrides: [apiProvider.overrideWithValue(api)]);
    addTearDown(container.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: ThemeData(extensions: const [NxColors.light]), home: const VerifyEmailScreen(email: 'cha@srmap.edu.in')),
    ));
    expect(find.text('The code email didn’t go out'), findsNothing);
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('The code email didn’t go out'), findsOneWidget);
    expect(find.textContaining('test mode'), findsOneWidget);
    expect(find.text('Google'), findsOneWidget);
    await t.pump(const Duration(seconds: 10));
  });
}
