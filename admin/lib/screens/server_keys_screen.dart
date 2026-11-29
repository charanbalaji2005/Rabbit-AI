import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

/// Server AI keys: a pool per provider (Groq, Gemini, OpenAI) with automatic failover.
/// The environment key is always the last fallback and is shown read-only.
class ServerKeysScreen extends ConsumerStatefulWidget {
  const ServerKeysScreen({super.key});
  @override
  ConsumerState<ServerKeysScreen> createState() => _ServerKeysScreenState();
}

class _ServerKeysScreenState extends ConsumerState<ServerKeysScreen> {
  int _rev = 0;
  Timer? _auto;

  @override
  void initState() {
    super.initState();
    // Statuses (cooldowns, failovers) change on their own; keep the view fresh while it's open.
    _auto = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    _auto?.cancel();
    super.dispose();
  }

  void _refresh() => setState(() => _rev++);

  Future<void> _act(Future<void> Function() action, String ok) async {
    if (await runAction(action, ok)) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    final owner = ref.watch(sessionProvider).admin?.isOwner ?? false;
    return PageScroll(maxWidth: 1000, children: [
      PageHeader(
        'AI keys',
        subtitle: 'The server’s own keys for the free tier. When one hits its limit, the next key takes over.',
        actions: [OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh_rounded, size: 18), label: const Text('Refresh'))],
      ),
      AsyncView<Map<String, dynamic>>(
        deps: _rev,
        load: () async => (await api.get('/server-keys') as Map).cast<String, dynamic>(),
        builder: (context, d, _) {
          final auto = d['autoFailover'] != false;
          final providers = asList(d['providers']);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Reveal(
              child: GlassCard(
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const InkTile(icon: Icons.swap_horiz_rounded, size: 42, radius: 13),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const Expanded(child: Text('Auto-switch keys', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
                        Tooltip(
                          message: owner ? '' : 'Only the owner can change this',
                          child: Switch(
                            value: auto,
                            onChanged: owner ? (v) => _act(() => api.put('/server-keys/settings', {'autoFailover': v}), v ? 'Auto-switch on.' : 'Auto-switch off.') : null,
                          ),
                        ),
                      ]),
                      Text(
                        auto
                            ? 'On: a key that is rate-limited or out of quota rests for a while, a rejected key is marked invalid, and the request retries on the next key.'
                            : 'Off: only the active key is used. If it fails, users see the error until you activate another key.',
                        style: TextStyle(color: context.ac.muted, fontSize: 13, height: 1.4),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
            for (final (i, p) in providers.indexed) ...[
              const SizedBox(height: 16),
              Reveal(
                index: i + 1,
                child: _ProviderSection(provider: p, owner: owner, api: api, onChanged: _refresh, act: _act),
              ),
            ],
          ]);
        },
      ),
    ]);
  }
}

class _ProviderSection extends StatelessWidget {
  const _ProviderSection({required this.provider, required this.owner, required this.api, required this.onChanged, required this.act});
  final Map<String, dynamic> provider;
  final bool owner;
  final AdminApi api;
  final VoidCallback onChanged;
  final Future<void> Function(Future<void> Function(), String) act;

  @override
  Widget build(BuildContext context) {
    final id = '${provider['provider']}';
    final label = '${provider['label'] ?? id}';
    final env = (provider['envKey'] as Map? ?? const {}).cast<String, dynamic>();
    final keys = asList(provider['keys']);
    return SectionCard(
      title: label,
      icon: Icons.memory_rounded,
      trailing: Tooltip(
        message: owner ? 'Add a $label key' : 'Only the owner can add keys',
        child: FilledButton.icon(
          onPressed: owner
              ? () async {
                  final added = await showAdminDialog<bool>(context, (_) => _AddKeyDialog(api: api, provider: id, label: label));
                  if (added == true) onChanged();
                }
              : null,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Add key'),
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (keys.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('No backup keys yet. Add one so traffic can move over when the environment key hits its limit.', style: TextStyle(color: context.ac.muted, fontSize: 13)),
          ),
        for (final k in keys) _KeyRow(row: k, owner: owner, api: api, act: act, onChanged: onChanged),
        _EnvRow(env: env),
      ]),
    );
  }
}

/// Status chip with a live countdown while a key is cooling down.
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status, required this.enabled, required this.isActive, this.cooldownUntil});
  final String status;
  final bool enabled, isActive;
  final Object? cooldownUntil;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return const StatusChip('Paused', icon: Icons.pause_circle_outline_rounded);
    if (status == 'invalid') return const StatusChip('Invalid', color: Brand.red, icon: Icons.block_rounded);
    final until = parseDate(cooldownUntil);
    if (status == 'cooldown' && until != null && until.isAfter(DateTime.now())) {
      return StreamBuilder<int>(
        stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
        builder: (context, _) {
          final left = until.difference(DateTime.now());
          return StatusChip(left.isNegative ? 'Cooldown ending' : 'Cooldown ${fmtDuration(left)}', color: Brand.amber, icon: Icons.hourglass_bottom_rounded);
        },
      );
    }
    if (isActive) return const StatusChip('Serving', color: Brand.emerald, icon: Icons.bolt_rounded);
    return const StatusChip('Standby', icon: Icons.schedule_rounded);
  }
}

