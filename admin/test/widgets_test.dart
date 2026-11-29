import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rabbit_admin/core/api.dart';
import 'package:rabbit_admin/core/session.dart';
import 'package:rabbit_admin/main.dart';
import 'package:rabbit_admin/screens/login_screen.dart';

void main() {
  testWidgets('signed-out app shows the login screen', (tester) async {
    final session = AdminSession(AdminApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 200))));
    await tester.pumpWidget(ProviderScope(overrides: [sessionProvider.overrideWithValue(session)], child: AdminApp(session: session, googleFonts: false)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Admin password'), findsOneWidget);
    expect(find.text('Set up admin access'), findsOneWidget);
  });

  testWidgets('setup screen opens from login', (tester) async {
    final session = AdminSession(AdminApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 200))));
    await tester.pumpWidget(ProviderScope(overrides: [sessionProvider.overrideWithValue(session)], child: AdminApp(session: session, googleFonts: false)));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Set up admin access'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Setup code'), findsOneWidget);
    expect(find.text('New admin password'), findsOneWidget);
  });

  test('admin password rules', () {
    expect(passwordProblem('short', 'a@b.co'), isNotNull);
    expect(passwordProblem('charanbalaji-very-long-1', 'charanbalaji@gmail.com'), contains('email'));
    expect(passwordProblem('Tr0ub4dor&3-horse-staple', 'owner@example.com'), isNull);
    expect(passwordScore('Tr0ub4dor&3-horse-staple'), greaterThanOrEqualTo(3));
  });
}
