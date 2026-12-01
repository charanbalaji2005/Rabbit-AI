import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/core/theme.dart';
import 'package:nexora_ai/features/chat/response_cards.dart';

void main() {
  test('splits prose and fenced code, including an unclosed fence while streaming', () {
    final parts = splitCodeFences('Here you go:\n\n```python\nprint("hi")\n```\n\nThat prints hi.');
    expect(parts.map((p) => p.code).toList(), [false, true, false]);
    expect(parts[1].lang, 'python');
    expect(parts[1].text, 'print("hi")');
    final streaming = splitCodeFences('Code:\n```js\nconsole.log(1)');
    expect(streaming.last.code, true);
    expect(streaming.last.text, 'console.log(1)');
    expect(splitCodeFences('no code here').single.code, false);
  });

  testWidgets('code box copies its code and confirms', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [NxColors.light]),
      home: const Scaffold(body: ResponseView(content: 'Run this:\n\n```bash\nnpm run dev\n```')),
    ));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('bash'), findsOneWidget);
    await t.tap(find.text('Copy').first);
    await t.pump(const Duration(milliseconds: 300));
    expect(copied, 'npm run dev');
    expect(find.text('Copied'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
  });
}
