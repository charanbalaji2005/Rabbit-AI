import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/dot_face.dart';
import '../agents/agents_repository.dart';
import '../local/local_llm.dart';
import 'chat_controller.dart';

Future<ChatTarget?> showTargetPicker(BuildContext context, {ChatTarget? current, bool offlineOnly = false}) => showModalBottomSheet<ChatTarget>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TargetPicker(current: current, offlineOnly: offlineOnly),
    );

class _TargetPicker extends ConsumerStatefulWidget {
  const _TargetPicker({this.current, this.offlineOnly = false});
  final ChatTarget? current;
  final bool offlineOnly;
  @override
  ConsumerState<_TargetPicker> createState() => _TargetPickerState();
}

class _TargetPickerState extends ConsumerState<_TargetPicker> {
  String _q = '';

  bool _match(String s) => _q.isEmpty || s.toLowerCase().contains(_q.toLowerCase());

  @override
  void initState() {
    super.initState();
    LocalLlm.instance.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final local = ref.watch(localLlmProvider);
    final agents = widget.offlineOnly ? const AsyncValue<List<Agent>>.data([]) : ref.watch(agentsListProvider);
    final catalog = widget.offlineOnly ? null : ref.watch(catalogProvider);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: TextField(
            autofocus: false,
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(
              hintText: 'Search agents and models',
              prefixIcon: const Icon(Icons.search_rounded),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: nx.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: nx.border)),
            ),
          ),
        ),
        Expanded(
          child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
            ..._onDevice(context, local),
            if (!widget.offlineOnly) _header(context, 'Your agents', 'They remember, use your knowledge and learn from feedback.'),
            ...agents.when(
              loading: () => [const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))],
              error: (e, _) => [ListTile(title: Text(errorText(e)))],
              data: (list) => [
                for (final a in list.where((a) => _match(a.name) || _match(a.description)))
                  ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    selected: widget.current?.agentId == a.id,
                    selectedTileColor: nx.raised,
                    leading: DotFaceAvatar(palette: DotPalette.of(a.color), size: 40, style: AvatarStyle.of(a.avatarStyle)),
                    title: Text(a.name),
                    subtitle: Text('${a.model} · ${a.memoryCount} memories', maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(context, ChatTarget.agent(a)),
                  ),
                if (!widget.offlineOnly)
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  leading: CircleAvatar(backgroundColor: nx.raised, child: Icon(Icons.add_rounded, color: nx.ink)),
                  title: const Text('Create an agent'),
                  onTap: () {
                    Navigator.pop(context);
                    context.go('/agents/new');
                  },
                ),
              ],
            ),
            if (catalog != null) ...[
            const SizedBox(height: 8),
            _header(context, 'Cloud models', 'Need a connection. Chat directly with a model; nothing is learned.'),
            ...catalog.when(
              loading: () => [const SizedBox.shrink()],
              error: (e, _) => [ListTile(title: Text(errorText(e)))],
              data: (cat) => [
                if (cat.free.enabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: Text(
                      cat.free.remaining > 0
                          ? '${cat.free.remaining} of ${cat.free.dailyLimit} free messages left today'
                          : 'Free messages are used up for today. They reset at midnight UTC.',
                      style: TextStyle(color: cat.free.remaining > 0 ? NxColors.accentLavender : nx.danger, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                for (final p in cat.providers)
                  if (cat.models.any((m) => m.provider == p.id && (_match(m.name) || _match(p.label)))) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 4),
                      child: Row(children: [
                        Text(p.label, style: TextStyle(fontWeight: FontWeight.w600, color: nx.muted)),
                        const Spacer(),
                        if (!p.configured && p.id != 'free')
                          TextButton(
                            onPressed: () {
                              Navigator.pop(context);
                              context.go(p.id == 'anthropic' ? '/connect/claude' : '/keys');
                            },
                            child: Text(p.id == 'anthropic' ? 'Connect Claude' : (p.requiresKey ? 'Add key' : 'Not enabled')),
                          ),
                      ]),
                    ),
                    for (final m in cat.models.where((m) => m.provider == p.id && (_match(m.name) || _match(p.label))))
                      ListTile(
                        enabled: m.available,
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        selected: widget.current?.agentId == null && widget.current?.model == m.id,
                        selectedTileColor: nx.raised,
                        title: Text(m.name),
                        subtitle: Text(m.available ? m.description : 'Unavailable: add your ${p.label} key'),
                        trailing: m.capabilities.contains('reasoning') ? const Icon(Icons.psychology_alt_outlined, size: 18) : null,
                        onTap: () => Navigator.pop(context, ChatTarget.model(m)),
                      ),
                  ],
              ],
            ),
            ],
          ]),
        ),
      ]),
    );
  }

  /// Compressed models bundled in the APK. They run on the phone's CPU with no network.
  List<Widget> _onDevice(BuildContext context, LocalLlm local) {
    if (!local.platformSupported) return const [];
    final nx = context.nx;
    final st = local.status;
    if (st == null) return [_header(context, 'On this phone', 'Checking the on-device model…')];
    final models = st.usable.where((m) => _match(m.name) || _match('offline on-device phone')).toList();
    final stats = local.lastStats;
    final ramGb = st.totalRamBytes / (1 << 30);
    return [
      _header(
        context,
        'On this phone',
        st.supported
            ? 'Works offline. Built into the app, runs on your phone’s CPU and RAM. Nothing leaves your device.'
            : (st.unsupportedReason ?? 'On-device AI isn’t supported on this phone.'),
      ),
      if (st.supported && st.usable.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Text('No model is bundled in this build.', style: TextStyle(color: nx.danger, fontSize: 13)),
        ),
      for (final m in models)
        ListTile(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          selected: widget.current?.isLocal == true && widget.current?.model == m.id,
          selectedTileColor: nx.raised,
          leading: CircleAvatar(
            backgroundColor: nx.raised,
            child: local.loadingId == m.id || local.preparingId == m.id
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(Icons.phone_android_rounded, color: m.loaded ? NxColors.accentLavender : nx.ink),
          ),
          title: Text(m.name),
          subtitle: Text(
            [
              m.subtitle,
              if (local.preparingId == m.id && local.prepareProgress != null) 'unpacking ${(local.prepareProgress! * 100).round()}%'
              else if (local.loadingId == m.id) 'loading'
              else if (m.loaded) 'ready',
              if (m.minRamGb > 0 && ramGb > 0 && ramGb + 0.5 < m.minRamGb) 'may be slow: needs ~${m.minRamGb} GB RAM',
              if (m.description.isNotEmpty) m.description,
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: _OfflineChip(color: NxColors.accentLavender),
          onTap: () {
            LocalLlm.instance.setPreferred(m.id);
            Navigator.pop(context, ChatTarget.local(m));
          },
          onLongPress: m.downloadable ? () => _confirmDelete(context, m) : null,
        ),
      if (st.supported && st.downloadable.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
          child: Text('Download more models', style: context.text.titleSmall),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Text('One-time download (Wi-Fi recommended). After that they work offline like the built-in ones.',
              style: TextStyle(color: nx.muted, fontSize: 12.5)),
        ),
        for (final m in st.downloadable.where((m) => _match(m.name) || _match('download offline on-device phone')))
          _downloadTile(context, local, m, ramGb),
      ],
      if (st.supported && st.usable.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 8, 6),
          child: Row(children: [
            Expanded(
              child: Text(
                stats == null
                    ? 'Speed is measured on your phone after the first reply.'
                    : 'Last reply: ${stats.tokensPerSecond.toStringAsFixed(1)} tokens/s · ${stats.genTokens} tokens',
                style: TextStyle(color: nx.muted, fontSize: 12.5),
              ),
            ),
            FutureBuilder<String>(
              future: LocalLlm.instance.profile(),
              builder: (context, snap) => PopupMenuButton<String>(
                tooltip: 'Performance',
                initialValue: snap.data,
                onSelected: (p) async {
                  await LocalLlm.instance.setProfile(p);
                  if (mounted) setState(() {});
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'adaptive', child: Text('Adaptive (battery, heat aware)')),
                  PopupMenuItem(value: 'eco', child: Text('Eco: least battery')),
                  PopupMenuItem(value: 'balanced', child: Text('Balanced')),
                  PopupMenuItem(value: 'performance', child: Text('Performance: fastest')),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.speed_rounded, size: 16, color: nx.muted),
                    const SizedBox(width: 4),
                    Text(_profileLabel(snap.data ?? 'adaptive'), style: TextStyle(color: nx.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Icon(Icons.arrow_drop_down_rounded, size: 18, color: nx.muted),
                  ]),
                ),
              ),
            ),
          ]),
        ),
      const SizedBox(height: 6),
    ];
  }

  Widget _downloadTile(BuildContext context, LocalLlm local, LocalModel m, double ramGb) {
    final nx = context.nx;
    final active = local.isDownloading(m.id) || m.downloading;
    final progress = local.downloadProgress[m.id];
    final received = local.downloadReceived[m.id] ?? m.downloadedBytes;
    final error = local.downloadErrors[m.id];
    final status = active
        ? (progress == null
            ? 'Starting download…'
            : 'Downloading ${(progress * 100).round()}% · ${formatBytes(received)} of ${formatBytes(m.sizeBytes)}')
        : error ?? (m.downloadedBytes > 0 ? 'Paused at ${formatBytes(m.downloadedBytes)} of ${formatBytes(m.sizeBytes)}' : null);
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: CircleAvatar(
        backgroundColor: nx.raised,
        child: active
            ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, value: progress))
            : Icon(Icons.download_rounded, color: nx.ink),
      ),
      title: Text(m.name),
      subtitle: Text(
        [
          status ?? m.subtitle,
          if (m.minRamGb > 0 && ramGb > 0 && ramGb + 0.5 < m.minRamGb) 'may be slow: needs ~${m.minRamGb} GB RAM',
          if (m.description.isNotEmpty) m.description,
        ].join(' · '),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: error != null && !active ? TextStyle(color: nx.danger) : null,
      ),
      trailing: active
          ? IconButton(tooltip: 'Pause download', icon: const Icon(Icons.pause_rounded), onPressed: () => local.cancelDownload(m.id))
          : IconButton(
              tooltip: m.downloadedBytes > 0 ? 'Resume download' : 'Download ${formatBytes(m.sizeBytes)}',
              icon: Icon(m.downloadedBytes > 0 ? Icons.play_arrow_rounded : Icons.download_rounded),
              onPressed: () => _startDownload(m),
            ),
      onTap: active ? null : () => _startDownload(m),
    );
  }

  void _startDownload(LocalModel m) {
    // Errors (no space, network, checksum) are shown in the tile from LocalLlm.downloadErrors.
    LocalLlm.instance.download(m.id).then((_) {}, onError: (_) {});
  }

  Future<void> _confirmDelete(BuildContext context, LocalModel m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${m.name}?'),
        content: Text('This frees ${formatBytes(m.sizeBytes)} on your phone. You can download it again any time.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await LocalLlm.instance.deleteExtracted(m.id);
  }

  static String _profileLabel(String p) => switch (p) {
        'eco' => 'Eco',
        'balanced' => 'Balanced',
        'performance' => 'Performance',
        _ => 'Adaptive',
      };

  Widget _header(BuildContext context, String title, String sub) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: context.text.titleMedium),
          Text(sub, style: TextStyle(color: context.nx.muted, fontSize: 13)),
        ]),
      );
}

class _OfflineChip extends StatelessWidget {
  const _OfflineChip({required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(999)),
        child: Text('Offline', style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );
}
