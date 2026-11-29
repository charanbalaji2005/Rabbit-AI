import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'dashboard_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int _rev = 0;

  @override
  Widget build(BuildContext context) {
    final api = ref.watch(apiProvider);
    final owner = ref.watch(sessionProvider).admin?.isOwner ?? false;
    return PageScroll(maxWidth: 900, children: [
      const PageHeader('Settings', subtitle: 'Live switches for the Rabbit AI service. Saving needs your authenticator code.'),
      if (!owner) const Reveal(child: GlassCard(child: Row(children: [Icon(Icons.lock_rounded, color: Brand.amber), SizedBox(width: 10), Expanded(child: Text('Only the owner can change settings. You can view them.'))]))),
      if (!owner) const SizedBox(height: 14),
      AsyncView<Map<String, dynamic>>(
        deps: _rev,
        load: () async => (await api.get('/settings') as Map).cast<String, dynamic>(),
        builder: (context, d, _) => _SettingsForm(
          key: ValueKey(_rev),
          settings: (d['settings'] as Map? ?? const {}).cast<String, dynamic>(),
          defaults: (d['defaults'] as Map? ?? const {}).cast<String, dynamic>(),
          editable: owner,
          api: api,
          onSaved: () => setState(() => _rev++),
        ),
      ),
    ]);
  }
}

class _SettingsForm extends StatefulWidget {
  const _SettingsForm({super.key, required this.settings, required this.defaults, required this.editable, required this.api, required this.onSaved});
  final Map<String, dynamic> settings, defaults;
  final bool editable;
  final AdminApi api;
  final VoidCallback onSaved;
  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  late bool _maintenance = widget.settings['maintenanceMode'] == true;
  late final _message = TextEditingController(text: '${widget.settings['maintenanceMessage'] ?? ''}');
  late bool _registration = widget.settings['registrationOpen'] != false;
  late bool _customLimit = widget.settings['freeDailyMessages'] != null;
  late final _limit = TextEditingController(text: widget.settings['freeDailyMessages']?.toString() ?? '${widget.defaults['freeDailyMessages'] ?? 50}');
  bool _busy = false;

  @override
  void dispose() {
    _message.dispose();
    _limit.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final limit = int.tryParse(_limit.text.trim());
    if (_customLimit && (limit == null || limit < 0)) {
      showErr('Enter a whole number of free messages (0 disables the free tier).');
      return;
    }
    if (_maintenance && widget.settings['maintenanceMode'] != true) {
      if (!await confirmAction(context, title: 'Turn on maintenance mode?', message: 'Every non-admin user gets the maintenance message instead of the app until you turn it off.', confirm: 'Turn on', danger: true)) return;
    }
    setState(() => _busy = true);
    final ok = await runAction(
      () => widget.api.put('/settings', {
        'maintenanceMode': _maintenance,
        'maintenanceMessage': _message.text.trim(),
        'registrationOpen': _registration,
        'freeDailyMessages': _customLimit ? limit : null,
      }),
      'Settings saved',
    );
    if (mounted) setState(() => _busy = false);
    if (ok) widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.editable;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Reveal(
        index: 1,
        child: SectionCard(
          title: 'Maintenance mode',
          icon: Icons.construction_rounded,
          trailing: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: _maintenance ? const StatusChip('ON', key: ValueKey(1), color: Brand.red) : const StatusChip('off', key: ValueKey(0)),
          ),
          child: Column(children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _maintenance,
              onChanged: e ? (v) => setState(() => _maintenance = v) : null,
              title: const Text('Pause the app for everyone except admins'),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 260),
              child: _maintenance
                  ? TextField(controller: _message, enabled: e, maxLines: 2, decoration: const InputDecoration(labelText: 'Message shown to users', hintText: 'We’re upgrading Rabbit AI. Back in a few minutes.'))
                  : const SizedBox(width: double.infinity),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 14),
      Reveal(
        index: 2,
        child: SectionCard(
          title: 'Registration',
          icon: Icons.person_add_alt_1_rounded,
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _registration,
            onChanged: e ? (v) => setState(() => _registration = v) : null,
            title: const Text('Allow new accounts to sign up'),
            subtitle: const Text('Existing users can always sign in.'),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Reveal(
        index: 3,
        child: SectionCard(
          title: 'Free tier',
          icon: Icons.bolt_rounded,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _customLimit,
              onChanged: e ? (v) => setState(() => _customLimit = v) : null,
              title: const Text('Override daily free messages per user'),
              subtitle: Text('Server default: ${widget.defaults['freeDailyMessages'] ?? '—'}'),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 260),
              child: _customLimit
                  ? SizedBox(
                      width: 220,
                      child: TextField(
                        controller: _limit,
                        enabled: e,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(labelText: 'Messages per user per day'),
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ]),
        ),
      ),
      const SizedBox(height: 18),
      if (e)
        Reveal(
          index: 4,
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: _busy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.save_rounded),
              label: const Text('Save settings'),
            ),
          ),
        ),
      const SizedBox(height: 8),
      Text('Changes are recorded in the audit log.', textAlign: TextAlign.right, style: TextStyle(color: context.ac.faint, fontSize: 12)),
    ]);
  }
}
