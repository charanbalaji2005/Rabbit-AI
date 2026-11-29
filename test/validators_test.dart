import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/features/auth/validators.dart';

void main() {
  group('Validators', () {
    test('email', () {
      expect(Validators.email(''), isNotNull);
      expect(Validators.email('not-an-email'), isNotNull);
      expect(Validators.email('ana@example.com'), isNull);
    });
    test('new password needs length, a letter and a number', () {
      expect(Validators.newPassword('short1'), isNotNull);
      expect(Validators.newPassword('longpassword'), isNotNull);
      expect(Validators.newPassword('12345678'), isNotNull);
      expect(Validators.newPassword('agents2026'), isNull);
    });
    test('name', () {
      expect(Validators.name('  '), isNotNull);
      expect(Validators.name('Charan'), isNull);
    });
  });
}
