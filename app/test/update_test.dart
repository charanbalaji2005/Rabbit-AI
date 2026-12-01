import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/features/update/update_service.dart';

void main() {
  test('compareVersions orders releases and ignores labels', () {
    expect(compareVersions('1.1.0', '1.0.1'), 1);
    expect(compareVersions('1.0.0-early-access', '1.0.0'), 0);
    expect(compareVersions('1.10.0', '1.9.9'), 1);
    expect(compareVersions('1.0.0', '1.1.0'), -1);
    expect(compareVersions('2.0', '1.9.9'), 1);
  });
}