class _KeyRow extends StatefulWidget {
  const _KeyRow({required this.row, required this.owner, required this.api, required this.act, required this.onChanged});
  final Map<String, dynamic> row;
  final bool owner;
  final AdminApi api;
  final Future<void> Function(Future<void> Function(), String) act;
  final VoidCallback onChanged;
  @override
  State<_KeyRow> createState() => _KeyRowState();
}

class _KeyRowState extends State<_KeyRow> {
  bool _showError = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final ac = context.ac;
    final id = '${r['id']}';
    final enabled = r['enabled'] != false;
    final active = r['isActive'] == true;
    final error = r['lastError'] as String?;
    final ownerTip = widget.owner ? '' : 'Only the owner can do this';
    final api = widget.api;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? Brand.emerald.withValues(alpha: 0.55) : Colors.transparent, width: 1.4),
        ),
        child: LiquidGlass(
          radius: 20,
          blur: 0,
          shadow: false,
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${r['label'] ?? 'Key'}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text('${r['keyHint'] ?? ''}', style: mono(context, size: 12.5, color: ac.muted)),
                  _StatusChip(status: '${r['status']}', enabled: enabled, isActive: active, cooldownUntil: r['cooldownUntil']),
                ]),
              ),
              PopupMenuButton<String>(
                tooltip: 'Key actions',
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (v) async {
                  switch (v) {
                    case 'activate':
                      await widget.act(() => api.post('/server-keys/$id/activate'), '${r['label']} is now serving requests.');
                    case 'test':
                      try {
                        final res = (await api.post('/server-keys/$id/test') as Map).cast<String, dynamic>();
                        if (res['ok'] == true) {
                          showOk('${res['message'] ?? 'Key works.'}');
                        } else {
                          showErr('${res['message'] ?? 'Key failed the test.'}');
                        }
                      } catch (e) {
                        showErr(e);
                      }
                      widget.onChanged();
                    case 'pause':
                      await widget.act(() => api.patch('/server-keys/$id', {'enabled': !enabled}), enabled ? 'Key paused.' : 'Key resumed.');
                    case 'rename':
                      if (!context.mounted) return;
                      final name = await promptText(context, title: 'Rename key', label: 'Label', initial: '${r['label'] ?? ''}');
                      if (name != null) await widget.act(() => api.patch('/server-keys/$id', {'label': name}), 'Renamed.');
                    case 'delete':
                      if (!context.mounted) return;
                      if (await confirmAction(context, title: 'Delete this key?', message: '“${r['label']}” (${r['keyHint']}) is removed from the pool. Requests move to the next key.', confirm: 'Delete', danger: true)) {
                        await widget.act(() => api.delete('/server-keys/$id'), 'Key deleted.');
                      }
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'activate', enabled: widget.owner && !active, child: _MenuRow(Icons.bolt_rounded, 'Activate (serve now)', tip: ownerTip)),
                  const PopupMenuItem(value: 'test', child: _MenuRow(Icons.network_check_rounded, 'Test key')),
                  PopupMenuItem(value: 'pause', enabled: widget.owner, child: _MenuRow(enabled ? Icons.pause_rounded : Icons.play_arrow_rounded, enabled ? 'Pause' : 'Resume', tip: ownerTip)),
                  PopupMenuItem(value: 'rename', enabled: widget.owner, child: _MenuRow(Icons.edit_rounded, 'Rename', tip: ownerTip)),
                  PopupMenuItem(value: 'delete', enabled: widget.owner, child: _MenuRow(Icons.delete_outline_rounded, 'Delete', danger: true, tip: ownerTip)),
                ],
              ),
            ]),
            const SizedBox(height: 6),
            Wrap(spacing: 14, runSpacing: 4, children: [
              _Meta(Icons.check_circle_outline_rounded, '${asInt(r['successCount'])} ok'),
              _Meta(Icons.error_outline_rounded, '${asInt(r['failureCount'])} failed'),
              _Meta(Icons.schedule_rounded, 'used ${fmtAgo(r['lastUsedAt'])}'),
              _Meta(Icons.low_priority_rounded, 'priority ${asInt(r['priority'])}'),
            ]),
            if (error != null && error.isNotEmpty) ...[
              const SizedBox(height: 6),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _showError = !_showError),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    const Icon(Icons.report_gmailerrorred_rounded, size: 16, color: Brand.red),
                    const SizedBox(width: 6),
                    Text('Last error ${fmtAgo(r['lastErrorAt'])}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Brand.red)),
                    AnimatedRotation(turns: _showError ? 0.5 : 0, duration: const Duration(milliseconds: 220), child: const Icon(Icons.expand_more_rounded, size: 18, color: Brand.red)),
                  ]),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                child: _showError
                    ? Padding(padding: const EdgeInsets.only(bottom: 4, right: 8), child: SelectableText(error, style: mono(context, size: 12, color: ac.muted)))
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _EnvRow extends StatelessWidget {
  const _EnvRow({required this.env});
  final Map<String, dynamic> env;
  @override
  Widget build(BuildContext context) {
    final ac = context.ac;
    final configured = env['configured'] == true;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: ac.border, style: BorderStyle.solid), color: ac.ink.withValues(alpha: 0.03)),
      child: Row(children: [
        Icon(Icons.dns_rounded, size: 18, color: ac.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('Environment key · last fallback', style: TextStyle(fontWeight: FontWeight.w700)),
            if (configured) Text('${env['keyHint'] ?? ''}', style: mono(context, size: 12.5, color: ac.muted)),
            if (configured)
              _StatusChip(status: '${env['status'] ?? 'active'}', enabled: true, isActive: env['isActive'] == true, cooldownUntil: env['cooldownUntil'])
            else
              const StatusChip('Not set', icon: Icons.remove_circle_outline_rounded),
          ]),
        ),
        Tooltip(message: 'Set on the server (Render → Environment). Read-only here.', child: Icon(Icons.lock_outline_rounded, size: 16, color: ac.faint)),
      ]),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: context.ac.faint),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontSize: 12, color: context.ac.muted)),
      ]);
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.text, {this.danger = false, this.tip = ''});
  final IconData icon;
  final String text, tip;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final row = Row(children: [Icon(icon, size: 18, color: danger ? Brand.red : null), const SizedBox(width: 10), Text(text, style: TextStyle(color: danger ? Brand.red : null))]);
    return tip.isEmpty ? row : Tooltip(message: tip, child: row);
  }
}

