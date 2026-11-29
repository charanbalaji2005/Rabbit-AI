import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../agents/agents_repository.dart';
import '../chat/chat_controller.dart';

const _console = 'https://console.anthropic.com/settings/keys';
const _claudeOrange = Color(0xFFD97757);

/// Guided "Connect Claude" setup. Claude connects through the Anthropic API with the
/// user's own API key: Anthropic doesn't allow third-party apps to sign in with a
/// Claude.ai (Pro/Max) subscription or to reuse Claude Code's login.
class ConnectClaudeScreen extends ConsumerStatefulWidget {
  const ConnectClaudeScreen({super.key});
  @override
  ConsumerState<ConnectClaudeScreen> createState() => _ConnectClaudeScreenState();
}

class _ConnectClaudeScreenState extends ConsumerState<ConnectClaudeScreen> {
  final _key = TextEditingController();
  bool _hidden = true;
  bool _busy = false;
  String? _error;
  String? _hint;
  bool _connected = false;
  String? _model;
  int _step = 0;

  ApiClient get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _loadStatus() async {
    try {
      final d = await _api.get('/v1/provider-keys') as Map;
      final k = (d['keys'] as List).cast<Map>().where((k) => k['provider'] == 'anthropic').firstOrNull;
      if (k != null && mounted) {
        setState(() {
          _connected = true;
          _hint = k['keyHint'] as String?;
          _step = 3;
        });
      }
    } catch (_) {}
  }

