import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api_client.dart';
import 'attachments.dart';
import 'chat_controller.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';

/// One piece of an assistant reply: Markdown, a validated card, an email draft, or a block still streaming.
sealed class Segment {}

class MdSegment extends Segment {
  MdSegment(this.text);
  final String text;
}

class CardSegment extends Segment {
  CardSegment(this.data);
  final CardData data;
}

class EmailSegment extends Segment {
  EmailSegment(this.draft);
  final EmailDraft draft;
}

class PendingSegment extends Segment {
  PendingSegment(this.kind);
  final String kind;
}

const _cardTypes = {'summary', 'info', 'note', 'warning', 'success', 'error', 'steps', 'checklist', 'takeaways', 'recommendation', 'stats', 'comparison', 'table'};

class CardData {
  CardData({required this.type, required this.title, this.body, this.items = const [], this.columns = const [], this.rows = const [], this.stats = const []});
  final String type, title;
  final String? body;
  final List<String> items, columns;
  final List<List<String>> rows;
  final List<(String, String)> stats;

  /// Validates model output against the card schema; returns null when it doesn't fit.
  static CardData? tryParse(Map<String, dynamic> j) {
    final type = j['type'];
    final title = j['title'];
    if (type is! String || !_cardTypes.contains(type) || title is! String || title.trim().isEmpty) return null;
    List<String> strs(dynamic v) => v is List ? v.whereType<Object>().map((e) => e.toString()).where((e) => e.trim().isNotEmpty).take(40).toList() : const [];
    final rows = j['rows'] is List ? (j['rows'] as List).whereType<List>().map((r) => r.map((c) => c.toString()).toList()).take(60).toList() : <List<String>>[];
    final stats = j['stats'] is List
        ? (j['stats'] as List).whereType<Map>().map((m) => ((m['label'] ?? '').toString(), (m['value'] ?? '').toString())).where((s) => s.$1.isNotEmpty).take(12).toList()
        : <(String, String)>[];
    final body = j['body'] is String ? j['body'] as String : null;
    if ((body == null || body.trim().isEmpty) && strs(j['items']).isEmpty && rows.isEmpty && stats.isEmpty) return null;
    return CardData(type: type, title: title.trim(), body: body, items: strs(j['items']), columns: strs(j['columns']), rows: rows, stats: stats);
  }

  String get plain => [title, if (body != null) body!, ...items.map((i) => '• $i'), if (columns.isNotEmpty) columns.join(' | '), ...rows.map((r) => r.join(' | ')), ...stats.map((s) => '${s.$1}: ${s.$2}')].join('\n');
}

final _emailRe = RegExp(r'^[^\s@<>(),;:"]+@[^\s@<>(),;:"]+\.[a-zA-Z]{2,}$');

class EmailDraft {
  EmailDraft({this.to = const [], this.toName = '', this.cc = const [], this.bcc = const [], required this.subject, required this.body});
  List<String> to, cc, bcc;
  String toName, subject, body;

  static List<String> _addrs(dynamic v) {
    final list = v is List ? v.map((e) => e.toString()) : (v is String ? v.split(RegExp(r'[,;]')) : const <String>[]);
    // Never trust model-supplied addresses that aren't real addresses.
    return list.map((e) => e.trim()).where(_emailRe.hasMatch).toList();
  }

  static EmailDraft? tryParse(Map<String, dynamic> j) {
    final body = j['body'];
    if (body is! String || body.trim().isEmpty) return null;
    return EmailDraft(
      to: _addrs(j['to']),
      toName: (j['toName'] ?? '').toString(),
      cc: _addrs(j['cc']),
      bcc: _addrs(j['bcc']),
      subject: (j['subject'] ?? '').toString(),
      body: body,
    );
  }

  String get full => [
        if (to.isNotEmpty) 'To: ${to.join(', ')}',
        if (cc.isNotEmpty) 'Cc: ${cc.join(', ')}',
        if (subject.isNotEmpty) 'Subject: $subject',
        '',
        body,
      ].join('\n');
}

