import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';
import '../auth/auth_repository.dart';
import '../../widgets/motion.dart';

enum LegalKind { privacy, terms }

/// Before launch: have counsel review these, and replace the bracketed operator details.
const _updated = 'November 28, 2026';
const _contact = '[privacy@your-domain.com]';
const _operator = '[Your company legal name and address]';

const _privacy = <(String, String)>[
  ('Who we are', 'Rabbit AI ("Rabbit AI", "we") is operated by $_operator. This policy explains what we collect when you use the Rabbit AI apps, website and API, why, and the choices you have. Contact us at $_contact.'),
  ('What we collect', 'Account data: your name, email address, and a password hash (never the password itself), or your Google account identifier if you sign in with Google. '
      'Profile data you choose to add: avatar image, website, country, languages and LinkedIn username. '
      'Workspace data: agents you create, their instructions, knowledge you upload, memories, approved examples, chats, feedback and fine-tuning job records. '
      'Provider keys: API keys you add for AI providers, stored encrypted (see "Your API keys"). '
      'Usage data: request time, provider, model, status and duration, used for reliability, abuse prevention and your usage history. We do not use third-party advertising trackers.'),
  ('How we use it', 'To run the service: sign you in, store and sync your workspace, send your requests to the AI provider you chose, and let your agents learn from the material and feedback you give them. '
      'To keep it safe: rate limiting, abuse detection and debugging. To contact you about your account, such as password resets. We do not sell your data and do not use your content to train our own models.'),
  ('How agent learning works', 'When learning is on, your agent may save short memories from your chats and turn your corrections into lessons. This uses your selected AI provider and your key. '
      'Learning skips sensitive categories such as health, finances, passwords and identity numbers. You can review, edit, switch off or delete every memory and example in the Learning tab, and turn learning off per agent.'),
  ('AI providers', 'Your prompts, relevant knowledge, memories and examples are sent to the provider that runs the model you selected (for example OpenAI, Anthropic, Google, DeepSeek, OpenRouter, Groq, Cloudflare Workers AI, or a custom endpoint you configure). '
      'Their handling of that data is governed by your agreement with them. Fine-tuning uploads your approved examples to OpenAI using your key.'),
  ('Free tier, web search and GitHub', 'Free-tier messages are processed by Groq using our API key. When web search is on, your search query (not your chat history) is sent to DuckDuckGo and the top result pages are fetched by our servers. '
      'If you connect GitHub, your token is encrypted like provider keys and used only to read repositories you import or profiles you look up.'),
  ('Resume grading', 'Resumes you grade are processed by the model you choose and stored with the grade so you can review and correct it. Only grade resumes you have permission to process, delete grades you no longer need, and tell candidates if your local law requires it. Grades are decision support, not automated hiring decisions.'),
  ('Your API keys', 'Provider keys are encrypted with AES-256-GCM using a server-side secret before storage and are bound to your account. They are decrypted only in memory to send a request, are never shown again in full, and are excluded from logs and analytics. '
      'Agent API keys you create for your own apps are stored only as a one-way hash.'),
  ('Service providers', 'We use Cloudflare (hosting and edge network), Neon (PostgreSQL database), Google (optional sign-in) and an email delivery provider for account emails. They process data on our behalf under contract.'),
  ('Retention and deletion', 'We keep your data while your account is active. Deleting a chat, memory, knowledge source or agent removes it from our database. Deleting your account permanently removes your account and all associated workspace data and keys. Backups age out within 30 days.'),
  ('Your rights', 'Depending on where you live (for example under the GDPR, UK GDPR, India’s DPDP Act or US state laws), you may have rights to access, correct, delete or port your data and to object to certain processing. Most of this is available directly in the app; for anything else contact $_contact.'),
  ('Security', 'We use HTTPS everywhere, encrypted secrets, hashed passwords, per-user access checks on every request, and rate limiting. No system is perfectly secure; tell us at $_contact if you find a vulnerability.'),
  ('Children', 'Rabbit AI is not directed to children under 13 (or the minimum age in your country), and we do not knowingly collect their data.'),
  ('Changes', 'We will post changes here and update the date above. For material changes we will notify you in the app or by email.'),
];