class _AddKeyDialog extends StatefulWidget {
  const _AddKeyDialog({required this.api, required this.provider, required this.label});
  final AdminApi api;
  final String provider, label;
  @override
  State<_AddKeyDialog> createState() => _AddKeyDialogState();
}

class _AddKeyDialogState extends State<_AddKeyDialog> {
  final _name = TextEditingController();
  final _key = TextEditingController();
  bool _hidden = true;
  bool _makeActive = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.post('/server-keys', {
        'provider': widget.provider,
        'label': _name.text.trim(),
        'apiKey': _key.text.trim(),
        'makeActive': _makeActive,
      });
      showOk('${widget.label} key added and tested.');
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      // 422 = the provider rejected the key during the test; show why, inline.
      setState(() => _error = e.elevationRequired ? 'Authenticator code not confirmed.' : e.friendly);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _name.text.trim().isNotEmpty && _key.text.trim().length >= 10 && !_busy;
    return AlertDialog(
      icon: const InkTile(icon: Icons.key_rounded, size: 44, radius: 14),
      title: Text('Add ${widget.label} key'),
      content: SizedBox(
        width: 440,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('The key is tested with ${widget.label} first, then stored encrypted. Only a short hint is ever shown again.', style: TextStyle(color: context.ac.muted, fontSize: 13)),
          const SizedBox(height: 14),
          TextField(controller: _name, autofocus: true, maxLength: 60, decoration: const InputDecoration(labelText: 'Label', hintText: 'Backup 2'), onChanged: (_) => setState(() {})),
          const SizedBox(height: 6),
          TextField(
            controller: _key,
            obscureText: _hidden,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'API key',
              suffixIcon: IconButton(
                tooltip: _hidden ? 'Show key' : 'Hide key',
                icon: Icon(_hidden ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                onPressed: () => setState(() => _hidden = !_hidden),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 4),
          CheckboxListTile(
            value: _makeActive,
            onChanged: (v) => setState(() => _makeActive = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Make active now'),
            subtitle: const Text('Otherwise it waits on standby until the keys above it fail.'),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            child: _error == null
                ? const SizedBox(width: double.infinity)
                : Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Brand.red.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: Brand.red.withValues(alpha: 0.35))),
                    child: Text(_error!, style: const TextStyle(color: Brand.red, fontSize: 13)),
                  ),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          onPressed: ready ? _save : null,
          child: _busy ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: context.ac.inverse)) : const Text('Test and add'),
        ),
      ],
    );
  }
}