String _enc(String s) => Uri.encodeComponent(s.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n'));

/// RFC 6068 mailto: percent-encoded (not '+'), CRLF line breaks, validated recipients.
Uri buildMailto(EmailDraft d) {
  final q = <String>[
    if (d.cc.isNotEmpty) 'cc=${_enc(d.cc.join(','))}',
    if (d.bcc.isNotEmpty) 'bcc=${_enc(d.bcc.join(','))}',
    if (d.subject.isNotEmpty) 'subject=${_enc(d.subject)}',
    'body=${_enc(d.body)}',
  ].join('&');
  // Recipients are validated addresses, so they're safe in the path unencoded (RFC 6068).
  return Uri.parse('mailto:${d.to.join(',')}?$q');
}

Uri gmailCompose(EmailDraft d) => Uri.https('mail.google.com', '/mail/', {'view': 'cm', 'fs': '1', 'to': d.to.join(','), 'cc': d.cc.join(','), 'su': d.subject, 'body': d.body});
Uri outlookCompose(EmailDraft d) => Uri.https('outlook.office.com', '/mail/deeplink/compose', {'to': d.to.join(','), 'subject': d.subject, 'body': d.body});

final _blockRe = RegExp(r'```nexora-(card|email)[^\n]*\n([\s\S]*?)```');

/// Splits a reply into segments. Blocks that aren't valid JSON or don't match the schema
/// stay visible as ordinary code, so nothing the model wrote is silently dropped.
List<Segment> parseSegments(String content) {
  final out = <Segment>[];
  var last = 0;
  for (final m in _blockRe.allMatches(content)) {
    if (m.start > last) out.add(MdSegment(content.substring(last, m.start)));
    final kind = m.group(1)!;
    Segment? seg;
    try {
      final j = jsonDecode(m.group(2)!.trim());
      if (j is Map<String, dynamic>) {
        if (kind == 'card') {
          final c = CardData.tryParse(j);
          if (c != null) seg = CardSegment(c);
        } else {
          final e = EmailDraft.tryParse(j);
          if (e != null) seg = EmailSegment(e);
        }
      }
    } catch (_) {}
    out.add(seg ?? MdSegment('```json\n${m.group(2)!.trim()}\n```'));
    last = m.end;
  }
  final rest = content.substring(last);
  final open = rest.indexOf('```nexora-');
  if (open >= 0) {
    if (open > 0) out.add(MdSegment(rest.substring(0, open)));
    out.add(PendingSegment(rest.substring(open + 10).startsWith('email') ? 'email' : 'card'));
  } else if (rest.isNotEmpty) {
    out.add(MdSegment(rest));
  }
  return out.where((s) => s is! MdSegment || s.text.trim().isNotEmpty).toList();
}

/// Renders an assistant reply: email action card first, then text and cards in order.
class ResponseView extends StatelessWidget {
  const ResponseView({super.key, required this.content, this.streaming = false});
  final String content;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final segs = parseSegments(content);
    final emails = segs.whereType<EmailSegment>().toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final e in emails) EmailActionCard(draft: e.draft),
      for (final s in segs)
        switch (s) {
          MdSegment(:final text) => _Md(text),
          CardSegment(:final data) => Reveal(child: ResponseCard(data: data)),
          EmailSegment(:final draft) => Reveal(child: EmailDraftBlock(draft: draft)),
          PendingSegment(:final kind) => Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: _Building(kind: kind)),
        },
    ]);
  }
}

