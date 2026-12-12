import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/features/chat/chat_controller.dart';
import 'package:nexora_ai/features/local/local_llm.dart';

void main() {
  final statusMap = {
    'supported': true,
    'loadedId': null,
    'device': {'totalRamBytes': 8 * 1024 * 1024 * 1024},
    'models': [
      {
        'id': 'qwen2.5-0.5b-instruct-q4km',
        'name': 'Qwen2.5 0.5B',
        'file': 'qwen2.5-0.5b-instruct-q4_k_m.gguf',
        'quantization': 'Q4_K_M',
        'sizeBytes': 398 * 1024 * 1024,
        'default': false,
        'bundled': true,
      },
      {
        'id': 'qwen2.5-1.5b-instruct-q4km',
        'name': 'Qwen2.5 1.5B',
        'file': 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
        'quantization': 'Q4_K_M',
        'sizeBytes': 1117 * 1024 * 1024,
        'minRamGb': 4,
        'default': true,
        'bundled': true,
        'extracted': true,
      },
      {'id': 'missing', 'name': 'Not in APK', 'file': 'x.gguf', 'bundled': false},
    ],
  };

  test('parses the native status and picks the default bundled model', () {
    final s = LocalStatus.fromMap(statusMap);
    expect(s.supported, isTrue);
    expect(s.usable.map((m) => m.id), ['qwen2.5-0.5b-instruct-q4km', 'qwen2.5-1.5b-instruct-q4km']);
    expect(s.defaultModel?.id, 'qwen2.5-1.5b-instruct-q4km');
    expect(s.defaultModel?.subtitle, 'Q4_K_M · 1.1 GB');
    expect(s.totalRamBytes, 8 * 1024 * 1024 * 1024);
  });

  test('nothing is usable when the phone is unsupported', () {
    final s = LocalStatus.fromMap({...statusMap, 'supported': false, 'unsupportedReason': '32-bit'});
    expect(s.usable, isEmpty);
    expect(s.defaultModel, isNull);
  });

  test('on-device chat targets round-trip through saved prefs', () {
    final m = LocalStatus.fromMap(statusMap).defaultModel!;
    final t = ChatTarget.local(m);
    expect(t.isLocal, isTrue);
    expect(t.isAgent, isFalse);
    expect(t.provider, kLocalProvider);
    final back = ChatTarget.fromJson(t.toJson());
    expect(back.isLocal, isTrue);
    expect(back.model, 'qwen2.5-1.5b-instruct-q4km');
  });

  test('generation stats come from the engine as measured', () {
    const st = LocalGenStats({'genTokens': 42, 'tokensPerSecond': 11.5, 'stopReason': 'eos', 'reusedTokens': 120});
    expect(st.genTokens, 42);
    expect(st.tokensPerSecond, 11.5);
    expect(st.stopReason, 'eos');
    expect(st.reusedTokens, 120);
  });

  test('formatBytes', () {
    expect(formatBytes(512 * 1024), '512 KB');
    expect(formatBytes(400 * 1024 * 1024), '400 MB');
    expect(formatBytes(2 * 1024 * 1024 * 1024), '2.0 GB');
  });
}
