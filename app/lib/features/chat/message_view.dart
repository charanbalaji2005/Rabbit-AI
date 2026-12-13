import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';
import '../../widgets/dot_face.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../../core/util.dart';
import '../local/offline_voice.dart';
import 'attachments.dart';
import 'chat_controller.dart';
import 'response_cards.dart';

final _attachmentRe = RegExp(r'\n\n<attachment name="([^"]*)">[\s\S]*?</attachment>');

class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.msg,
    required this.palette,
    required this.onRetry,
    required this.onFeedback,
    required this.isAgent,
    this.style = AvatarStyle.sphere,
  });

  final ChatMsg msg;
  final DotPalette palette;
  final VoidCallback onRetry;
  final void Function(int value) onFeedback;
  final bool isAgent;
  final AvatarStyle style;

  @override
  Widget build(BuildContext context) => Reveal(offset: 12, child: msg.isUser ? _user(context) : _assistant(context));

  Widget _user(BuildContext context) {
    final nx = context.nx;
    final match = _attachmentRe.firstMatch(msg.content);
    final text = msg.content.replaceAll(_attachmentRe, '');
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (match != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Chip(avatar: const Icon(Icons.description_outlined, size: 16), label: Text(match.group(1) ?? 'attachment')),
            ),
          if (msg.files.isNotEmpty)
            Wrap(alignment: WrapAlignment.end, children: [for (final f in msg.files) MessageFileChip(file: f)]),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(colors: [nx.inverse.withValues(alpha: 0.9), nx.inverse.withValues(alpha: 0.78)], begin: Alignment.topLeft, end: Alignment.bottomRight),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 14, offset: const Offset(0, 6))],
            ),
            child: SelectableText(text, style: TextStyle(fontSize: 15.5, height: 1.45, color: nx.onInverse)),
          ),
          Padding(padding: const EdgeInsets.only(top: 4, right: 6), child: Text(clockTime(msg.createdAt), style: TextStyle(fontSize: 11, color: nx.faint))),
        ]),
      ),
    );
  }

  Widget _assistant(BuildContext context) {
    final nx = context.nx;
    final mood = switch (msg.status) {
      'thinking' => FaceMood.thinking,
      'streaming' => FaceMood.speaking,
      'error' => FaceMood.error,
      _ => msg.feedback == 1 ? FaceMood.happy : FaceMood.idle,
    };
    // The 3D bot is only shown while the reply is being generated; once the output is
    // done it shrinks away and the answer takes the full width.
    final generating = msg.status == 'thinking' || msg.status == 'streaming';
    final canLike = msg.id != null && (msg.status == 'complete' || msg.status == 'stopped');
    return _LikeLayer(
      liked: msg.feedback == 1,
      onDoubleTap: canLike && msg.feedback != 1 ? () => onFeedback(1) : null,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AnimatedSize(
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        alignment: Alignment.centerLeft,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 380),
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.4, end: 1.0).animate(a), child: child)),
          child: generating
              ? Padding(
                  key: const ValueKey('bot'),
                  padding: const EdgeInsets.only(right: 10),
                  child: DotFaceAvatar(mood: mood, palette: palette, size: 38, style: style),
                )
              : const SizedBox(key: ValueKey('none'), width: 0, height: 0),
        ),
      ),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (msg.tool != null && msg.tool!.name == 'regenerate') _ToolChip(icon: Icons.autorenew_rounded, label: msg.tool!.modifier == null ? 'Regenerated' : 'Regenerated · ${msg.tool!.modifier}'),
          if (msg.sources?.searchQuery != null) _SearchCard(sources: msg.sources!, streaming: msg.status == 'thinking'),
          if (msg.sources?.repoQuery != null) RepoResultsCard(sources: msg.sources!),
          if (msg.sources != null && !msg.sources!.isEmpty) _SourcesRow(sources: msg.sources!),
          if ((msg.reasoning ?? '').isNotEmpty) _ReasoningCard(text: msg.reasoning!, live: msg.status == 'thinking'),
          if (msg.imagePath != null) _GeneratedImage(path: msg.imagePath!),
          if (msg.status == 'thinking')
            Padding(padding: const EdgeInsets.only(top: 9), child: _ThinkingLabel(searching: msg.sources?.web.isNotEmpty ?? false, label: msg.progress))
          else if (msg.content.isNotEmpty)
            StreamingReveal(active: msg.status == 'streaming', child: ResponseView(content: msg.content, streaming: msg.status == 'streaming')),
          if (msg.status == 'error')
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              decoration: BoxDecoration(color: nx.danger.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                Expanded(child: Text(msg.error ?? 'Something went wrong.', style: TextStyle(color: nx.danger))),
                TextButton(onPressed: onRetry, child: const Text('Retry')),
              ]),
            ),
          if (msg.tool?.name == 'share' && msg.tool?.url != null) _ShareCard(url: msg.tool!.url!),
          if (msg.status == 'complete' || msg.status == 'stopped') _actions(context),
        ]),
      ),
    ]),
    );
  }

  Widget _actions(BuildContext context) {
    final nx = context.nx;
    final small = TextStyle(color: nx.faint, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        LiquidIconButton(
          tooltip: 'Copy',
          size: 34,
          icon: Icons.copy_rounded,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: msg.content));
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
          },
        ),
        if (OfflineVoice.instance.supported && msg.content.trim().isNotEmpty) _ReadAloudButton(text: msg.content),
        LiquidIconButton(
          tooltip: isAgent ? 'Good answer: save as an example' : 'Good answer',
          size: 34,
          active: msg.feedback == 1,
          icon: msg.feedback == 1 ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
          onPressed: msg.id == null ? null : () => onFeedback(msg.feedback == 1 ? 0 : 1),
        ),
        LiquidIconButton(
          tooltip: isAgent ? 'Needs work: teach a correction' : 'Bad answer',
          size: 34,
          active: msg.feedback == -1,
          icon: msg.feedback == -1 ? Icons.thumb_down_rounded : Icons.thumb_down_outlined,
          onPressed: msg.id == null ? null : () => onFeedback(msg.feedback == -1 ? 0 : -1),
        ),
        Text(clockTime(msg.createdAt), style: small),
        if (msg.model != null) Text('  ·  ${msg.model!}', style: small),
        if (msg.status == 'stopped') Text('  ·  stopped', style: small),
      ]),
    );
  }
}

