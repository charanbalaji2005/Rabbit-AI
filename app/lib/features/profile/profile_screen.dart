import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/dot_face.dart';
import '../../widgets/common.dart';
import '../auth/auth_repository.dart';
import 'profile_repository.dart';
import '../update/update_service.dart';
import '../chat/chat_lock.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';

const _countries = [
  'Australia', 'Bangladesh', 'Brazil', 'Canada', 'China', 'Egypt', 'France', 'Germany', 'India', 'Indonesia', 'Ireland', 'Italy',
  'Japan', 'Kenya', 'Malaysia', 'Mexico', 'Nepal', 'Netherlands', 'New Zealand', 'Nigeria', 'Pakistan', 'Philippines', 'Poland',
  'Portugal', 'Saudi Arabia', 'Singapore', 'South Africa', 'South Korea', 'Spain', 'Sri Lanka', 'Sweden', 'Switzerland', 'Thailand',
  'Turkey', 'United Arab Emirates', 'United Kingdom', 'United States', 'Vietnam',
];

const _languages = [
  'Arabic', 'Bengali', 'Chinese', 'Dutch', 'English', 'French', 'German', 'Gujarati', 'Hindi', 'Indonesian', 'Italian', 'Japanese',
  'Kannada', 'Korean', 'Malayalam', 'Marathi', 'Persian', 'Polish', 'Portuguese', 'Punjabi', 'Russian', 'Spanish', 'Swahili', 'Tamil',
  'Telugu', 'Thai', 'Turkish', 'Urdu', 'Vietnamese',
];

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    return DefaultTabController(
      length: 2,
      child: NestedScrollView(
        headerSliverBuilder: (context, _) => [
          SliverToBoxAdapter(
            child: PageBody(
              maxWidth: 640,
              child: PageTitle('Profile & Settings', onBack: () => context.canPop() ? context.pop() : context.go('/app')),
            ),
          ),
          const SliverToBoxAdapter(child: PageBody(maxWidth: 640, child: TabBar(tabs: [Tab(text: 'Account'), Tab(text: 'Workspace')]))),
        ],
        body: profile.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ErrorView(message: errorText(e), onRetry: () => ref.invalidate(profileProvider)),
          data: (p) => TabBarView(children: [
            SingleChildScrollView(child: PageBody(maxWidth: 640, child: _AccountTab(profile: p))),
            SingleChildScrollView(child: PageBody(maxWidth: 640, child: _WorkspaceTab(profile: p))),
          ]),
        ),
      ),
    );
  }
}