/// Splits Markdown into prose and fenced code blocks (an unclosed fence while streaming counts as code).
List<({bool code, String text, String lang})> splitCodeFences(String src) {
  final out = <({bool code, String text, String lang})>[];
  final fence = RegExp(r'^```([\w+#.-]*)[ \t]*$', multiLine: true);
  var pos = 0;
  while (true) {
    final open = fence.firstMatch(src.substring(pos));
    if (open == null) break;
    final start = pos + open.start;
    final bodyStart = pos + open.end + (pos + open.end < src.length && src[pos + open.end] == '\n' ? 1 : 0);
    final close = RegExp(r'^```[ \t]*$', multiLine: true).firstMatch(src.substring(bodyStart));
    if (src.substring(pos, start).trim().isNotEmpty) out.add((code: false, text: src.substring(pos, start), lang: ''));
    if (close == null) {
      out.add((code: true, text: src.substring(bodyStart).replaceFirst(RegExp(r'\n$'), ''), lang: open.group(1) ?? ''));
      return out;
    }
    out.add((code: true, text: src.substring(bodyStart, bodyStart + close.start).replaceFirst(RegExp(r'\n$'), ''), lang: open.group(1) ?? ''));
    pos = bodyStart + close.end;
  }
  if (src.substring(pos).trim().isNotEmpty) out.add((code: false, text: src.substring(pos), lang: ''));
  return out;
}

class _Md extends StatelessWidget {
  const _Md(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final parts = splitCodeFences(text);
    if (parts.length == 1 && !parts.first.code) return _Prose(text);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final p in parts) p.code ? CodeBox(code: p.text, language: p.lang) : _Prose(p.text),
    ]);
  }
}

/// A code block as its own box: language label, a copy button that confirms with a check, and
/// horizontal scrolling so long lines never wrap or overflow.
class CodeBox extends StatefulWidget {
  const CodeBox({super.key, required this.code, this.language = ''});
  final String code;
  final String language;
  @override
  State<CodeBox> createState() => _CodeBoxState();
}

class _CodeBoxState extends State<CodeBox> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    HapticFeedback.lightImpact();
    if (!mounted) return;
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF101015) : const Color(0xFFF4F4F7);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16), border: Border.all(color: nx.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
          color: nx.ink.withValues(alpha: 0.04),
          child: Row(children: [
            Icon(Icons.code_rounded, size: 15, color: nx.muted),
            const SizedBox(width: 6),
            Expanded(child: Text(widget.language.isEmpty ? 'code' : widget.language, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: nx.muted))),
            TextButton.icon(
              onPressed: _copy,
              style: TextButton.styleFrom(minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: 10), visualDensity: VisualDensity.compact),
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                child: Icon(_copied ? Icons.check_rounded : Icons.copy_rounded, key: ValueKey(_copied), size: 16, color: _copied ? NxColors.emerald : nx.muted),
              ),
              label: Text(_copied ? 'Copied' : 'Copy', style: TextStyle(fontSize: 12.5, color: _copied ? NxColors.emerald : nx.muted)),
            ),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: SelectableText(widget.code, style: TextStyle(fontFamily: 'monospace', fontSize: 13.5, height: 1.5, color: nx.ink)),
        ),
      ]),
    );
  }
}

class _Prose extends StatelessWidget {
  const _Prose(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return MarkdownBody(
      data: text,
      selectable: true,
      // Images (e.g. ones Rabbit AI generated): rounded, a placeholder while they render, tap to open.
      imageBuilder: (uri, title, alt) => _ReplyImage(url: uri.toString(), alt: alt),
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: TextStyle(fontSize: 15.5, height: 1.55, color: nx.ink),
        code: TextStyle(fontFamily: 'monospace', fontSize: 13.5, backgroundColor: nx.raised),
        codeblockDecoration: BoxDecoration(color: nx.raised.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(14), border: Border.all(color: nx.border)),
        codeblockPadding: const EdgeInsets.all(14),
        blockquoteDecoration: BoxDecoration(border: Border(left: BorderSide(color: nx.borderStrong, width: 3))),
      ),
    );
  }
}