class _SourcesRow extends StatelessWidget {
  const _SourcesRow({required this.sources});
  final MsgSources sources;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    Widget chip(IconData icon, String label, {VoidCallback? onTap, Color? color}) => Material(
          color: nx.raised,
          shape: StadiumBorder(side: BorderSide(color: nx.border)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 13, color: color ?? nx.muted),
                const SizedBox(width: 5),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 190),
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: color ?? nx.muted)),
                ),
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 4),
      child: Wrap(spacing: 6, runSpacing: 6, children: [
        for (final l in sources.learned) chip(Icons.auto_awesome, 'Learned: $l', color: NxColors.accentLavender),
        for (var i = 0; i < sources.knowledge.length; i++) chip(Icons.menu_book_rounded, '[${i + 1}] ${sources.knowledge[i]}'),

        if (sources.note != null) Text(sources.note!, style: TextStyle(fontSize: 12, color: nx.faint)),
      ]),
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Reveal(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 14, color: NxColors.accentLavender),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(fontSize: 12.5, color: NxColors.accentLavender, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
}

/// Search-engine style results: the agent decided to search, here's what it read.
class _SearchCard extends StatefulWidget {
  const _SearchCard({required this.sources, required this.streaming});
  final MsgSources sources;
  final bool streaming;
  @override
  State<_SearchCard> createState() => _SearchCardState();
}

class _SearchCardState extends State<_SearchCard> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final s = widget.sources;
    final results = s.web;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlassPanel(
        radius: 20,
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _open = !_open),
            child: Row(children: [
              const Icon(Icons.travel_explore_rounded, size: 18, color: NxColors.accentLavender),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Searched the web for “${s.searchQuery}”', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                  Text(
                    '${results.length} results · DuckDuckGo${s.searchDecidedBy == 'model' ? ' · the agent decided to search' : s.searchDecidedBy == 'setting' ? ' · always-search is on' : ''}',
                    style: TextStyle(color: nx.muted, fontSize: 12),
                  ),
                ]),
              ),
              AnimatedRotation(turns: _open ? 0.5 : 0, duration: const Duration(milliseconds: 250), child: const Icon(Icons.keyboard_arrow_down_rounded)),
            ]),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_open
                ? const SizedBox(width: double.infinity)
                : Column(children: [
                    for (final (i, r) in results.indexed)
                      Reveal(
                        index: i,
                        offset: 8,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Container(
                                width: 26,
                                height: 26,
                                margin: const EdgeInsets.only(top: 2),
                                decoration: BoxDecoration(color: nx.surface.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(8)),
                                alignment: Alignment.center,
                                child: r.favicon == null
                                    ? const Icon(Icons.public_rounded, size: 15)
                                    : Image.network(r.favicon!, width: 16, height: 16, errorBuilder: (_, __, ___) => const Icon(Icons.public_rounded, size: 15)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('${r.domain}  ·  ${r.id}', style: TextStyle(fontSize: 11.5, color: nx.muted)),
                                  Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF3B5BDB))),
                                  if (r.snippet.isNotEmpty) Text(r.snippet, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: nx.muted, height: 1.35)),
                                ]),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    if (s.note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(s.note!, style: TextStyle(fontSize: 12, color: nx.faint))),
                  ]),
          ),
        ]),
      ),
    );
  }
}

