import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/core/theme.dart';
import 'package:nexora_ai/features/auth/auth_forms.dart';
import 'package:nexora_ai/widgets/dot_face.dart';

Widget _wrap(Widget child) => ProviderScope(child: MaterialApp(theme: NxTheme.light(), home: Scaffold(body: Center(child: child))));

void main() {
  testWidgets('Every avatar style renders every mood', (tester) async {
    for (final style in AvatarStyle.values) {
      for (final mood in FaceMood.values) {
        await tester.pumpWidget(_wrap(DotFace(size: 120, mood: mood, style: style)));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('Auth toggle switches modes', (tester) async {
    var mode = AuthMode.login;
    await tester.pumpWidget(_wrap(StatefulBuilder(
      builder: (context, set) => SizedBox(width: 320, child: AuthModeToggle(mode: mode, onChanged: (m) => set(() => mode = m))),
    )));
    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();
    expect(mode, AuthMode.register);
  });

  testWidgets('Login form validates before submitting', (tester) async {
    await tester.pumpWidget(_wrap(const SizedBox(width: 380, child: SingleChildScrollView(child: LoginForm()))));
    await tester.tap(find.text('Log In'));
    await tester.pump();
    expect(find.text('Enter your email'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
  });
}