class _Building extends StatelessWidget {
  const _Building({required this.kind});
  final String kind;
  @override
  Widget build(BuildContext context) => GlassPanel(
        radius: 18,
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          Icon(kind == 'email' ? Icons.mail_outline_rounded : Icons.dashboard_customize_outlined, size: 18, color: NxColors.indigo),
          const SizedBox(width: 10),
          Text(kind == 'email' ? 'Drafting email…' : 'Building card…', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(width: 14),
          const Expanded(child: ShimmerBars(lines: 1)),
        ]),
      );
}

({IconData icon, Color color}) _style(String type) => switch (type) {
      'warning' => (icon: Icons.warning_amber_rounded, color: const Color(0xFFF59E0B)),
      'error' => (icon: Icons.error_outline_rounded, color: const Color(0xFFEF4444)),
      'success' => (icon: Icons.check_circle_outline_rounded, color: NxColors.emerald),
      'note' => (icon: Icons.push_pin_outlined, color: NxColors.purple),
      'steps' => (icon: Icons.format_list_numbered_rounded, color: NxColors.indigo),
      'checklist' => (icon: Icons.checklist_rounded, color: NxColors.emerald),
      'takeaways' => (icon: Icons.lightbulb_outline_rounded, color: const Color(0xFFF59E0B)),
      'recommendation' => (icon: Icons.thumb_up_alt_outlined, color: NxColors.teal),
      'stats' => (icon: Icons.insights_rounded, color: NxColors.indigo),
      'comparison' => (icon: Icons.compare_arrows_rounded, color: NxColors.purple),
      'table' => (icon: Icons.table_chart_outlined, color: NxColors.teal),
      'summary' => (icon: Icons.summarize_outlined, color: NxColors.indigo),
      _ => (icon: Icons.info_outline_rounded, color: NxColors.indigo),
    };

class ResponseCard extends StatefulWidget {
  const ResponseCard({super.key, required this.data});
  final CardData data;
  @override
  State<ResponseCard> createState() => _ResponseCardState();
}

class _ResponseCardState extends State<ResponseCard> {
  bool _open = true;
  late final List<bool> _checked = List.filled(widget.data.items.length, false);

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final d = widget.data;
    final st = _style(d.type);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: GlassPanel(
        radius: 20,
        padding: EdgeInsets.zero,
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: st.color, width: 3))),
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: st.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                child: Icon(st.icon, size: 17, color: st.color),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(d.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
              LiquidIconButton(
                icon: Icons.copy_rounded,
                tooltip: 'Copy',
                size: 34,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: d.plain));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
                },
              ),
              LiquidIconButton(
                icon: _open ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                tooltip: _open ? 'Collapse' : 'Expand',
                size: 34,
                onPressed: () => setState(() => _open = !_open),
              ),
            ]),
            AnimatedSize(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: !_open
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 8, right: 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (d.body != null && d.body!.trim().isNotEmpty) _Md(d.body!),
                        if (d.type == 'checklist')
                          for (var i = 0; i < d.items.length; i++)
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => setState(() => _checked[i] = !_checked[i]),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    width: 20,
                                    height: 20,
                                    margin: const EdgeInsets.only(top: 1, right: 10),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(6),
                                      color: _checked[i] ? NxColors.emerald : Colors.transparent,
                                      border: Border.all(color: _checked[i] ? NxColors.emerald : nx.borderStrong, width: 1.6),
                                    ),
                                    child: _checked[i] ? const Icon(Icons.check_rounded, size: 14, color: Colors.white) : null,
                                  ),
                                  Expanded(
                                    child: Text(d.items[i],
                                        style: TextStyle(height: 1.4, decoration: _checked[i] ? TextDecoration.lineThrough : null, color: _checked[i] ? nx.faint : nx.ink)),
                                  ),
                                ]),
                              ),
                            )
                        else
                          for (final (i, item) in d.items.indexed)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                SizedBox(
                                  width: 24,
                                  child: d.type == 'steps'
                                      ? Text('${i + 1}.', style: TextStyle(fontWeight: FontWeight.w700, color: st.color))
                                      : Padding(padding: const EdgeInsets.only(top: 7), child: Container(width: 6, height: 6, decoration: BoxDecoration(color: st.color, shape: BoxShape.circle))),
                                ),
                                Expanded(child: Text(item, style: const TextStyle(height: 1.45))),
                              ]),
                            ),
                        if (d.stats.isNotEmpty)
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            for (final (label, value) in d.stats)
                              Container(
                                constraints: const BoxConstraints(minWidth: 110),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(color: st.color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: st.color)),
                                  Text(label, style: TextStyle(fontSize: 12, color: nx.muted)),
                                ]),
                              ),
                          ]),
                        if (d.rows.isNotEmpty)
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              headingRowHeight: 36,
                              dataRowMinHeight: 32,
                              dataRowMaxHeight: 56,
                              columns: [
                                for (final c in (d.columns.isNotEmpty ? d.columns : List.generate(d.rows.first.length, (i) => '')))
                                  DataColumn(label: Text(c, style: const TextStyle(fontWeight: FontWeight.w700))),
                              ],
                              rows: [
                                for (final r in d.rows)
                                  DataRow(cells: [
                                    for (var i = 0; i < (d.columns.isNotEmpty ? d.columns.length : d.rows.first.length); i++) DataCell(Text(i < r.length ? r[i] : '')),
                                  ]),
                              ],
                            ),
                          ),
                      ]),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Compact action card shown above a reply that contains an email draft.