class _ShareCard extends StatefulWidget {
  const _ShareCard({required this.url});
  final String url;
  @override
  State<_ShareCard> createState() => _ShareCardState();
}

class _ShareCardState extends State<_ShareCard> {
  bool _copied = false;
  @override
  void initState() {
    super.initState();
    Clipboard.setData(ClipboardData(text: widget.url)).then((_) {
      if (mounted) setState(() => _copied = true);
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Reveal(
          child: GlassPanel(
            radius: 20,
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(children: [
              const Icon(Icons.ios_share_rounded, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(widget.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500))),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: _copied
                    ? const Padding(key: ValueKey('c'), padding: EdgeInsets.all(8), child: Icon(Icons.check_rounded, color: Color(0xFF34C759)))
                    : IconButton(
                        key: const ValueKey('b'),
                        tooltip: 'Copy link',
                        icon: const Icon(Icons.copy_rounded),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: widget.url));
                          if (mounted) setState(() => _copied = true);
                        },
                      ),
              ),
              IconButton(tooltip: 'Open', icon: const Icon(Icons.open_in_new_rounded, size: 20), onPressed: () => launchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication)),
            ]),
          ),
        ),
      );
}

class _ThinkingLabel extends StatefulWidget {
  const _ThinkingLabel({this.searching = false, this.label});
  final bool searching;

  /// Overrides the default text, e.g. "Setting up the on-device model… 42%".
  final String? label;
  @override
  State<_ThinkingLabel> createState() => _ThinkingLabelState();
}

class _ThinkingLabelState extends State<_ThinkingLabel> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment(-1 + 3 * _c.value - 1, 0),
          end: Alignment(-1 + 3 * _c.value, 0),
          colors: [nx.faint, nx.ink, nx.faint],
        ).createShader(r),
        child: Text(widget.label ?? (widget.searching ? 'Reading sources' : 'Thinking'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
      ),
    );
  }
}

/// A picture made on the phone. Tap to view it full screen (pinch to zoom).
class _GeneratedImage extends StatelessWidget {
  const _GeneratedImage({required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    final image = Image.file(File(path), fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Text('The image file is no longer on this phone.'));
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
            body: Center(child: InteractiveViewer(maxScale: 5, child: Image.file(File(path)))),
          ),
        )),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360, maxHeight: 360),
          child: ClipRRect(borderRadius: BorderRadius.circular(16), child: image),
        ),
      ),
    );
  }
}

/// Reads a reply aloud with the bundled Piper voice (offline). Tapping again stops it.
class _ReadAloudButton extends StatefulWidget {
  const _ReadAloudButton({required this.text});
  final String text;

  /// The reply currently being read, so only its button shows "stop".
  static String? _current;

  @override
  State<_ReadAloudButton> createState() => _ReadAloudButtonState();
}

class _ReadAloudButtonState extends State<_ReadAloudButton> {
  final _voice = OfflineVoice.instance;

  Future<void> _toggle() async {
    if (_voice.speaking.value && _ReadAloudButton._current == widget.text) {
      await _voice.stopSpeaking();
      return;
    }
    _ReadAloudButton._current = widget.text;
    try {
      await _voice.speak(widget.text);
    } on VoiceException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: _voice.speaking,
        builder: (context, speaking, _) {
          final mine = speaking && _ReadAloudButton._current == widget.text;
          return LiquidIconButton(
            tooltip: mine ? 'Stop reading' : 'Read aloud (offline)',
            size: 34,
            active: mine,
            icon: mine ? Icons.stop_circle_outlined : Icons.volume_up_rounded,
            onPressed: _toggle,
          );
        },
      );
}

/// A reasoning model's thinking: collapsed under "Show thinking"; while it's still thinking,
/// the latest lines are shown live so the user sees progress.
class _ReasoningCard extends StatefulWidget {
  const _ReasoningCard({required this.text, required this.live});
  final String text;
  final bool live;
  @override
  State<_ReasoningCard> createState() => _ReasoningCardState();
}

