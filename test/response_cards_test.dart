import 'package:flutter_test/flutter_test.dart';
import 'package:nexora_ai/features/chat/response_cards.dart';

void main() {
  test('parses valid cards and emails, keeps invalid blocks visible', () {
    const reply = 'Intro\n```nexora-card\n{"type":"summary","title":"Overview","body":"Short."}\n```\n'
        '```nexora-card\n{"type":"bogus","title":"x","body":"y"}\n```\n'
        '```nexora-email\n{"to":"hr@acme.com","subject":"Leave request","body":"Dear HR,\\nI request leave."}\n```';
    final s = parseSegments(reply);
    expect(s.whereType<CardSegment>().single.data.title, 'Overview');
    expect(s.whereType<EmailSegment>().single.draft.to, ['hr@acme.com']);
    expect(s.whereType<MdSegment>().any((m) => m.text.contains('"bogus"')), isTrue);
  });

  test('shows a placeholder for a block that is still streaming', () {
    expect(parseSegments('Here:\n```nexora-email\n{"subj').last, isA<PendingSegment>());
  });

  test('never keeps invented or malformed addresses', () {
    final d = EmailDraft.tryParse({'to': 'Professor Rao', 'cc': ['ok@uni.edu', 'nope'], 'subject': 'Hi', 'body': 'Body'})!;
    expect(d.to, isEmpty);
    expect(d.cc, ['ok@uni.edu']);
  });

  test('mailto is percent-encoded with CRLF line breaks', () {
    final uri = buildMailto(EmailDraft(to: ['a@b.co'], subject: 'Hello & welcome', body: 'Line 1\nLine 2 ✓'));
    final s = uri.toString();
    expect(s, startsWith('mailto:a@b.co?subject=Hello%20%26%20welcome'));
    expect(s, contains('body=Line%201%0D%0ALine%202%20%E2%9C%93'));
    expect(s, isNot(contains('+')));
  });
}
