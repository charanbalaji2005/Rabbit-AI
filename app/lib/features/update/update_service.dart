import 'dart:convert';

import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/config.dart';
import '../../core/theme.dart';

/// A published release on GitHub (the APK is attached as an asset).
class AppRelease {
  const AppRelease({required this.version, required this.tag, required this.name, required this.notes, required this.apkUrl, required this.pageUrl, this.publishedAt});
  final String version, tag, name, notes, pageUrl;
  final String? apkUrl;
  final DateTime? publishedAt;
}

/// Compares dotted versions ("1.10.0" > "1.9.2"). Extra labels ("-early-access") are ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) => RegExp(r'\d+').allMatches(v.split(RegExp(r'[-+]')).first).map((m) => int.parse(m.group(0)!)).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

/// Newest GitHub release that has an APK, or null when offline / none published.
final latestReleaseProvider = FutureProvider<AppRelease?>((ref) async {
  final res = await http
      .get(Uri.parse('https://api.github.com/repos/${AppConfig.releasesRepo}/releases?per_page=10'), headers: {'Accept': 'application/vnd.github+json'})
      .timeout(const Duration(seconds: 10));
  if (res.statusCode != 200) return null;
  final list = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  AppRelease? best;
  for (final r in list) {
    if (r['draft'] == true) continue;
    final tag = (r['tag_name'] as String?) ?? '';
    final version = tag.replaceFirst(RegExp(r'^v'), '');
    final apk = ((r['assets'] as List?) ?? const []).cast<Map<String, dynamic>>().where((a) => (a['name'] as String? ?? '').endsWith('.apk')).firstOrNull;
    final rel = AppRelease(
      version: version,
      tag: tag,
      name: (r['name'] as String?) ?? tag,
      notes: (r['body'] as String?) ?? '',
      apkUrl: apk?['browser_download_url'] as String?,
      pageUrl: (r['html_url'] as String?) ?? '',
      publishedAt: DateTime.tryParse((r['published_at'] as String?) ?? ''),
    );
    if (best == null || compareVersions(rel.version, best.version) > 0) best = rel;
  }
  return best;
});

/// The newer release, or null when the installed app is current.
final availableUpdateProvider = FutureProvider<AppRelease?>((ref) async {
  final latest = await ref.watch(latestReleaseProvider.future);
  if (latest == null || compareVersions(latest.version, AppConfig.appVersion) <= 0) return null;
  return latest;
});

Future<void> openRelease(AppRelease r) => launchUrl(Uri.parse(r.apkUrl ?? r.pageUrl), mode: LaunchMode.externalApplication);

/// Settings card: "Update available" with that version's features, or "up to date".
class UpdateCard extends ConsumerWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nx = context.nx;
    final update = ref.watch(availableUpdateProvider);
    final latest = ref.watch(latestReleaseProvider).valueOrNull;
    Widget body;
    if (update.isLoading) {
      body = Row(children: [
        const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 12),
        Text('Checking for updates…', style: TextStyle(color: nx.muted)),
      ]);
    } else if (update.valueOrNull case final r?) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(gradient: NxColors.accentGradient, borderRadius: BorderRadius.circular(999)),
            child: const Text('NEW', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text('Update available: v${r.version}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 4),
        Text('You have v${AppConfig.appVersion}.', style: TextStyle(color: nx.muted, fontSize: 13)),
        if (r.notes.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Text("What's new", style: TextStyle(fontWeight: FontWeight.w700, color: nx.ink)),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: SingleChildScrollView(child: MarkdownBody(data: r.notes, onTapLink: (_, href, __) => href == null ? null : launchUrl(Uri.parse(href), mode: LaunchMode.externalApplication))),
          ),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(onPressed: () => openRelease(r), icon: const Icon(Icons.download_rounded), label: Text('Download v${r.version}')),
      ]);
    } else {
      body = Row(children: [
        Icon(Icons.verified_rounded, color: nx.success),
        const SizedBox(width: 10),
        Expanded(child: Text(update.hasError || latest == null ? 'Rabbit AI v${AppConfig.appVersion}' : "You're up to date (v${AppConfig.appVersion})")),
        TextButton(onPressed: () => ref.invalidate(latestReleaseProvider), child: const Text('Check')),
      ]);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: nx.surface, borderRadius: BorderRadius.circular(18), border: Border.all(color: update.valueOrNull != null ? NxColors.purple.withValues(alpha: 0.6) : nx.border)),
      child: body,
    );
  }
}