class _ReasoningCardState extends State<_ReasoningCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final style = TextStyle(fontSize: 13.5, height: 1.45, color: nx.muted);
    final lines = widget.text.split('\n').where((l) => l.trim().isNotEmpty).toList();
    final preview = lines.length > 3 ? lines.sublist(lines.length - 3).join('\n') : lines.join('\n');
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      decoration: BoxDecoration(color: nx.raised, borderRadius: BorderRadius.circular(14), border: Border.all(color: nx.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Row(children: [
              Icon(Icons.psychology_alt_outlined, size: 16, color: nx.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(widget.live ? 'Thinking…' : (_open ? 'Hide thinking' : 'Show thinking'),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: nx.muted)),
              ),
              Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: nx.muted),
            ]),
          ),
        ),
        if (_open)
          Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: SelectableText(widget.text, style: style))
        else if (widget.live && preview.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Text(preview, style: style, maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
      ]),
    );
  }
}

String _stars(int n) => n >= 1000 ? '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k' : '$n';

const _langColors = {
  'Dart': Color(0xFF00B4AB), 'Python': Color(0xFF3572A5), 'TypeScript': Color(0xFF3178C6), 'JavaScript': Color(0xFFF1E05A), 'Rust': Color(0xFFDEA584),
  'Go': Color(0xFF00ADD8), 'Java': Color(0xFFB07219), 'Kotlin': Color(0xFFA97BFF), 'Swift': Color(0xFFF05138), 'C++': Color(0xFFF34B7D), 'C#': Color(0xFF178600),
  'Ruby': Color(0xFF701516), 'PHP': Color(0xFF4F5D95),
};

/// GitHub repo results (5–10) as tappable glass cards.
class RepoResultsCard extends StatelessWidget {
  const RepoResultsCard({super.key, required this.sources});
  final MsgSources sources;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final repos = sources.repos;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlassPanel(
        radius: 22,
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: nx.ink, borderRadius: BorderRadius.circular(9)),
              child: Icon(Icons.code_rounded, size: 17, color: nx.onInverse),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(repos.isEmpty ? 'No repositories found' : 'Top ${repos.length} GitHub repositories', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                Text(
                  sources.repoError ?? (sources.repoBroadened ? 'Search widened to find enough results · sorted by stars' : 'Live from GitHub · sorted by stars'),
                  style: TextStyle(color: sources.repoError != null ? nx.danger : nx.muted, fontSize: 12),
                ),
              ]),
            ),
          ]),
          const SizedBox(height: 6),
          for (final (i, r) in repos.indexed) Reveal(index: i, offset: 10, child: _RepoRow(repo: r, rank: i + 1)),
        ]),
      ),
    );
  }
}

class _RepoRow extends StatelessWidget {
  const _RepoRow({required this.repo, required this.rank});
  final RepoItem repo;
  final int rank;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return LiquidPressable(
      onTap: () => launchUrl(Uri.parse(repo.url), mode: LaunchMode.externalApplication),
      radius: 14,
      squash: 0.4,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 20, child: Text('$rank', style: TextStyle(fontWeight: FontWeight.w800, color: nx.faint, fontSize: 13))),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: repo.avatar == null
                ? Container(width: 30, height: 30, color: nx.raised)
                : Image.network(repo.avatar!, width: 30, height: 30, errorBuilder: (_, __, ___) => Container(width: 30, height: 30, color: nx.raised)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(repo.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: NxColors.indigo)),
              if (repo.description != null) Text(repo.description!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: nx.muted, height: 1.35)),
              const SizedBox(height: 4),
              Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.star_rounded, size: 14, color: Color(0xFFF59E0B)), const SizedBox(width: 2), Text(_stars(repo.stars), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))]),
                if (repo.language != null)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: _langColors[repo.language] ?? nx.faint)),
                    const SizedBox(width: 4),
                    Text(repo.language!, style: TextStyle(fontSize: 12, color: nx.muted)),
                  ]),
                if (repo.updated.isNotEmpty) Text('Updated ${repo.updated}', style: TextStyle(fontSize: 12, color: nx.faint)),
                if (repo.license != null && repo.license != 'NOASSERTION') Text(repo.license!, style: TextStyle(fontSize: 12, color: nx.faint)),
              ]),
            ]),
          ),
          LiquidIconButton(
            icon: Icons.link_rounded,
            tooltip: 'Copy link',
            size: 32,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: repo.url));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Link to ${repo.fullName} copied')));
            },
          ),
        ]),
      ),
    );
  }
}


