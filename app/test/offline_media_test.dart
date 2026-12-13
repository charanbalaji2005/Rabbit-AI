import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/features/local/offline_voice.dart';
import 'package:nexora_ai/features/local/semantic_memory.dart';

void main() {
  group('OfflineVoice.cleanTranscript', () {
    test('drops Whisper non-speech markers', () {
      expect(OfflineVoice.cleanTranscript(' [BLANK_AUDIO] hello (music)  there '), 'hello there');
      expect(OfflineVoice.cleanTranscript('[BLANK_AUDIO]'), '');
    });
  });

  group('OfflineVoice.speechChunks', () {
    test('skips code blocks and Markdown symbols', () {
      final chunks = OfflineVoice.speechChunks('# Title\n\nUse **bold** text.\n\n```dart\nprint(1);\n```\n- item one');
      final all = chunks.join(' ');
      expect(all, isNot(contains('print')));
      expect(all, isNot(contains('*')));
      expect(all, isNot(contains('#')));
      expect(all, contains('bold'));
      expect(all, contains('item one'));
    });

    test('the first sentence is its own chunk so speech starts fast; the rest are merged', () {
      expect(OfflineVoice.speechChunks('One. Two. Three. Four. Five.'), ['One.', 'Two. Three. Four. Five.']);
    });

    test('link text is read, the URL is not', () {
      final all = OfflineVoice.speechChunks('See [the docs](https://example.com/x).').join(' ');
      expect(all, contains('the docs'));
      expect(all, isNot(contains('example.com')));
    });

    test('nothing speakable gives no chunks', () {
      expect(OfflineVoice.speechChunks('```\ncode only\n```'), isEmpty);
    });
  });

  group('SemanticMemory', () {
    test('dot product of normalized vectors', () {
      final a = Float32List.fromList([1, 0]);
      final b = Float32List.fromList([0.6, 0.8]);
      expect(SemanticMemory.dot(a, b), closeTo(0.6, 1e-6));
    });

    test('note lists who said what, shortened', () {
      final note = SemanticMemory.note([
        {'role': 'user', 'content': 'My dog is called  Max'},
        {'role': 'assistant', 'content': 'x' * 700},
      ]);
      expect(note, contains('- User: My dog is called Max'));
      expect(note, contains('- You: ${'x' * 600}…'));
    });
  });
}