class EmailActionCard extends StatefulWidget {
  const EmailActionCard({super.key, required this.draft});
  final EmailDraft draft;
  @override
  State<EmailActionCard> createState() => _EmailActionCardState();
}

class _EmailActionCardState extends State<EmailActionCard> {
  late EmailDraft d = widget.draft;

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$what copied')));
  }

  Future<void> _open() async {
    bool ok = false;
    try {
      ok = await launchUrl(buildMailto(d), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) await _fallback();
  }

  Future<void> _fallback() => showLiquidDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('No email app found'),
          content: const Text('Open it in webmail, or copy the draft. Nothing is sent until you send it yourself.'),
          actions: [
            TextButton(onPressed: () => launchUrl(gmailCompose(d), mode: LaunchMode.externalApplication), child: const Text('Gmail')),
            TextButton(onPressed: () => launchUrl(outlookCompose(d), mode: LaunchMode.externalApplication), child: const Text('Outlook')),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                _copy(d.full, 'Email');
              },
              child: const Text('Copy email'),
            ),
          ],
        ),
      );

  Future<void> _edit() async {
    final to = TextEditingController(text: d.to.join(', '));
    final subject = TextEditingController(text: d.subject);
    final body = TextEditingController(text: d.body);
    String? err;
    final saved = await showLiquidDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Edit draft'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: to, decoration: InputDecoration(labelText: 'To (optional)', hintText: 'name@example.com', errorText: err), keyboardType: TextInputType.emailAddress),
                const SizedBox(height: 10),
                TextField(controller: subject, decoration: const InputDecoration(labelText: 'Subject')),
                const SizedBox(height: 10),
                TextField(controller: body, minLines: 8, maxLines: 16, decoration: const InputDecoration(labelText: 'Body', alignLabelWithHint: true)),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final bad = to.text.split(RegExp(r'[,;]')).map((e) => e.trim()).where((e) => e.isNotEmpty && !_emailRe.hasMatch(e)).toList();
                if (bad.isNotEmpty) {
                  set(() => err = 'Not a valid address: ${bad.first}');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      setState(() => d = EmailDraft(to: EmailDraft._addrs(to.text), toName: d.toName, cc: d.cc, bcc: d.bcc, subject: subject.text, body: body.text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Reveal(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: GlassPanel(
          radius: 22,
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), gradient: const LinearGradient(colors: [NxColors.indigo, NxColors.purple])),
                child: const Icon(Icons.mail_rounded, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Email Draft Ready', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  Text(
                    d.to.isEmpty ? 'Ready to open in your email app · add a recipient there' : 'To ${d.toName.isNotEmpty ? '${d.toName} · ' : ''}${d.to.join(', ')}',
                    style: TextStyle(color: nx.muted, fontSize: 12.5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ]),
              ),
            ]),
            if (d.subject.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Subject: ${d.subject}', style: const TextStyle(fontWeight: FontWeight.w600))),
            const SizedBox(height: 12),
            DepthButton(
              onPressed: _open,
              height: 46,
              expand: true,
              child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.open_in_new_rounded, size: 18), SizedBox(width: 8), Text('Open in Email App')]),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              _chip(Icons.copy_rounded, 'Copy email', () => _copy(d.full, 'Email')),
              _chip(Icons.subject_rounded, 'Copy subject', () => _copy(d.subject, 'Subject')),
              _chip(Icons.notes_rounded, 'Copy body', () => _copy(d.body, 'Body')),
              _chip(Icons.edit_outlined, 'Edit draft', _edit),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _chip(IconData icon, String label, VoidCallback onTap) => DepthButton(
        onPressed: onTap,
        variant: DepthVariant.glass,
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 15), const SizedBox(width: 6), Text(label, style: const TextStyle(fontSize: 12.5))]),
      );
}