const _terms = <(String, String)>[
  ('Agreement', 'By creating an account or using Rabbit AI you agree to these terms, offered by $_operator. If you use Rabbit AI for an organization, you accept them on its behalf.'),
  ('Your account', 'Keep your login secure and tell us about unauthorized use. You are responsible for activity under your account and under any agent API keys you create.'),
  ('Bring your own keys', 'Rabbit AI connects to AI providers using API keys you supply. You are responsible for complying with each provider’s terms and for all charges they bill to your keys, including requests made by your apps through agent API keys and fine-tuning jobs you start.'),
  ('Your content', 'You keep ownership of what you put in (instructions, knowledge, chats, feedback) and of what your agents produce for you, subject to the provider’s terms. You grant us a limited license to store, process and transmit your content only to operate the service for you. You confirm you have the rights to the content you upload.'),
  ('Acceptable use', 'Do not use Rabbit AI to break the law, infringe others’ rights, create malware, harass people, generate content that sexualizes minors, attempt to access other users’ data, overload or probe the service, or resell access in ways that violate provider terms. We may suspend accounts or keys that do.'),
  ('Resume grading', 'You are responsible for having a lawful basis to process candidates’ resumes and for complying with employment and anti-discrimination laws. Do not use grades as the sole basis for hiring decisions.'),
  ('Free tier', 'Free messages are a courtesy with daily limits that we may change or withdraw. Do not automate around the limits.'),
  ('AI output', 'AI responses can be wrong, incomplete or out of date, even when an agent has learned from your feedback. Review important output before relying on it, and do not use it as a substitute for professional legal, medical or financial advice.'),
  ('Agent API', 'The agent API is provided for integrating your own agents into your own apps. Keep API keys server-side. We may apply rate limits and may change or deprecate API features with reasonable notice.'),
  ('Availability', 'We aim for a reliable service but provide it "as is" without warranties of uninterrupted availability. Open models hosted on third-party infrastructure may be unavailable at times.'),
  ('Liability', 'To the extent permitted by law, we are not liable for indirect or consequential damages, or for provider charges incurred through your keys, and our total liability is limited to the amount you paid us in the 12 months before the claim.'),
  ('Ending', 'You can delete your account at any time in Profile & Settings. We may suspend or end access for violations of these terms, with notice where practical.'),
  ('Changes and law', 'We may update these terms and will post the new date above; continuing to use the service means you accept them. These terms are governed by [governing law and venue].'),
];

class LegalScreen extends ConsumerWidget {
  const LegalScreen({super.key, required this.kind});
  final LegalKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nx = context.nx;
    final sections = kind == LegalKind.privacy ? _privacy : _terms;
    final title = kind == LegalKind.privacy ? 'Privacy Policy' : 'Terms of Service';
    final signedIn = ref.watch(authControllerProvider).valueOrNull != null;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: SingleChildScrollView(
          child: PageBody(
            maxWidth: 720,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 12),
              Row(children: [
                IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => context.canPop() ? context.pop() : context.go(signedIn ? '/app' : '/welcome'),
                ),
                const Spacer(),
                const RabbitLogo(size: 18),
              ]),
              const SizedBox(height: 24),
              Text(title, style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w700, letterSpacing: -1.2)),
              const SizedBox(height: 6),
              Text('Last updated $_updated', style: TextStyle(color: nx.muted)),
              const SizedBox(height: 28),
              for (final (heading, body) in sections) ...[
                Text(heading, style: context.text.titleMedium),
                const SizedBox(height: 6),
                SelectableText(body, style: TextStyle(color: nx.muted, height: 1.65, fontSize: 15)),
                const SizedBox(height: 22),
              ],
              const SizedBox(height: 40),
            ]),
          ),
        ),
      ),
    );
  }
}