class _AccountTab extends ConsumerStatefulWidget {
  const _AccountTab({required this.profile});
  final ProfileData profile;
  @override
  ConsumerState<_AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends ConsumerState<_AccountTab> {
  late final _name = TextEditingController(text: widget.profile.name);
  late final _website = TextEditingController(text: widget.profile.website ?? '');
  late final _linkedin = TextEditingController(text: widget.profile.linkedin ?? '');
  late String? _country = widget.profile.country;
  late List<String> _langs = [...widget.profile.languages];
  late String? _avatar = widget.profile.avatarData;
  final _form = GlobalKey<FormState>();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _website.dispose();
    _linkedin.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'], withData: true);
    final f = r?.files.single;
    if (f == null || f.bytes == null || !mounted) return;
    if (f.size > 140 * 1024) {
      showSnack(context, 'Choose an image under 140 KB.');
      return;
    }
    final ext = f.extension?.toLowerCase();
    final mime = ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
    setState(() => _avatar = 'data:$mime;base64,${base64Encode(f.bytes!)}');
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await ref.read(apiProvider).patch('/v1/profile', {
        'name': _name.text.trim(),
        'website': _website.text.trim(),
        'country': _country,
        'languages': _langs,
        'linkedin': _linkedin.text.trim(),
        'avatarData': _avatar,
      });
      ref.read(authControllerProvider.notifier).updateName(_name.text.trim());
      ref.invalidate(profileProvider);
      if (mounted) showSnack(context, 'Profile saved.');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _pickOne(String title, List<String> options) => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          builder: (ctx, scroll) => ListView(controller: scroll, children: [
            Padding(padding: const EdgeInsets.all(16), child: Text(title, style: Theme.of(ctx).textTheme.titleMedium)),
            for (final o in options) ListTile(title: Text(o), onTap: () => Navigator.pop(ctx, o)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final user = ref.watch(authControllerProvider).valueOrNull;
    const gap = SizedBox(height: 18);
    return Form(
      key: _form,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 24),
        Text('Profile Details', style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w400)),
        const SizedBox(height: 18),
        Row(children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 380),
            switchInCurve: Curves.easeOutBack,
            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: c)),
            child: NxAvatar(key: ValueKey(_avatar ?? 'seed'), initial: user?.initial ?? '?', dataUri: _avatar, seed: user?.id, size: 100),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextButton.icon(
                onPressed: () => setState(() => _avatar = AgentAvatarSpec.random(AgentAvatarSpec.parse(_avatar)).value),
                icon: const Icon(Icons.shuffle_rounded, size: 18),
                label: const Text('Random AI avatar'),
              ),
              TextButton.icon(onPressed: _pickAvatar, icon: const Icon(Icons.upload_rounded, size: 18), label: const Text('Upload image')),
              if (_avatar != null) TextButton(onPressed: () => setState(() => _avatar = null), child: Text('Reset', style: TextStyle(color: nx.muted))),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        Text('Pick an AI agent', style: TextStyle(color: nx.muted, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        SizedBox(
          height: 64,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: AgentAvatarSpec.gallery.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final spec = AgentAvatarSpec.gallery[i];
              final selected = _avatar == spec.value;
              return LiquidPressable(
                radius: 999,
                onTap: () => setState(() => _avatar = spec.value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: selected ? nx.ink : Colors.transparent, width: 2)),
                  child: AgentAvatar(spec: spec, size: 52),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        Text('Save to keep your new picture.', style: TextStyle(color: nx.faint, fontSize: 12)),
        gap,
        TextFormField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Enter your name' : null,
        ),
        gap,
        TextFormField(initialValue: widget.profile.email, enabled: false, decoration: const InputDecoration(labelText: 'Email')),
        gap,
        TextFormField(
          controller: _website,
          decoration: const InputDecoration(labelText: 'Personal website', hintText: 'https://'),
          keyboardType: TextInputType.url,
          validator: (v) => (v ?? '').isEmpty || RegExp(r'^https?://').hasMatch(v!) ? null : 'Start with https://',
        ),
        gap,
        _ChipField(
          label: 'Country',
          values: _country == null ? const [] : [_country!],
          onAdd: () async {
            final c = await _pickOne('Country', _countries);
            if (c != null) setState(() => _country = c);
          },
          onRemove: (_) => setState(() => _country = null),
        ),
        gap,
        _ChipField(
          label: 'Languages',
          values: _langs,
          onAdd: () async {
            final l = await _pickOne('Add a language', _languages.where((l) => !_langs.contains(l)).toList());
            if (l != null && _langs.length < 10) setState(() => _langs = [..._langs, l]);
          },
          onRemove: (l) => setState(() => _langs = _langs.where((x) => x != l).toList()),
        ),
        gap,
        TextFormField(
          controller: _linkedin,
          decoration: InputDecoration(
            labelText: 'LinkedIn username',
            prefixIcon: Padding(
              padding: const EdgeInsets.all(12),
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: nx.inverse, borderRadius: BorderRadius.circular(4)),
                child: Text('in', style: TextStyle(color: nx.onInverse, fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            ),
          ),
          validator: (v) => RegExp(r'^[A-Za-z0-9\-_%]{0,100}$').hasMatch(v ?? '') ? null : 'Use just your username',
        ),
        const SizedBox(height: 28),
        LoadingButton(label: 'Save changes', loading: _saving, onPressed: _save),
        const SizedBox(height: 48),
      ]),
    );
  }
}

/// Outlined field showing removable chips with a dropdown affordance, like the reference.
class _ChipField extends StatelessWidget {
  const _ChipField({required this.label, required this.values, required this.onAdd, required this.onRemove});
  final String label;
  final List<String> values;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onAdd,
        borderRadius: BorderRadius.circular(6),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            floatingLabelBehavior: values.isEmpty ? FloatingLabelBehavior.auto : FloatingLabelBehavior.always,
            suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded),
          ),
          isEmpty: values.isEmpty,
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            for (final v in values)
              InputChip(
                label: Text(v),
                onDeleted: () => onRemove(v),
                deleteButtonTooltipMessage: 'Remove $v',
                shape: const StadiumBorder(),
                backgroundColor: context.nx.surface,
              ),
          ]),
        ),
      );
}

