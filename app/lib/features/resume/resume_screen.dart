import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/dot_face.dart';
import '../../widgets/glass.dart';
import '../../widgets/motion.dart';
import '../agents/agents_repository.dart';

class _Grade {
  _Grade(this.id, this.fileName, this.overall, this.corrected, this.result, this.agentId, this.model, this.createdAt);
  final String id, fileName, model;
  final int overall;
  final int? corrected;
  final Map<String, dynamic> result;
  final String? agentId;
  final DateTime createdAt;

  factory _Grade.fromJson(Map j) => _Grade(
        j['id'] as String,
        j['fileName'] as String,
        (j['overall'] as num).toInt(),
        (j['correctedOverall'] as num?)?.toInt(),
        Map<String, dynamic>.from((j['result'] as Map?) ?? const {}),
        j['agentId'] as String?,
        (j['model'] as String?) ?? '',
        parseDate(j['createdAt']),
      );
}

class ResumeScreen extends ConsumerStatefulWidget {
  const ResumeScreen({super.key});
  @override
  ConsumerState<ResumeScreen> createState() => _ResumeScreenState();
}

class _ResumeScreenState extends ConsumerState<ResumeScreen> {
  final _jd = TextEditingController();
  final _gh = TextEditingController();
  PlatformFile? _file;
  String? _agentId;
  bool _grading = false;
  String? _error;
  _Grade? _current;
  late Future<List<_Grade>> _history = _loadHistory();

  ApiClient get _api => ref.read(apiProvider);

  Future<List<_Grade>> _loadHistory() async =>
      ((await _api.get('/v1/resume/grades') as Map)['grades'] as List).map((g) => _Grade.fromJson(g as Map)).toList();

  @override
  void dispose() {
    _jd.dispose();
    _gh.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf', 'docx', 'txt', 'md'], withData: true);
    final f = r?.files.single;
    if (f == null) return;
    if (f.bytes == null || f.size > 8 * 1024 * 1024) {
      if (mounted) showSnack(context, 'Choose a resume under 8 MB.');
      return;
    }
    setState(() => _file = f);
  }