  Future<void> _paste() async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (t != null && t.isNotEmpty) setState(() => _key.text = t);
  }

  Future<void> _connect() async {
    final key = _key.text.trim();
    if (!key.startsWith('sk-ant-')) {
      setState(() => _error = 'Anthropic API keys start with “sk-ant-”. Copy the full key from the Console.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.put('/v1/provider-keys/anthropic', {'apiKey': key});
      final test = await _api.post('/v1/provider-keys/anthropic/test') as Map;
      if (test['ok'] != true) {
        setState(() => _error = 'Saved, but Anthropic rejected it: ${test['message']}. Check the key and that your Console account has credits.');
        return;
      }
      ref.invalidate(catalogProvider);
      _key.clear();
      setState(() {
        _connected = true;
        _step = 3;
        _hint = '${key.substring(0, 6)}…${key.substring(key.length - 4)}';
      });
      if (mounted) celebrate(context);
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    if (!await confirmDialog(context, title: 'Disconnect Claude?', message: 'Agents using Claude will stop working until you connect again.', confirmLabel: 'Disconnect', destructive: true)) return;
    await _api.delete('/v1/provider-keys/anthropic');
    ref.invalidate(catalogProvider);
    setState(() {
      _connected = false;
      _step = 0;
      _hint = null;
    });
  }

  Future<void> _start(CatalogModel m) async {
    await ChatTarget.model(m).saveAsLast();
    if (mounted) context.go('/app?n=${DateTime.now().millisecondsSinceEpoch}');
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final catalog = ref.watch(catalogProvider).valueOrNull;
    final claudeModels = catalog?.models.where((m) => m.provider == 'anthropic').toList() ?? const <CatalogModel>[];
    Widget step(int i, String title, String body, Widget? action) {
      final done = _step > i || (_connected && i < 3);
      final current = _step == i;
      return Reveal(
        index: i + 2,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Column(children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutBack,
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: done || current ? const LinearGradient(colors: [NxColors.indigo, NxColors.purple]) : null,
                  color: done || current ? null : nx.raised,
                  boxShadow: current ? [BoxShadow(color: NxColors.purple.withValues(alpha: 0.35), blurRadius: 12)] : const [],
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: done
                      ? const Icon(Icons.check_rounded, key: ValueKey('d'), size: 17, color: Colors.white)
                      : Text('${i + 1}', key: ValueKey('n$i'), style: TextStyle(fontWeight: FontWeight.w800, color: current ? Colors.white : nx.muted)),
                ),
              ),
              if (i < 3)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 500),
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: done ? NxColors.purple : nx.border,
                  ),
                ),
            ]),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 22),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text(body, style: TextStyle(color: nx.muted, height: 1.45)),
                  if (action != null) ...[const SizedBox(height: 10), action],
                ]),
              ),
            ),
          ]),
        ),
      );
    }

    return SingleChildScrollView(
      child: PageBody(
        maxWidth: 680,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PageTitle('Connect Claude', subtitle: 'Use Claude models in Rabbit AI with your Anthropic API key.', onBack: () => context.canPop() ? context.pop() : context.go('/keys')),
          Reveal(
            child: Center(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const RabbitMark(size: 64),
                const SizedBox(width: 12),
                _LinkDots(active: _connected),
                const SizedBox(width: 12),
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: _claudeOrange.withValues(alpha: 0.14), border: Border.all(color: _claudeOrange.withValues(alpha: 0.4))),
                  child: const Icon(Icons.auto_awesome, color: _claudeOrange, size: 28),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 18),
          Reveal(
            index: 1,
            child: GlassPanel(
              radius: 20,
              padding: const EdgeInsets.all(14),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const LiquidIcon(Icons.info_outline_rounded, color: NxColors.indigo),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Claude connects through the Anthropic API. Anthropic doesn’t let third-party apps sign in with a Claude.ai Pro or Max subscription, or reuse Claude Code’s login, so API usage is billed separately (pay as you go) in the Anthropic Console. Your key is encrypted with AES-256 and never shown again.',
                    style: TextStyle(color: nx.muted, height: 1.5, fontSize: 13.5),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 22),
          if (_connected)
            Reveal(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: GlassPanel(
                  radius: 20,
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                  child: Row(children: [
                    const Icon(Icons.check_circle_rounded, color: NxColors.emerald),
                    const SizedBox(width: 10),
                    Expanded(child: Text('Claude connected${_hint != null ? ' · $_hint' : ''}', style: const TextStyle(fontWeight: FontWeight.w700))),
                    TextButton(onPressed: () => setState(() => _step = 2), child: const Text('Replace key')),
                    TextButton(onPressed: _disconnect, child: Text('Disconnect', style: TextStyle(color: nx.danger))),
                  ]),
                ),
              ),
            ),
          step(0, 'Open the Anthropic Console', 'Sign in or create an account, and add credits under Billing.',
              DepthButton(
                onPressed: () {
                  launchUrl(Uri.parse(_console), mode: LaunchMode.externalApplication);
                  setState(() => _step = _step < 1 ? 1 : _step);
                },
                height: 46,
                child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.open_in_new_rounded, size: 18), SizedBox(width: 8), Text('Open Anthropic Console')]),
              )),
          step(1, 'Create an API key', 'In API Keys, choose Create Key, name it “Rabbit AI”, and copy it. It starts with sk-ant- and is shown only once.',
              _step == 1 ? TextButton(onPressed: () => setState(() => _step = 2), child: const Text('I’ve copied my key')) : null),
          step(2, 'Paste and verify', 'Rabbit AI checks the key with Anthropic before saving it.',
              (_step == 2 || !_connected)
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      TextField(
                        controller: _key,
                        obscureText: _hidden,
                        autocorrect: false,
                        enableSuggestions: false,
                        onTap: () => setState(() => _step = _step < 2 ? 2 : _step),
                        decoration: InputDecoration(
                          labelText: 'Anthropic API key',
                          hintText: 'sk-ant-…',
                          errorText: _error,
                          errorMaxLines: 3,
                          suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                            LiquidIconButton(icon: Icons.content_paste_rounded, tooltip: 'Paste', size: 36, onPressed: _paste),
                            LiquidIconButton(icon: _hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined, tooltip: _hidden ? 'Show' : 'Hide', size: 36, onPressed: () => setState(() => _hidden = !_hidden)),
                          ]),
                        ),
                      ),
                      const SizedBox(height: 10),
                      LoadingButton(label: 'Connect Claude', loading: _busy, onPressed: _connect, height: 48),
                    ])
                  : null),
          step(3, 'Choose a Claude model', 'Pick one to start chatting. You can also give any agent a Claude model in its Persona tab.',
              _connected
                  ? Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final m in claudeModels)
                        ChoiceChip(
                          label: Text(m.name),
                          selected: _model == m.id,
                          onSelected: (_) => setState(() => _model = m.id),
                        ),
                      if (_model != null)
                        DepthButton(
                          onPressed: () => _start(claudeModels.firstWhere((m) => m.id == _model)),
                          height: 42,
                          child: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Start chatting'), SizedBox(width: 6), Icon(Icons.arrow_forward_rounded, size: 18)]),
                        ),
                    ])
                  : null),
          const SizedBox(height: 40),
        ]),
      ),
    );
  }
}

/// Animated dots between the two logos; they flow once connected.
class _LinkDots extends StatefulWidget {
  const _LinkDots({required this.active});
  final bool active;
  @override
  State<_LinkDots> createState() => _LinkDotsState();
}

class _LinkDotsState extends State<_LinkDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Row(children: [
          for (var i = 0; i < 5; i++)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.active
                    ? Color.lerp(NxColors.indigo, NxColors.emerald, ((_c.value * 5 - i) % 5) < 1 ? 1 : 0)!
                    : context.nx.borderStrong.withValues(alpha: ((_c.value * 5 - i) % 5) < 1 ? 1 : 0.4),
              ),
            ),
        ]),
      );
}