class _WorkspaceTab extends ConsumerWidget {
  const _WorkspaceTab({required this.profile});
  final ProfileData profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nx = context.nx;
    final mode = ref.watch(themeModeProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 24),
      Text('App updates', style: context.text.titleMedium),
      const SizedBox(height: 10),
      const UpdateCard(),
      const SizedBox(height: 24),
      Text('Appearance', style: context.text.titleMedium),
      const SizedBox(height: 10),
      SegmentedButton<ThemeMode>(
        segments: const [
          ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
          ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
          ButtonSegment(value: ThemeMode.system, label: Text('System')),
        ],
        selected: {mode},
        onSelectionChanged: (s) => ref.read(themeModeProvider.notifier).set(s.first),
      ),
      const SizedBox(height: 22),
      Text('Background', style: context.text.titleMedium),
      const SizedBox(height: 10),
      SegmentedButton<Backdrop>(
        segments: const [
          ButtonSegment(value: Backdrop.offWhite, label: Text('White')),
          ButtonSegment(value: Backdrop.mist, label: Text('Mist')),
        ],
        selected: {ref.watch(backdropProvider)},
        onSelectionChanged: (s) => ref.read(backdropProvider.notifier).set(s.first),
      ),
      const SizedBox(height: 22),
      Text('Liquid Glass', style: context.text.titleMedium),
      const SizedBox(height: 10),
      SegmentedButton<GlassMode>(
        segments: const [
          ButtonSegment(value: GlassMode.clear, label: Text('Clear')),
          ButtonSegment(value: GlassMode.tinted, label: Text('Tinted')),
          ButtonSegment(value: GlassMode.off, label: Text('Reduce transparency')),
        ],
        selected: {ref.watch(glassModeProvider)},
        onSelectionChanged: (s) => ref.read(glassModeProvider.notifier).set(s.first),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text('Clear is the most see-through. Tinted is more frosted for legibility. Reduce transparency uses solid surfaces and saves battery.', style: TextStyle(color: nx.muted, fontSize: 12.5)),
      ),
      const SizedBox(height: 24),
      Text('Chat lock', style: context.text.titleMedium),
      const SizedBox(height: 6),
      const _ChatLockSettings(),
      const SizedBox(height: 28),
      Text('Workspace', style: context.text.titleMedium),
      const SizedBox(height: 6),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.smart_toy_outlined),
        title: Text('${profile.agents} agents'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.go('/agents'),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.psychology_alt_outlined),
        title: const Text('Memory'),
        subtitle: const Text('What Rabbit AI remembers about you'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.go('/memory'),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.key_rounded),
        title: Text('${profile.keys} provider keys connected'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.go('/keys'),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.history_rounded),
        title: Text('${profile.conversations} chats'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.go('/history'),
      ),
      const SizedBox(height: 20),
      Text('Email', style: context.text.titleMedium),
      const _EmailPrefs(),
      const SizedBox(height: 20),
      Text('Privacy', style: context.text.titleMedium),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Privacy Policy'), trailing: const Icon(Icons.open_in_new_rounded, size: 18), onTap: () => context.push('/privacy')),
      ListTile(contentPadding: EdgeInsets.zero, title: const Text('Terms of Service'), trailing: const Icon(Icons.open_in_new_rounded, size: 18), onTap: () => context.push('/terms')),
      const SizedBox(height: 20),
      Text('Account', style: context.text.titleMedium),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.logout_rounded),
        title: const Text('Log out'),
        onTap: () async {
          if (await confirmDialog(context, title: 'Log out?', message: 'You’ll need to log in again to reach your agents.', confirmLabel: 'Log out')) {
            await ref.read(authControllerProvider.notifier).signOut();
          }
        },
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.delete_forever_outlined, color: nx.danger),
        title: Text('Delete account', style: TextStyle(color: nx.danger)),
        subtitle: const Text('Permanently deletes your agents, chats, memories, keys and API keys.'),
        onTap: () => showLiquidDialog<void>(context: context, builder: (_) => const _DeleteAccountDialog()),
      ),
      const SizedBox(height: 48),
    ]);
  }
}

class _DeleteAccountDialog extends ConsumerStatefulWidget {
  const _DeleteAccountDialog();
  @override
  ConsumerState<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends ConsumerState<_DeleteAccountDialog> {
  final _c = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Delete your account?'),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('This can’t be undone. Every agent, chat, memory, provider key and agent API key is deleted immediately. Type DELETE to confirm.'),
            const SizedBox(height: 14),
            TextField(controller: _c, autofocus: true, onChanged: (_) => setState(() {})),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.nx.danger),
            onPressed: _c.text != 'DELETE' || _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    try {
                      await ref.read(authControllerProvider.notifier).deleteAccount();
                    } catch (e) {
                      if (context.mounted) showSnack(context, errorText(e));
                      if (mounted) setState(() => _busy = false);
                    }
                  },
            child: const Text('Delete account'),
          ),
        ],
      );
}