  Future<void> _grade() async {
    final f = _file;
    if (f == null) return;
    setState(() {
      _grading = true;
      _error = null;
    });
    try {
      final d = await _api.upload('/v1/resume/grade', fileName: f.name, bytes: f.bytes!, fields: {
        if (_jd.text.trim().isNotEmpty) 'jobDescription': _jd.text.trim(),
        if (_gh.text.trim().isNotEmpty) 'githubUsername': _gh.text.trim().replaceFirst('@', ''),
        if (_agentId != null) 'agentId': _agentId!,
      }) as Map;
      setState(() {
        _current = _Grade.fromJson(d['grade'] as Map);
        _history = _loadHistory();
      });
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _grading = false);
    }
  }

  Future<void> _open(String id) async {
    try {
      final d = await _api.get('/v1/resume/grades/$id') as Map;
      setState(() => _current = _Grade.fromJson(d['grade'] as Map));
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _correct(_Grade g) async {
    var score = (g.corrected ?? g.overall).toDouble();
    final note = TextEditingController();
    final ok = await showLiquidDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Correct this grade'),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.agentId == null
                  ? 'Saved for your records. Grade with an agent to make corrections train it.'
                  : 'Your score becomes an example the grader calibrates to, and your note becomes a grading lesson.'),
              const SizedBox(height: 16),
              Text('Your score: ${score.round()}', style: Theme.of(ctx).textTheme.titleMedium),
              Slider(value: score, min: 0, max: 100, divisions: 100, label: '${score.round()}', onChanged: (v) => set(() => score = v)),
              TextField(controller: note, minLines: 2, maxLines: 4, maxLength: 1000, decoration: const InputDecoration(hintText: 'What did it get wrong? e.g. Weigh shipped side projects more than certificates.')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save correction')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final r = await _api.post('/v1/resume/grades/${g.id}/correct', {'overall': score.round(), if (note.text.trim().isNotEmpty) 'note': note.text.trim()}) as Map;
      if (mounted) showSnack(context, r['trained'] == true ? 'Correction saved. The grader will calibrate to it.' : 'Correction saved.');
      await _open(g.id);
      setState(() => _history = _loadHistory());
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final agents = ref.watch(agentsListProvider).valueOrNull ?? const <Agent>[];
    return SingleChildScrollView(
      child: PageBody(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const PageTitle('Resume grader', subtitle: 'Score a resume against a role, backed by real GitHub activity. Correct the grade and your grader learns your bar.'),
          GlassPanel(
            radius: 22,
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _grading ? null : _pick,
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: nx.borderStrong)),
                  child: Row(children: [
                    Icon(_file == null ? Icons.upload_file_rounded : Icons.description_outlined, size: 28),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_file?.name ?? 'Choose a resume', style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(_file == null ? 'PDF or DOCX, up to 8 MB' : '${(_file!.size / 1024).round()} KB', style: TextStyle(color: nx.muted, fontSize: 13)),
                      ]),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 14),
              TextField(controller: _jd, minLines: 3, maxLines: 8, decoration: const InputDecoration(labelText: 'Job description (optional)', alignLabelWithHint: true, hintText: 'Paste the role to grade fit and ATS keywords')),
              const SizedBox(height: 12),
              TextField(controller: _gh, decoration: const InputDecoration(labelText: 'Candidate’s GitHub username (optional)', prefixText: '@')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                value: _agentId,
                isExpanded: true,
                borderRadius: BorderRadius.circular(18),
                decoration: const InputDecoration(labelText: 'Grader'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Quick grade (free model, doesn’t learn)', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  for (final a in agents) DropdownMenuItem(value: a.id, child: Text('${a.name} · learns from corrections', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _agentId = v),
              ),
              if (agents.isEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => context.go('/agents/new?template=resume-grader'), child: const Text('Create a Resume Grader agent that learns your standards')),
                ),
              const SizedBox(height: 14),
              if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: TextStyle(color: nx.danger))),
              LoadingButton(label: 'Grade resume', loading: _grading, onPressed: _file == null ? null : _grade),
            ]),
          ),
          if (_grading)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Center(child: DotFace(size: 110, mood: FaceMood.thinking, style: AvatarStyle.cube, palette: DotPalette.lagoon)),
            ),
          if (_current != null && !_grading) ...[const SizedBox(height: 24), _Result(grade: _current!, onCorrect: () => _correct(_current!))],
          const SizedBox(height: 28),
          Text('History', style: context.text.titleMedium),
          const SizedBox(height: 8),
          FutureBuilder<List<_Grade>>(
            future: _history,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return const ShimmerBars();
              if (snap.hasError) return Text(errorText(snap.error!), style: TextStyle(color: nx.danger));
              final list = snap.data!;
              if (list.isEmpty) return Text('No resumes graded yet.', style: TextStyle(color: nx.faint));
              return Column(children: [
                for (final (i, g) in list.indexed)
                  Reveal(index: i, child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: _ScoreBadge(score: g.corrected ?? g.overall),
                    title: Text(g.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${g.corrected != null ? 'Corrected from ${g.overall}  ·  ' : ''}${g.model}  ·  ${relativeTime(g.createdAt)}'),
                    onTap: () => _open(g.id),
                  )),
              ]);
            },
          ),
          const SizedBox(height: 48),
        ]),
      ),
    );
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score});
  final int score;
  @override
  Widget build(BuildContext context) => Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: _scoreColor(score).withValues(alpha: 0.14)),
        child: Text('$score', style: TextStyle(fontWeight: FontWeight.w700, color: _scoreColor(score))),
      );
}