/// Like animation for replies: double-tap a reply (or tap thumbs-up) and a heart pops,
/// floats up and bursts into particles with a ring. Double-tap is detected from raw pointer
/// events so links and buttons inside the reply keep responding instantly.
class _LikeLayer extends StatefulWidget {
  const _LikeLayer({required this.liked, required this.child, this.onDoubleTap});
  final bool liked;
  final Widget child;
  final VoidCallback? onDoubleTap;
  @override
  State<_LikeLayer> createState() => _LikeLayerState();
}

class _LikeLayerState extends State<_LikeLayer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 950))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) setState(() {});
    });
  Offset? _at;
  Duration _lastUp = Duration.zero;
  Offset _lastPos = Offset.zero;

  void _play() {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    HapticFeedback.lightImpact();
    setState(() {});
    _c.forward(from: 0);
  }

  @override
  void didUpdateWidget(_LikeLayer old) {
    super.didUpdateWidget(old);
    if (!old.liked && widget.liked) _play();
  }

  void _up(PointerUpEvent e) {
    final quick = e.timeStamp - _lastUp < const Duration(milliseconds: 320);
    if (quick && (e.localPosition - _lastPos).distance < 40) {
      _at = e.localPosition;
      _lastUp = Duration.zero;
      if (widget.onDoubleTap != null) {
        widget.onDoubleTap!();
      } else if (widget.liked) {
        _play(); // already liked: still a little celebration
      }
      return;
    }
    _lastUp = e.timeStamp;
    _lastPos = e.localPosition;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        Listener(onPointerUp: _up, child: widget.child),
        if (_c.isAnimating)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(child: CustomPaint(painter: _HeartBurstPainter(_c, _at))),
            ),
          ),
      ]);
}

class _HeartBurstPainter extends CustomPainter {
  _HeartBurstPainter(this.anim, this.at) : super(repaint: anim);
  final Animation<double> anim;
  final Offset? at;

  static const _colors = [Color(0xFFF472B6), Color(0xFFA855F7), Color(0xFF6366F1), Color(0xFF2DD4BF), Color(0xFFFB7185)];

  static Path _heart(Offset c, double s) => Path()
    ..moveTo(c.dx, c.dy + s * 0.42)
    ..cubicTo(c.dx - s * 1.05, c.dy - s * 0.25, c.dx - s * 0.5, c.dy - s * 1.0, c.dx, c.dy - s * 0.42)
    ..cubicTo(c.dx + s * 0.5, c.dy - s * 1.0, c.dx + s * 1.05, c.dy - s * 0.25, c.dx, c.dy + s * 0.42)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.value;
    // Default spot: the thumbs-up button at the bottom-left of the reply.
    final o = at ?? Offset(64, size.height - 18);
    final fade = t < 0.6 ? 1.0 : 1 - (t - 0.6) / 0.4;

    // Ring.
    canvas.drawCircle(o, 12 + 46 * Curves.easeOutCubic.transform(t), Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4 * (1 - t)
      ..color = const Color(0xFFA855F7).withValues(alpha: 0.5 * (1 - t)));

    // Particles.
    for (var i = 0; i < 12; i++) {
      final a = i / 12 * math.pi * 2 + 0.3;
      final d = 16 + 44 * Curves.easeOutCubic.transform(t);
      final p = o + Offset(math.cos(a), math.sin(a)) * d;
      canvas.drawCircle(p, (i.isEven ? 3.6 : 2.4) * (1 - t), Paint()..color = _colors[i % _colors.length].withValues(alpha: fade));
    }

    // Heart: pop with overshoot, then float up and fade.
    final pop = t < 0.3 ? Curves.easeOutBack.transform(t / 0.3) * 1.3 : 1.3 - 0.3 * Curves.easeOut.transform(((t - 0.3) / 0.3).clamp(0.0, 1.0));
    final c = o + Offset(0, -34 * Curves.easeOutCubic.transform(t));
    final s = 18 * pop;
    final heart = _heart(c, s);
    canvas.drawPath(heart, Paint()
      ..shader = const LinearGradient(colors: [Color(0xFFF472B6), Color(0xFFA855F7)], begin: Alignment.topLeft, end: Alignment.bottomRight)
          .createShader(Rect.fromCircle(center: c, radius: s))
      ..color = Colors.white.withValues(alpha: fade));
    canvas.drawPath(heart, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = Colors.white.withValues(alpha: 0.8 * fade));
  }

  @override
  bool shouldRepaint(_HeartBurstPainter old) => old.at != at;
}