class _ChatLockSettings extends ConsumerStatefulWidget {
  const _ChatLockSettings();
  @override
  ConsumerState<_ChatLockSettings> createState() => _ChatLockSettingsState();
}

class _ChatLockSettingsState extends ConsumerState<_ChatLockSettings> {
  late Future<(bool, bool)> _state = _read();
  Future<(bool, bool)> _read() async {
    final l = ref.read(chatLockProvider);
    return (await l.hasPin(), await l.biometricsEnabled());
  }

  void _reload() => setState(() => _state = _read());

  Future<String?> _askPin(String title) {
    final c = TextEditingController();
    return showLiquidDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, obscureText: true, keyboardType: TextInputType.number, maxLength: 8, decoration: const InputDecoration(labelText: 'Current PIN')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Continue')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<(bool, bool)>(
        future: _state,
        builder: (context, snap) {
          if (!snap.hasData) return const ShimmerBars(lines: 2);
          final (hasPin, bio) = snap.data!;
          final lock = ref.read(chatLockProvider);
          if (!hasPin) {
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const LiquidIcon(Icons.lock_outline_rounded),
              title: const Text('Set a chat lock PIN'),
              subtitle: const Text('Lock private chats so they’re hidden and need your PIN or fingerprint to open.'),
              onTap: () async {
                await setupPin(context, ref);
                _reload();
              },
            );
          }
          return Column(children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: bio,
              title: const Text('Unlock with fingerprint / Face ID'),
              subtitle: const Text('Your PIN stays in this device’s secure keychain.'),
              onChanged: (v) async {
                if (v) {
                  final pin = await _askPin('Enable biometric unlock');
                  if (pin == null || pin.isEmpty) return;
                  try {
                    await lock.unlock(pin);
                    await lock.setBiometrics(pin);
                  } catch (e) {
                    if (context.mounted) showSnack(context, errorText(e));
                  }
                } else {
                  await lock.setBiometrics(null);
                }
                _reload();
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const LiquidIcon(Icons.password_rounded),
              title: const Text('Change PIN'),
              onTap: () async {
                final current = await _askPin('Change PIN');
                if (current == null || current.isEmpty || !context.mounted) return;
                try {
                  await lock.unlock(current);
                  if (context.mounted && await setupPin(context, ref)) {
                    if (bio) await lock.setBiometrics(null);
                    if (context.mounted) showSnack(context, 'PIN changed.');
                  }
                } catch (e) {
                  if (context.mounted) showSnack(context, errorText(e));
                }
                _reload();
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: LiquidIcon(Icons.lock_reset_rounded, color: context.nx.danger),
              title: Text('Remove PIN and unlock all chats', style: TextStyle(color: context.nx.danger)),
              onTap: () async {
                final pin = await _askPin('Remove chat lock');
                if (pin == null || pin.isEmpty) return;
                try {
                  await lock.removePin(pin);
                  if (context.mounted) showSnack(context, 'Chat lock removed.');
                } catch (e) {
                  if (context.mounted) showSnack(context, errorText(e));
                }
                _reload();
              },
            ),
          ]);
        },
      );
}

/// Product-update emails (account and security emails are always sent).
class _EmailPrefs extends ConsumerStatefulWidget {
  const _EmailPrefs();
  @override
  ConsumerState<_EmailPrefs> createState() => _EmailPrefsState();
}

class _EmailPrefsState extends ConsumerState<_EmailPrefs> {
  bool? _updates;

  @override
  void initState() {
    super.initState();
    ref.read(apiProvider).get('/v1/email-preferences').then((r) {
      if (mounted) setState(() => _updates = (r as Map)['updates'] as bool? ?? true);
    }).catchError((_) {
      if (mounted) setState(() => _updates = true);
    });
  }

  Future<void> _set(bool v) async {
    final before = _updates;
    setState(() => _updates = v);
    try {
      await ref.read(apiProvider).put('/v1/email-preferences', {'updates': v});
      if (mounted) showSnack(context, v ? 'You’ll get product updates by email.' : 'Product update emails turned off.');
    } catch (e) {
      if (mounted) {
        setState(() => _updates = before);
        showSnack(context, errorText(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) => _updates == null
      ? const ShimmerBars(lines: 1)
      : ListTile(
          contentPadding: EdgeInsets.zero,
          leading: LiquidIcon(Icons.campaign_outlined, active: _updates!),
          title: const Text('Product update emails'),
          subtitle: const Text('New features and announcements. Account and security emails are always sent.'),
          trailing: LiquidSwitch(value: _updates!, onChanged: _set),
          onTap: () => _set(!_updates!),
        );
}
