import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../agents/agents_repository.dart';
import '../profile/profile_repository.dart';
import '../../widgets/motion.dart';

class _ProviderMeta {
  const _ProviderMeta(this.id, this.label, this.where, {this.custom = false});
  final String id, label, where;
  final bool custom;
}

const _providers = [
  _ProviderMeta('openai', 'OpenAI', 'platform.openai.com/api-keys'),
  _ProviderMeta('anthropic', 'Anthropic', 'console.anthropic.com/settings/keys'),
  _ProviderMeta('gemini', 'Google Gemini', 'aistudio.google.com/apikey'),
  _ProviderMeta('deepseek', 'DeepSeek', 'platform.deepseek.com/api_keys'),
  _ProviderMeta('openrouter', 'OpenRouter', 'openrouter.ai/keys'),
  _ProviderMeta('groq', 'Groq', 'console.groq.com/keys'),
  _ProviderMeta('together', 'Together AI', 'api.together.ai/settings/api-keys'),
  _ProviderMeta('custom', 'Custom endpoint', 'Any OpenAI-compatible API over HTTPS (Together, Fireworks, vLLM, a tunneled Ollama…)', custom: true),
];

class _KeyInfo {
  _KeyInfo(this.hint, this.baseUrl, this.enabled);
  final String hint;
  final String? baseUrl;
  final bool enabled;
}

final _keysProvider = FutureProvider.autoDispose<Map<String, _KeyInfo>>((ref) async {
  final data = await ref.read(apiProvider).get('/v1/provider-keys') as Map;
  return {
    for (final k in (data['keys'] as List).cast<Map>())
      k['provider'] as String: _KeyInfo(k['keyHint'] as String, k['baseUrl'] as String?, k['enabled'] as bool),
  };
});

class ProviderKeysScreen extends ConsumerWidget {
  const ProviderKeysScreen({super.key});

  void _changed(WidgetRef ref) {
    ref.invalidate(_keysProvider);
    ref.invalidate(catalogProvider);
    ref.invalidate(profileProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nx = context.nx;
    final keys = ref.watch(_keysProvider);
    final catalog = ref.watch(catalogProvider).valueOrNull;
    final openModels = catalog?.configured('nexora') ?? false;
    return SingleChildScrollView(
      child: PageBody(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const PageTitle('Provider keys', subtitle: 'Bring your own keys. Your agents run on your accounts, so you choose the models and see the bills directly.'),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: nx.raised, borderRadius: BorderRadius.circular(18)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.lock_outline_rounded),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Keys are encrypted with AES-256-GCM before they’re stored, tied to your account, and only decrypted on the server for the moment a request is sent. '
                  'They’re never shown again in full, logged, or sent to anyone but that provider. Anyone who can use your Rabbit AI account or your agent API keys can spend on these keys, so revoke anything you don’t recognize.',
                  style: TextStyle(color: nx.muted, height: 1.5),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          Reveal(
            child: SurfaceCard(
              onTap: () => context.go('/connect/claude'),
              child: Row(children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFFD97757).withValues(alpha: 0.14)),
                  child: const Icon(Icons.auto_awesome, color: Color(0xFFD97757)),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Connect Claude', style: TextStyle(fontWeight: FontWeight.w700)),
                    Text('Step-by-step: get an Anthropic API key and start using Claude models.'),
                  ]),
                ),
                const LiquidIcon(Icons.arrow_forward_rounded),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          keys.when(
            loading: () => const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator())),
            error: (e, _) => ErrorView(message: errorText(e), onRetry: () => ref.invalidate(_keysProvider)),
            data: (map) => Column(children: [
              for (final (i, p) in _providers.indexed)
                Reveal(index: i, child: Padding(padding: const EdgeInsets.only(bottom: 10), child: _ProviderCard(meta: p, info: map[p.id], onChanged: () => _changed(ref)))),
              SurfaceCard(
                child: Row(children: [
                  const _Badge('N'),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Rabbit Open Models', style: TextStyle(fontWeight: FontWeight.w600)),
                      Text(openModels ? 'Available. Open models hosted on Cloudflare Workers AI; no key needed.' : 'Not enabled on this server.',
                          style: TextStyle(color: nx.muted, fontSize: 13)),
                    ]),
                  ),
                  Icon(openModels ? Icons.check_circle_rounded : Icons.remove_circle_outline_rounded, color: openModels ? nx.success : nx.faint),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 40),
        ]),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.letter);
  final String letter;
  @override
  Widget build(BuildContext context) => Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: context.nx.inverse, borderRadius: BorderRadius.circular(12)),
        child: Text(letter, style: TextStyle(color: context.nx.onInverse, fontWeight: FontWeight.w700)),
      );
}

