import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

/// Product-update emails through Resend. Send yourself a test first, then everyone who is
/// verified, not banned and hasn't unsubscribed. Owner only; needs a fresh authenticator code.
class EmailsScreen extends ConsumerStatefulWidget {
  const EmailsScreen({super.key});
  @override
  ConsumerState<EmailsScreen> createState() => _EmailsScreenState();
}

class _EmailsScreenState extends ConsumerState<EmailsScreen> {
  final _subject = TextEditingController();
  final _body = TextEditingController();
  final _ctaLabel = TextEditingController();
  final _ctaUrl = TextEditingController();
  bool _busy = false;
  bool _tested = false;

  @override
  void dispose() {
    for (final c in [_subject, _body, _ctaLabel, _ctaUrl]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _problem() {
    if (_subject.text.trim().length < 3) return 'Add a subject (at least 3 characters).';
    if (_body.text.trim().length < 10) return 'Write the message (at least 10 characters).';
    final url = _ctaUrl.text.trim();
    if (url.isNotEmpty && !url.startsWith('https://')) return 'The button link must start with https://';
    return null;
  }

  Map<String, Object> _payload(String audience) => {
        'subject': _subject.text.trim(),
        'body': _body.text.trim(),
        if (_ctaUrl.text.trim().isNotEmpty) 'ctaUrl': _ctaUrl.text.trim(),
        if (_ctaLabel.text.trim().isNotEmpty) 'ctaLabel': _ctaLabel.text.trim(),
        'audience': audience,
      };

  Future<void> _send(AdminApi api, String audience, int recipients) async {
    final problem = _problem();
    if (problem != null) return showErr(problem);
    if (audience == 'all' &&
        !await confirmAction(context,
            title: 'Send to $recipients people?',
            message: 'Everyone with a verified email who hasn’t unsubscribed gets “${_subject.text.trim()}”. This can’t be undone.',
            confirm: 'Send to everyone')) {
      return;
    }
    setState(() => _busy = true);
    String? message;
    final ok = await runAction(() async {
      final r = await api.post('/emails/broadcast', _payload(audience)) as Map;
      message = r['message'] as String?;
    }, audience == 'test' ? 'Test email sent. Check your inbox.' : 'Update sent.');
    if (mounted) {
      setState(() {
        _busy = false;
        if (ok && audience == 'test') _tested = true;
      });
      if (ok && message != null) showOk(message!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    final owner = ref.watch(sessionProvider).admin?.isOwner ?? false;
    final ac = context.ac;
    return PageScroll(maxWidth: 900, children: [
      const PageHeader('Update emails', subtitle: 'Announce new features by email through Resend. Unsubscribe links are added automatically.'),
      AsyncView<Map<String, dynamic>>(
        load: () async => (await api.get('/emails/audience') as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final recipients = (d['recipients'] as num?)?.toInt() ?? 0;
          final configured = d['configured'] == true;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Reveal(
              child: Wrap(spacing: 12, runSpacing: 12, children: [
                SizedBox(width: 260, child: StatCard(label: 'Will receive updates', value: recipients, icon: Icons.mark_email_read_rounded)),
                SizedBox(
                  width: 260,
                  child: GlassCard(
                    child: Row(children: [
                      Icon(configured ? Icons.check_circle_rounded : Icons.error_rounded, color: configured ? Brand.emerald : Brand.red),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(configured ? 'Resend connected' : 'Resend not configured', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('From: ${d['from'] ?? 'default'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ac.muted, fontSize: 12)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
            if ('${d['from']}'.contains('resend.dev')) ...[
              const SizedBox(height: 12),
              Reveal(
                index: 1,
                child: GlassCard(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.warning_amber_rounded, color: Brand.amber),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('You’re sending from onboarding@resend.dev, Resend’s test sender. It only delivers to the email that owns your Resend account. '
                          'Verify your domain in Resend and set EMAIL_FROM (for example "Rabbit AI <hello@yourdomain.com>") before sending to users.',
                          style: TextStyle(color: ac.muted, fontSize: 13, height: 1.4)),
                    ),
                  ]),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Reveal(
              index: 2,
              child: SectionCard(
                title: 'Compose',
                icon: Icons.edit_note_rounded,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  TextField(controller: _subject, enabled: owner, maxLength: 150, decoration: const InputDecoration(labelText: 'Subject', hintText: 'New: share chats and create API keys')),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _body,
                    enabled: owner,
                    minLines: 6,
                    maxLines: 14,
                    maxLength: 10000,
                    decoration: const InputDecoration(
                      labelText: 'Message',
                      alignLabelWithHint: true,
                      helperText: 'Plain text. A blank line starts a new paragraph; lines starting with "- " become bullet points.',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(spacing: 12, runSpacing: 8, children: [
                    SizedBox(width: 220, child: TextField(controller: _ctaLabel, enabled: owner, maxLength: 40, decoration: const InputDecoration(labelText: 'Button text (optional)', hintText: 'Try it now'))),
                    SizedBox(width: 420, child: TextField(controller: _ctaUrl, enabled: owner, decoration: const InputDecoration(labelText: 'Button link (optional)', hintText: 'https://…'))),
                  ]),
                ]),
              ),
            ),
            const SizedBox(height: 16),
            if (!owner)
              Text('Only the owner can send update emails.', style: TextStyle(color: ac.muted))
            else
              Reveal(
                index: 3,
                child: Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 10, children: [
                  OutlinedButton.icon(
                    onPressed: _busy || !configured ? null : () => _send(api, 'test', recipients),
                    icon: const Icon(Icons.science_rounded),
                    label: const Text('Send me a test'),
                  ),
                  Tooltip(
                    message: _tested ? '' : 'Send yourself a test first',
                    child: FilledButton.icon(
                      onPressed: _busy || !configured || !_tested || recipients == 0 ? null : () => _send(api, 'all', recipients),
                      icon: _busy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.send_rounded),
                      label: Text('Send to $recipients'),
                    ),
                  ),
                ]),
              ),
            const SizedBox(height: 8),
            Text('Sending needs your authenticator code and is recorded in the audit log.', textAlign: TextAlign.right, style: TextStyle(color: ac.faint, fontSize: 12)),
          ]);
        },
      ),
    ]);
  }
}