Color _scoreColor(num s) => s >= 85 ? const Color(0xFF1F8A5B) : s >= 70 ? const Color(0xFF3B82F6) : s >= 50 ? const Color(0xFFD97706) : const Color(0xFFC8372D);

class _Result extends StatelessWidget {
  const _Result({required this.grade, required this.onCorrect});
  final _Grade grade;
  final VoidCallback onCorrect;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final r = grade.result;
    final sections = ((r['sections'] as List?) ?? const []).cast<Map>();
    final strengths = ((r['strengths'] as List?) ?? const []).cast<String>();
    final improvements = ((r['improvements'] as List?) ?? const []).cast<String>();
    final kw = Map<String, dynamic>.from((r['atsKeywords'] as Map?) ?? const {});
    final matched = ((kw['matched'] as List?) ?? const []).cast<String>();
    final missing = ((kw['missing'] as List?) ?? const []).cast<String>();
    final gh = r['github'] is Map ? Map<String, dynamic>.from(r['github'] as Map) : null;
    final checks = ((r['checks'] as List?) ?? const []).cast<Map>();
    final evidence = ((r['evidence'] as List?) ?? const []).cast<Map>();
    final scoring = r['scoring'] is Map ? Map<String, dynamic>.from(r['scoring'] as Map) : null;
    final shown = grade.corrected ?? grade.overall;
    Widget list(String title, List<String> items, IconData icon, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: context.text.titleMedium),
          const SizedBox(height: 6),
          for (final i in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 8),
                Expanded(child: Text(i, style: const TextStyle(height: 1.4))),
              ]),
            ),
        ]);
    return Reveal(child: GlassPanel(
      radius: 24,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SizedBox.square(dimension: 104, child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: shown / 100),
            duration: const Duration(milliseconds: 1200),
            curve: Curves.easeOutCubic,
            builder: (context, v, child) => CustomPaint(painter: _RingPainter(v, _scoreColor(shown), nx.border), child: child),
            child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedCount(shown, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700, height: 1)),
              Text('/ 100', style: TextStyle(color: nx.muted, fontSize: 12)),
            ]),
          ))),
          const SizedBox(width: 18),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((r['verdict'] as String? ?? '').toUpperCase(), style: TextStyle(color: _scoreColor(shown), fontWeight: FontWeight.w700, letterSpacing: 0.5)),
              Text(grade.fileName, style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (grade.corrected != null) Text('You corrected this from ${grade.overall}', style: TextStyle(color: nx.muted, fontSize: 12.5)),
              const SizedBox(height: 8),
              DepthButton(onPressed: onCorrect, variant: DepthVariant.light, height: 38, padding: const EdgeInsets.symmetric(horizontal: 14), child: const Text('Correct this grade')),
            ]),
          ),
        ]),
        const SizedBox(height: 16),
        Text(r['summary'] as String? ?? '', style: TextStyle(color: nx.muted, height: 1.55)),
        if (scoring != null) ...[
          const SizedBox(height: 12),
          Reveal(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: nx.surface.withValues(alpha: 0.4)),
              child: Row(children: [
                Icon(Icons.verified_rounded, color: nx.success, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '${scoring['verifiedEvidence']} of ${scoring['totalEvidence']} claims verified in the resume. ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: scoring['method'] as String? ?? '', style: TextStyle(color: nx.muted, fontSize: 12.5)),
                  ])),
                ),
              ]),
            ),
          ),
        ],
        if (checks.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Measured checks', style: context.text.titleMedium),
          const SizedBox(height: 6),
          for (final (i, ch) in checks.indexed)
            Reveal(
              index: i,
              offset: 8,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: Icon(ch['pass'] == true ? Icons.check_circle_rounded : Icons.error_outline_rounded, size: 18, color: ch['pass'] == true ? nx.success : const Color(0xFFD97706)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(ch['label'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5))),
                  Flexible(child: Text(ch['detail'] as String? ?? '', textAlign: TextAlign.right, style: TextStyle(color: nx.muted, fontSize: 12.5))),
                ]),
              ),
            ),
        ],
        const SizedBox(height: 18),
        for (final s in sections)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(s['name'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w600))),
                Text('${(s['score'] as num? ?? 0).toStringAsFixed(0)}/10'),
              ]),
              const SizedBox(height: 4),
              AnimatedBar(value: ((s['score'] as num? ?? 0) / 10).toDouble(), color: _scoreColor((s['score'] as num? ?? 0) * 10)),
              const SizedBox(height: 4),
              Text(
                [
                  if (s['measured'] != null) 'Measured ${(s['measured'] as num).toStringAsFixed(1)}',
                  if (s['judged'] != null) 'AI ${(s['judged'] as num).toStringAsFixed(0)}${s['verified'] == false ? ' (evidence not found, capped)' : ''}',
                ].join('  ·  '),
                style: TextStyle(fontSize: 11.5, color: s['verified'] == false ? const Color(0xFFD97706) : nx.faint),
              ),
              Text(s['comment'] as String? ?? '', style: TextStyle(color: nx.muted, fontSize: 13)),
              if (s['quote'] is String && (s['quote'] as String).isNotEmpty)
                Text('“${s['quote']}”', style: TextStyle(color: nx.faint, fontSize: 12, fontStyle: FontStyle.italic)),
            ]),
          ),
        const SizedBox(height: 8),
        list('Strengths', strengths, Icons.add_circle_outline_rounded, nx.success),
        const SizedBox(height: 10),
        list('Improve', improvements, Icons.arrow_circle_up_rounded, const Color(0xFFD97706)),
        if (matched.isNotEmpty || missing.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('Keywords', style: context.text.titleMedium),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final k in matched) Chip(avatar: Icon(Icons.check_rounded, size: 14, color: nx.success), label: Text(k), visualDensity: VisualDensity.compact),
            for (final k in missing) Chip(avatar: Icon(Icons.close_rounded, size: 14, color: nx.danger), label: Text(k), visualDensity: VisualDensity.compact),
          ]),
        ],
        if (evidence.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Evidence', style: context.text.titleMedium),
          const SizedBox(height: 6),
          for (final (i, e) in evidence.indexed)
            Reveal(
              index: i,
              offset: 8,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(e['verified'] == true ? Icons.verified_rounded : Icons.help_outline_rounded, size: 16, color: e['verified'] == true ? nx.success : nx.faint),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e['claim'] as String? ?? '', style: TextStyle(decoration: e['verified'] == true ? null : TextDecoration.lineThrough, color: e['verified'] == true ? null : nx.faint)),
                      Text('“${e['quote']}”${e['verified'] == true ? '' : ' · not found in resume, ignored'}', style: TextStyle(color: nx.faint, fontSize: 12, fontStyle: FontStyle.italic)),
                    ]),
                  ),
                ]),
              ),
            ),
        ],
        if (gh != null) ...[
          const SizedBox(height: 16),
          Text('GitHub @${gh['login']}', style: context.text.titleMedium),
          const SizedBox(height: 4),
          Text('${gh['publicRepos']} public repos  ·  ${gh['followers']} followers  ·  ${((gh['topLanguages'] as List?) ?? const []).join(', ')}',
              style: TextStyle(color: nx.muted, fontSize: 13)),
          if (r['githubInsights'] is String && (r['githubInsights'] as String).isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(r['githubInsights'] as String, style: const TextStyle(height: 1.45))),
        ],
      ]),
    ));
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color, this.track);
  final double value;
  final Color color, track;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(6);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(rect, 0, math.pi * 2, false, p);
    p.shader = SweepGradient(startAngle: -math.pi / 2, endAngle: math.pi * 1.5, colors: [color.withValues(alpha: 0.6), color], transform: const GradientRotation(-math.pi / 2)).createShader(rect);
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * value.clamp(0, 1), false, p);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}
