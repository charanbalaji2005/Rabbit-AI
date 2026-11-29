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
            CardGrid(minWidth: 280, children: [
              for (final (i, e) in _labels.entries.indexed)
                Reveal(
                  index: i + 1,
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