/// The draft itself, shown in the reply under the action card.
class EmailDraftBlock extends StatelessWidget {
  const EmailDraftBlock({super.key, required this.draft});
  final EmailDraft draft;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text.rich(TextSpan(children: [TextSpan(text: '$k: ', style: TextStyle(color: nx.muted)), TextSpan(text: v, style: const TextStyle(fontWeight: FontWeight.w600))])),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: nx.surface.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(18), border: Border.all(color: nx.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('EMAIL DRAFT', style: TextStyle(fontSize: 11.5, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: nx.muted)),
          const SizedBox(height: 8),
          if (draft.to.isNotEmpty) row('To', draft.to.join(', ')),
          if (draft.cc.isNotEmpty) row('Cc', draft.cc.join(', ')),
          if (draft.subject.isNotEmpty) row('Subject', draft.subject),
          Divider(height: 22, color: nx.border),
          SelectableText(draft.body, style: const TextStyle(height: 1.55, fontSize: 15)),
        ]),
      ),
    );
  }
}


class _ReplyImage extends StatelessWidget {
  const _ReplyImage({required this.url, this.alt});
  final String url;
  final String? alt;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    Widget box(Widget child) => Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 420),
          margin: const EdgeInsets.symmetric(vertical: 6),
          child: AspectRatio(aspectRatio: 1, child: ClipRRect(borderRadius: BorderRadius.circular(20), child: child)),
        );
    // Generated images live as private attachments ("attachment:<id>"); incognito ones inline.
    if (url.startsWith('attachment:')) {
      final file = MsgFile(id: url.substring(11), name: '${alt ?? 'image'}.png', kind: 'image', size: 0);
      return Consumer(builder: (context, ref, _) => GestureDetector(
            onTap: () => showAttachmentPreview(context, ref.read(apiProvider), file),
            child: box(AttachmentImage(file: file)),
          ));
    }
    if (url.startsWith('data:')) {
      final i = url.indexOf('base64,');
      if (i > 0) return box(Image.memory(base64Decode(url.substring(i + 7)), fit: BoxFit.cover, gaplessPlayback: true));
    }
    return GestureDetector(
      onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
      child: box(Image.network(
        url,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        loadingBuilder: (context, child, progress) => progress == null
            ? child
            : Container(
                color: nx.raised,
                alignment: Alignment.center,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.4)),
                  const SizedBox(height: 12),
                  Text('Creating your image…', style: TextStyle(color: nx.muted, fontSize: 13)),
                ]),
              ),
        errorBuilder: (context, _, __) => Container(
          color: nx.raised,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(16),
          child: Text('Couldn’t load the image. Tap to open it in your browser.', textAlign: TextAlign.center, style: TextStyle(color: nx.muted)),
        ),
      )),
    );
  }
}
