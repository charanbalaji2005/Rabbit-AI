import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/config.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

class SystemScreen extends ConsumerWidget {
  const SystemScreen({super.key});

  static const _labels = {
    'freeTierGroq': ('Free tier (Groq)', Icons.bolt_rounded),
    'freeGemini': ('Free Gemini models', Icons.auto_awesome_rounded),
    'serverOpenAI': ('Server OpenAI key', Icons.hub_rounded),
    'workersAI': ('Workers AI (open models + embeddings)', Icons.cloud_rounded),
    'email': ('Email delivery', Icons.mail_rounded),
    'googleSignIn': ('Google sign-in', Icons.g_mobiledata_rounded),
    'githubSignIn': ('GitHub sign-in', Icons.code_rounded),
    'ipAllowlist': ('Admin IP allowlist', Icons.security_rounded),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(apiProvider);
    return PageScroll(maxWidth: 1000, children: [
      const PageHeader('System', subtitle: 'Which server features are configured. Secret values are never sent.'),
      AsyncView<Map<String, dynamic>>(
        load: () async => (await api.get('/system') as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final env = (d['env'] as Map? ?? const {}).cast<String, dynamic>();
          final ai = (d['defaultAI'] as Map?)?.cast<String, dynamic>();
          final auth = (d['auth'] as Map? ?? const {}).cast<String, dynamic>();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Reveal(
              child: SectionCard(
                title: 'Server',
                icon: Icons.dns_rounded,
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  StatusChip('env: ${env['appEnv'] ?? '—'}', color: env['appEnv'] == 'production' ? Brand.emerald : Brand.amber, icon: Icons.public_rounded),
                  StatusChip('version ${d['version'] ?? '—'}', color: Brand.indigo, icon: Icons.tag_rounded),
                  StatusChip('server time ${fmtDate(d['serverTime'])}', icon: Icons.schedule_rounded),
                  StatusChip('API ${AdminConfig.apiBaseUrl}', icon: Icons.link_rounded),
                ]),
              ),
            ),
            const SizedBox(height: 14),
            Reveal(
              index: 1,
              child: SectionCard(
                title: 'Default AI',
                icon: Icons.bolt_rounded,
                child: ai == null
                    ? Text('No GROQ_API_KEY on the server, so new chats fall back to the first configured model. Set GROQ_API_KEY to make Groq the free default.',
                        style: TextStyle(color: context.ac.muted))
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          StatusChip('${ai['provider']}', color: Brand.emerald, icon: Icons.bolt_rounded),
                          StatusChip('${ai['model']}', color: Brand.indigo, icon: Icons.memory_rounded),
                        ]),
                        const SizedBox(height: 8),
                        Text('Used by default in the app and the rabbit CLI on the free tier. Change the model with GROQ_DEFAULT_MODEL.',
                            style: TextStyle(color: context.ac.faint, fontSize: 12.5)),
                      ]),
              ),
            ),
            const SizedBox(height: 14),
            if (auth.isNotEmpty) ...[
              Reveal(
                index: 2,
                child: SectionCard(
                  title: 'Sign-in addresses',
                  icon: Icons.link_rounded,
                  child: Column(children: [
                    _UrlRow(label: 'CLI sign-in page', hint: 'opened by `rabbit login`', url: '${auth['cliLoginUrl']}'),
                    _UrlRow(label: 'Google redirect URI', hint: 'add to the Web client in Google Cloud', url: '${auth['googleCallback']}', ok: env['googleSignIn'] == true),
                    _UrlRow(label: 'GitHub callback URL', hint: 'set on the GitHub OAuth App', url: '${auth['githubCallback']}', ok: env['githubSignIn'] == true),
                  ]),
                ),
              ),
              const SizedBox(height: 14),
            ],
            CardGrid(minWidth: 280, children: [
              for (final (i, e) in _labels.entries.indexed)
                Reveal(
                  index: i + 3,
                  child: GlassCard(
                    child: Row(children: [
                      Icon(e.value.$2, color: env[e.key] == true ? Brand.emerald : context.ac.faint),
                      const SizedBox(width: 12),
                      Expanded(child: Text(e.value.$1, style: const TextStyle(fontWeight: FontWeight.w700))),
                      env[e.key] == true
                          ? const StatusChip('on', color: Brand.emerald, icon: Icons.check_rounded)
                          : const StatusChip('off', icon: Icons.remove_rounded),
                    ]),
                  ),
                ),
            ]),
          ]);
        },
      ),
    ]);
  }
}

class _UrlRow extends StatelessWidget {
  const _UrlRow({required this.label, required this.hint, required this.url, this.ok});
  final String label, hint, url;
  /// null = no status (always available); true/false = provider configured or not.
  final bool? ok;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (ok != null) ...[
                  const SizedBox(width: 8),
                  ok! ? const StatusChip('configured', color: Brand.emerald) : const StatusChip('not set up'),
                ],
              ]),
              const SizedBox(height: 2),
              SelectableText(url, style: mono(context)),
              Text(hint, style: TextStyle(color: context.ac.faint, fontSize: 12)),
            ]),
          ),
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () async {
              await copyText(url);
              showOk('Copied $label');
            },
          ),
        ]),
      );
}
