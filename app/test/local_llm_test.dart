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

  group('downloadable models', () {
    Map<String, dynamic> withDownloads({required bool downloaded}) => {
          ...statusMap,
          'models': [
            ...(statusMap['models'] as List),
            {
              'id': 'deepseek-r1-distill-qwen-1.5b-q4km',
              'name': 'DeepSeek R1 1.5B',
              'file': 'DeepSeek-R1-Distill-Qwen-1.5B-Q4_K_M.gguf',
              'sizeBytes': 1117320800,
              'bundled': false,
              'downloadable': true,
              'extracted': downloaded,
              'downloadedBytes': downloaded ? 0 : 300 * 1024 * 1024,
              'generation': {'reasoning': true, 'systemPrompt': false, 'temperature': 0.6, 'maxTokens': 2048},
            },
          ],
        };

    test('not downloaded: offered for download, not usable', () {
      final s = LocalStatus.fromMap(withDownloads(downloaded: false));
      expect(s.usable.map((m) => m.id), isNot(contains('deepseek-r1-distill-qwen-1.5b-q4km')));
      expect(s.downloadable.single.id, 'deepseek-r1-distill-qwen-1.5b-q4km');
      expect(s.downloadable.single.downloadedBytes, 300 * 1024 * 1024);
      expect(s.defaultModel?.id, 'qwen2.5-1.5b-instruct-q4km');
    });

    test('downloaded: usable, no longer offered, keeps its generation settings', () {
      final s = LocalStatus.fromMap(withDownloads(downloaded: true));
      final m = s.usable.firstWhere((m) => m.id == 'deepseek-r1-distill-qwen-1.5b-q4km');
      expect(s.downloadable, isEmpty);
      expect(m.reasoning, isTrue);
      expect(m.usesSystemPrompt, isFalse);
      expect(m.generation['maxTokens'], 2048);
      expect(s.defaultModel?.id, 'qwen2.5-1.5b-instruct-q4km');
    });
  });

  group('ThinkSplitter', () {
    test('template already opened <think>: splits at </think> across pieces', () {
      final s = ThinkSplitter();
      for (final p in ['Let me add', ' 2 and 2.\n', '</thi', 'nk>\n\n', 'The answer is **4**.']) {
        s.add(p);
      }
      expect(s.thinking, 'Let me add 2 and 2.');
      expect(s.answer, 'The answer is **4**.');
    });

    test('explicit <think> tag, still thinking', () {
      final s = ThinkSplitter()..add('<think>\nFirst, ')..add('consider x.');
      expect(s.thinking, 'First, consider x.');
      expect(s.answer, isEmpty);
    });
  });
}