class _ProviderCard extends ConsumerStatefulWidget {
  const _ProviderCard({required this.meta, required this.info, required this.onChanged});
  final _ProviderMeta meta;
  final _KeyInfo? info;
  final VoidCallback onChanged;
  @override
  ConsumerState<_ProviderCard> createState() => _ProviderCardState();
}

class _ProviderCardState extends ConsumerState<_ProviderCard> {
  bool _busy = false;
  ApiClient get _api => ref.read(apiProvider);

  Future<void> _wrap(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    final result = await showLiquidDialog<(String, String?)>(context: context, builder: (_) => _KeyDialog(meta: widget.meta, currentUrl: widget.info?.baseUrl));
    if (result == null) return;
    await _wrap(() async {
      await _api.put('/v1/provider-keys/${widget.meta.id}', {'apiKey': result.$1, if (result.$2 != null) 'baseUrl': result.$2});
      widget.onChanged();
      final test = await _api.post('/v1/provider-keys/${widget.meta.id}/test') as Map;
      if (mounted) showSnack(context, test['ok'] == true ? 'Key saved and verified.' : 'Key saved, but the test failed: ${test['message']}');
    });
  }

  Future<void> _test() => _wrap(() async {
        final res = await _api.post('/v1/provider-keys/${widget.meta.id}/test') as Map;
        if (mounted) showSnack(context, res['message'] as String);
      });

  Future<void> _remove() async {
    final ok = await confirmDialog(context,
        title: 'Remove your ${widget.meta.label} key?',
        message: 'Agents and API keys that use ${widget.meta.label} stop working until you add a key again.',
        confirmLabel: 'Remove key',
        destructive: true);
    if (ok) {
      await _wrap(() async {
        await _api.delete('/v1/provider-keys/${widget.meta.id}');
        widget.onChanged();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final info = widget.info;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _Badge(widget.meta.label.characters.first),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.meta.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                info == null ? 'Not connected' : '${info.hint}  ·  ${info.enabled ? 'On' : 'Off'}${info.baseUrl != null ? '  ·  ${info.baseUrl}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: info == null ? nx.faint : nx.muted, fontSize: 13),
              ),
            ]),
          ),
          if (_busy) const Padding(padding: EdgeInsets.all(12), child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
          if (!_busy && info != null)
            LiquidSwitch(
              value: info.enabled,
              onChanged: (v) => _wrap(() async {
                await _api.patch('/v1/provider-keys/${widget.meta.id}', {'enabled': v});
                widget.onChanged();
              }),
            ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 4, children: [
          TextButton(onPressed: _busy ? null : _edit, child: Text(info == null ? 'Add key' : 'Replace key')),
          if (info != null) TextButton(onPressed: _busy ? null : _test, child: const Text('Test')),
          if (info != null) TextButton(onPressed: _busy ? null : _remove, child: Text('Remove', style: TextStyle(color: nx.danger))),
        ]),
      ]),
    );
  }
}

class _KeyDialog extends StatefulWidget {
  const _KeyDialog({required this.meta, this.currentUrl});
  final _ProviderMeta meta;
  final String? currentUrl;
  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _form = GlobalKey<FormState>();
  final _key = TextEditingController();
  late final _url = TextEditingController(text: widget.currentUrl ?? '');
  bool _hidden = true;

  @override
  void dispose() {
    _key.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('${widget.meta.label} key'),
        content: SizedBox(
          width: 440,
          child: Form(
            key: _form,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              SelectableText(widget.meta.custom ? widget.meta.where : 'Get one at ${widget.meta.where}', style: TextStyle(color: context.nx.muted)),
              const SizedBox(height: 14),
              if (widget.meta.custom) ...[
                TextFormField(
                  controller: _url,
                  decoration: const InputDecoration(labelText: 'Base URL', hintText: 'https://api.example.com/v1'),
                  keyboardType: TextInputType.url,
                  validator: (v) => (v ?? '').startsWith('https://') ? null : 'Use an https:// URL',
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _key,
                obscureText: _hidden,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'API key',
                  suffixIcon: IconButton(
                    tooltip: _hidden ? 'Show key' : 'Hide key',
                    icon: Icon(_hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ),
                validator: (v) => (v ?? '').trim().length < 8 ? 'Paste the full key' : null,
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (_form.currentState!.validate()) {
                Navigator.pop(context, (_key.text.trim(), widget.meta.custom ? _url.text.trim() : null));
              }
            },
            child: const Text('Save key'),
          ),
        ],
      );
}
