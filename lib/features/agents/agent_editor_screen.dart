
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/dot_face.dart';
import '../../widgets/glass.dart';
import 'agents_repository.dart';
import '../../widgets/motion.dart';

const _templates = {
  'coding-mentor': (
    'Coding mentor',
    'Reviews code, explains fixes, and learns your stack.',
    'You are a senior software engineer and patient mentor. Review code carefully, explain the root cause of bugs before giving fixes, prefer small focused changes, and show complete runnable snippets in fenced code blocks. Ask for missing context instead of guessing.'
  ),
  'research-analyst': (
    'Research analyst',
    'Summarizes sources and keeps notes on what you care about.',
    'You are a careful research analyst. Separate facts from interpretation, cite which reference knowledge you used, flag uncertainty plainly, and end with the open questions worth investigating next.'
  ),
  'resume-grader': (
    'Resume Grader',
    'Grades resumes against a role and learns your hiring bar.',
    'You are a rigorous, fair technical recruiter. Grade resumes on evidence of impact, relevant experience, skills match, projects, clarity and ATS readiness. Be specific, quote the resume, and never assume facts that are not written. Calibrate to the corrections the user has given you.'
  ),
  'support-writer': (
    'Support writer',
    'Drafts replies in your team’s voice from your help docs.',
    'You write customer support replies. Use the reference knowledge as the source of truth, keep a warm and concise tone, give numbered steps for procedures, and never promise anything the docs don’t support.'
  ),
};

class AgentEditorScreen extends ConsumerWidget {
  const AgentEditorScreen({super.key, this.agentId, this.template, this.initialTab});
  final String? agentId;
  final String? template;
  final String? initialTab;

  static const _tabs = ['persona', 'knowledge', 'learning', 'tune', 'api'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (agentId == null) {
      return SingleChildScrollView(
        child: PageBody(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PageTitle('New agent', subtitle: 'Give it a role and a model. You’ll teach it next.', onBack: () => context.go('/agents')),
            _PersonaForm(template: template),
            const SizedBox(height: 40),
          ]),
        ),
      );
    }
    final agent = ref.watch(agentProvider(agentId!));
    return agent.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorView(message: errorText(e), onRetry: () => ref.invalidate(agentProvider(agentId!))),
      data: (a) => DefaultTabController(
        length: 5,
        initialIndex: _tabs.indexOf(initialTab ?? 'persona').clamp(0, 4),
        child: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            SliverToBoxAdapter(
              child: PageBody(
                child: Padding(
                  padding: const EdgeInsets.only(top: 20, bottom: 8),
                  child: Row(children: [
                    IconButton(onPressed: () => context.go('/agents'), icon: const Icon(Icons.arrow_back), tooltip: 'Back to dashboard'),
                    Hero(tag: 'agent-${a.id}', child: DotFace(size: 60, palette: DotPalette.of(a.color), style: AvatarStyle.of(a.avatarStyle))),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(a.name, style: context.text.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Text('${a.provider} · ${a.model}', style: TextStyle(color: context.nx.muted, fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                    FilledButton(onPressed: () => context.go('/app?agent=${a.id}'), child: const Text('Chat')),
                  ]),
                ),
              ),
            ),
            const SliverToBoxAdapter(
              child: PageBody(
                child: TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
                  Tab(text: 'Persona'),
                  Tab(text: 'Knowledge'),
                  Tab(text: 'Learning'),
                  Tab(text: 'Tune'),
                  Tab(text: 'API'),
                ]),
              ),
            ),
          ],
          body: TabBarView(children: [
            _scroll(_PersonaForm(agent: a)),
            _scroll(_KnowledgeTab(agentId: a.id)),
            _scroll(_LearningTab(agent: a)),
            _scroll(_TuneTab(agent: a)),
            _scroll(_ApiTab(agent: a)),
          ]),
        ),
      ),
    );
  }

  Widget _scroll(Widget child) => SingleChildScrollView(child: PageBody(child: Padding(padding: const EdgeInsets.only(top: 20, bottom: 48), child: child)));
}

/* ---------------------------------------------------------------- Persona */

class _PersonaForm extends ConsumerStatefulWidget {
  const _PersonaForm({this.agent, this.template});
  final Agent? agent;
  final String? template;
  @override
  ConsumerState<_PersonaForm> createState() => _PersonaFormState();
}

class _PersonaFormState extends ConsumerState<_PersonaForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.agent?.name ?? _templates[widget.template]?.$1 ?? '');
  late final _desc = TextEditingController(text: widget.agent?.description ?? _templates[widget.template]?.$2 ?? '');
  late final _prompt = TextEditingController(text: widget.agent?.systemPrompt ?? _templates[widget.template]?.$3 ?? '');
  late final _model = TextEditingController(text: widget.agent?.model ?? '');
  late String? _provider = widget.agent?.provider;
  late double _temperature = widget.agent?.temperature ?? 0.7;
  late String _color = widget.agent?.color ?? 'aurora';
  late bool _learning = widget.agent?.learningEnabled ?? true;
  late bool _memory = widget.agent?.memoryEnabled ?? true;
  late String _style = widget.agent?.avatarStyle ?? (widget.template == 'resume-grader' ? 'cube' : 'sphere');
  late String _mode = widget.agent?.learningMode ?? 'adaptive';
  late String _web = widget.agent?.webSearch ?? 'auto';
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _desc, _prompt, _model]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final body = {
      'name': _name.text.trim(),
      'description': _desc.text.trim(),
      'systemPrompt': _prompt.text,
      'provider': _provider,
      'model': _model.text.trim(),
      'temperature': double.parse(_temperature.toStringAsFixed(2)),
      'color': _color,
      'learningEnabled': _learning,
      'memoryEnabled': _memory,
      'avatarStyle': _style,
      'learningMode': _mode,
      'webSearch': _web,
    };
    final repo = ref.read(agentsRepositoryProvider);
    try {
      if (widget.agent == null) {
        final a = await repo.create(body);
        ref.invalidate(agentsListProvider);
        if (mounted) {
          celebrate(context);
          context.go('/agents/${a.id}?tab=knowledge');
        }
      } else {
        await repo.update(widget.agent!.id, body);
        ref.invalidate(agentProvider(widget.agent!.id));
        ref.invalidate(agentsListProvider);
        if (mounted) showSnack(context, 'Agent saved.');
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context,
        title: 'Delete ${widget.agent!.name}?',
        message: 'Its memories, examples, knowledge and API keys are deleted too. Apps using its API keys will stop working.',
        confirmLabel: 'Delete agent',
        destructive: true);
    if (!ok) return;
    try {
      await ref.read(agentsRepositoryProvider).delete(widget.agent!.id);
      ref.invalidate(agentsListProvider);
      if (mounted) context.go('/agents');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _browseModels(ModelCatalog cat) async {
    final provider = _provider;
    if (provider == null) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ModelBrowser(provider: provider, catalog: cat),
    );
    if (picked != null) setState(() => _model.text = picked);
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final catalog = ref.watch(catalogProvider);
    const gap = SizedBox(height: 16);
    return Form(
      key: _form,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Look', style: context.text.titleMedium),
        const SizedBox(height: 10),
        Wrap(spacing: 10, children: [
          for (final name in DotPalette.byName.keys)
            Semantics(
              selected: _color == name,
              button: true,
              label: '$name face color',
              child: GestureDetector(
                onTap: () => setState(() => _color = name),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: _color == name ? nx.ink : Colors.transparent, width: 2),
                  ),
                  child: DotFace(size: 52, palette: DotPalette.of(name), style: AvatarStyle.of(_style), followPointer: false, mood: _color == name ? FaceMood.happy : FaceMood.idle),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final st in AvatarStyle.values)
            ChoiceChip(
              avatar: SizedBox.square(dimension: 22, child: DotFace(size: 22, style: st, palette: DotPalette.of(_color), followPointer: false)),
              label: Text(st.label),
              selected: _style == st.name,
              onSelected: (_) => setState(() => _style = st.name),
            ),
        ]),
        const SizedBox(height: 24),
        TextFormField(
          controller: _name,
          decoration: const InputDecoration(labelText: 'Name'),
          maxLength: 60,
          validator: (v) => (v ?? '').trim().isEmpty ? 'Give your agent a name' : null,
        ),
        TextFormField(controller: _desc, decoration: const InputDecoration(labelText: 'What it’s for'), maxLength: 300),
        gap,
        catalog.when(
          loading: () => const ShimmerBars(),
          error: (e, _) => Text(errorText(e), style: TextStyle(color: nx.danger)),
          data: (cat) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            DropdownButtonFormField<String>(
              value: _provider,
              decoration: const InputDecoration(labelText: 'Provider'),
              items: [
                for (final p in cat.providers)
                  DropdownMenuItem(value: p.id, child: Text(p.configured ? p.label : '${p.label} (no key yet)')),
              ],
              validator: (v) => v == null ? 'Choose a provider' : null,
              onChanged: (v) => setState(() {
                _provider = v;
                _model.text = cat.models.where((m) => m.provider == v).firstOrNull?.id ?? '';
              }),
            ),
            if (_provider != null && !cat.configured(_provider!))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: nx.muted),
                  const SizedBox(width: 6),
                  Expanded(child: Text('Add your ${cat.label(_provider!)} key before chatting.', style: TextStyle(color: nx.muted, fontSize: 13))),
                  TextButton(onPressed: () => context.go('/keys'), child: const Text('Add key')),
                ]),
              ),
            gap,
            TextFormField(
              controller: _model,
              decoration: InputDecoration(
                labelText: 'Model ID',
                helperText: 'Pick a suggestion or type any model ID your provider supports.',
                suffixIcon: TextButton(onPressed: _provider == null ? null : () => _browseModels(cat), child: const Text('Browse')),
              ),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a model ID' : null,
            ),
          ]),
        ),
        gap,
        TextFormField(
          controller: _prompt,
          minLines: 6,
          maxLines: 14,
          maxLength: 8000,
          decoration: const InputDecoration(
            labelText: 'Instructions',
            alignLabelWithHint: true,
            hintText: 'Who is this agent, how should it answer, and what should it never do?',
          ),
        ),
        gap,
        Text('Creativity: ${_temperature.toStringAsFixed(1)}', style: context.text.titleSmall),
        Slider(value: _temperature, min: 0, max: 1.5, divisions: 15, label: _temperature.toStringAsFixed(1), onChanged: (v) => setState(() => _temperature = v)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _learning,
          onChanged: (v) => setState(() => _learning = v),
          title: const Text('Learn from my feedback'),
          subtitle: const Text('Corrections become lessons; approved answers become examples.'),
        ),
        const SizedBox(height: 8),
        Text('How it learns', style: context.text.titleSmall),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'adaptive', label: Text('Adaptive')),
            ButtonSegment(value: 'passive', label: Text('Ask first')),
            ButtonSegment(value: 'manual', label: Text('Manual')),
          ],
          selected: {_mode},
          onSelectionChanged: (v) => setState(() => _mode = v.first),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: Text(
            switch (_mode) {
              'passive' => 'It suggests what to remember; nothing is saved until you approve it in Learning.',
              'manual' => 'It only learns when you say “remember…”, “always…”, or correct an answer.',
              _ => 'It saves useful, non-sensitive preferences and lessons automatically. You can review and undo any of them.',
            },
            style: TextStyle(color: nx.muted, fontSize: 13),
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _web,
          decoration: const InputDecoration(labelText: 'Web search (DuckDuckGo)'),
          items: const [
            DropdownMenuItem(value: 'auto', child: Text('Automatic, for time-sensitive questions')),
            DropdownMenuItem(value: 'always', child: Text('Always search before answering')),
            DropdownMenuItem(value: 'off', child: Text('Off')),
          ],
          onChanged: (v) => setState(() => _web = v ?? 'auto'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _memory,
          onChanged: (v) => setState(() => _memory = v),
          title: const Text('Remember what I tell it'),
          subtitle: const Text('Saves lasting preferences from chats. You can review and delete every memory.'),
        ),
        const SizedBox(height: 20),
        LoadingButton(label: widget.agent == null ? 'Create agent' : 'Save changes', loading: _saving, onPressed: _save),
        if (widget.agent != null) ...[
          const SizedBox(height: 12),
          Center(child: TextButton(onPressed: _delete, child: Text('Delete agent', style: TextStyle(color: nx.danger)))),
        ],
      ]),
    );
  }
}

class _ModelBrowser extends ConsumerStatefulWidget {
  const _ModelBrowser({required this.provider, required this.catalog});
  final String provider;
  final ModelCatalog catalog;
  @override
  ConsumerState<_ModelBrowser> createState() => _ModelBrowserState();
}

class _ModelBrowserState extends ConsumerState<_ModelBrowser> {
  List<String>? _live;
  String? _error;
  bool _loading = false;

  Future<void> _loadLive() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _live = await ref.read(agentsRepositoryProvider).liveModels(widget.provider);
    } catch (e) {
      _error = errorText(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final suggested = widget.catalog.models.where((m) => m.provider == widget.provider).toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
        Padding(padding: const EdgeInsets.all(8), child: Text('Suggested for ${widget.catalog.label(widget.provider)}', style: context.text.titleMedium)),
        for (final m in suggested)
          ListTile(title: Text(m.name), subtitle: Text(m.id), onTap: () => Navigator.pop(context, m.id)),
        const Divider(),
        if (widget.catalog.configured(widget.provider))
          ListTile(
            leading: _loading ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.cloud_sync_outlined),
            title: const Text('Load live models from the provider'),
            subtitle: Text(_error ?? 'Uses your key to list every model you can access.'),
            onTap: _loading ? null : _loadLive,
          ),
        for (final id in _live ?? const <String>[]) ListTile(dense: true, title: Text(id), onTap: () => Navigator.pop(context, id)),
      ]),
    );
  }
}

/* ---------------------------------------------------------------- Knowledge */

class _KnowledgeTab extends ConsumerStatefulWidget {
  const _KnowledgeTab({required this.agentId});
  final String agentId;
  @override
  ConsumerState<_KnowledgeTab> createState() => _KnowledgeTabState();
}

class _KnowledgeTabState extends ConsumerState<_KnowledgeTab> {
  late Future<List<KnowledgeSource>> _future = _load();
  bool _busy = false;
  AgentsRepository get _repo => ref.read(agentsRepositoryProvider);
  Future<List<KnowledgeSource>> _load() => _repo.knowledge(widget.agentId);
  void _reload() => setState(() => _future = _load());

  Future<void> _add(String title, String content, String type) async {
    setState(() => _busy = true);
    try {
      final chunks = await _repo.addKnowledge(widget.agentId, title, content, type);
      ref.invalidate(agentProvider(widget.agentId));
      if (mounted) showSnack(context, 'Added “$title” ($chunks searchable passages).');
      _reload();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addText() async {
    final title = TextEditingController();
    final body = TextEditingController();
    final ok = await showLiquidDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add knowledge'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Title'), maxLength: 200),
            const SizedBox(height: 8),
            TextField(
              controller: body,
              minLines: 8,
              maxLines: 14,
              decoration: const InputDecoration(labelText: 'Content', alignLabelWithHint: true, hintText: 'Paste docs, notes, FAQs, style guides…'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok == true && title.text.trim().isNotEmpty && body.text.trim().isNotEmpty) await _add(title.text.trim(), body.text, 'text');
  }

  Future<void> _upload() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'docx', 'txt', 'md', 'markdown', 'csv', 'json', 'html', 'xml', 'yaml', 'yml', 'py', 'js', 'ts', 'dart'],
      withData: true,
    );
    final f = result?.files.single;
    if (f == null || !mounted) return;
    if (f.bytes == null || f.size > 8 * 1024 * 1024) {
      showSnack(context, 'Choose a file under 8 MB.');
      return;
    }
    setState(() => _busy = true);
    try {
      final chunks = await _repo.uploadKnowledge(widget.agentId, f.name, f.bytes!);
      ref.invalidate(agentProvider(widget.agentId));
      if (mounted) showSnack(context, 'Learned from “${f.name}” ($chunks passages).');
      _reload();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _github() async {
    final repo = TextEditingController();
    final branch = TextEditingController();
    final ok = await showLiquidDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import from GitHub'),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('README, docs and source files are ranked and imported (up to the server’s file limit). Private repos need GitHub connected.'),
            const SizedBox(height: 14),
            TextField(controller: repo, autofocus: true, decoration: const InputDecoration(labelText: 'Repository', hintText: 'owner/name or https://github.com/owner/name')),
            const SizedBox(height: 10),
            TextField(controller: branch, decoration: const InputDecoration(labelText: 'Branch (optional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import')),
        ],
      ),
    );
    if (ok != true || repo.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final files = await _repo.importGithub(widget.agentId, repo.text.trim(), branch: branch.text.trim());
      ref.invalidate(agentProvider(widget.agentId));
      if (mounted) showSnack(context, 'Imported ${files.length} files from ${repo.text.trim()}.');
      _reload();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Teach it with documents and notes. It searches this knowledge when it answers and says so when something isn’t covered.',
          style: TextStyle(color: nx.muted)),
      const SizedBox(height: 16),
      Wrap(spacing: 10, runSpacing: 10, children: [
        FilledButton.icon(onPressed: _busy ? null : _addText, icon: const Icon(Icons.notes_rounded, size: 18), label: const Text('Add text')),
        OutlinedButton.icon(onPressed: _busy ? null : _upload, icon: const Icon(Icons.upload_file_rounded, size: 18), label: const Text('Upload file')),
        OutlinedButton.icon(onPressed: _busy ? null : _github, icon: const Icon(Icons.hub_outlined, size: 18), label: const Text('From GitHub')),
      ]),
      const SizedBox(height: 6),
      Text('PDF, DOCX, Markdown, text, CSV, JSON, HTML and code, up to 8 MB. Passages are embedded for semantic search.', style: TextStyle(color: nx.faint, fontSize: 12)),
      if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
      const SizedBox(height: 20),
      FutureBuilder<List<KnowledgeSource>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) return ErrorView(message: errorText(snap.error!), onRetry: _reload);
          final list = snap.data!;
          if (list.isEmpty) {
            return const EmptyState(title: 'No knowledge yet', message: 'Add a style guide, product docs or notes so answers are grounded in your material.');
          }
          return Column(children: [
            for (final s in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SurfaceCard(
                  padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
                  child: Row(children: [
                    Icon(switch (s.sourceType) { 'file' => Icons.description_outlined, 'github' => Icons.hub_outlined, 'cli' => Icons.terminal_rounded, _ => Icons.notes_rounded }, color: nx.muted),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
                        Text('${(s.charCount / 1000).toStringAsFixed(1)}k characters, added ${relativeTime(s.createdAt)}',
                            style: TextStyle(color: nx.muted, fontSize: 12.5)),
                      ]),
                    ),
                    IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        final ok = await confirmDialog(context, title: 'Remove “${s.title}”?', message: 'The agent will no longer use it.', confirmLabel: 'Remove', destructive: true);
                        if (!ok) return;
                        try {
                          await _repo.deleteKnowledge(widget.agentId, s.id);
                          ref.invalidate(agentProvider(widget.agentId));
                          _reload();
                        } catch (e) {
                          if (context.mounted) showSnack(context, errorText(e));
                        }
                      },
                    ),
                  ]),
                ),
              ),
          ]);
        },
      ),
    ]);
  }
}

/* ---------------------------------------------------------------- Learning */

class _LearningTab extends ConsumerStatefulWidget {
  const _LearningTab({required this.agent});
  final Agent agent;
  @override
  ConsumerState<_LearningTab> createState() => _LearningTabState();
}

class _LearningTabState extends ConsumerState<_LearningTab> {
  AgentsRepository get _repo => ref.read(agentsRepositoryProvider);
  String get _id => widget.agent.id;
  late Future<List<Memory>> _memories = _repo.memories(_id);
  late Future<List<Example>> _examples = _repo.examples(_id);
  late Future<FinetuneState> _ft = _repo.finetune(_id);
  late Future<List<LearningEvent>> _events = _repo.events(_id);
  final _newMemory = TextEditingController();
  String _category = 'preference';

  void _reload() => setState(() {
        _memories = _repo.memories(_id);
        _examples = _repo.examples(_id);
        _ft = _repo.finetune(_id);
        _events = _repo.events(_id);
      });

  @override
  void dispose() {
    _newMemory.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    try {
      await action();
      ref.invalidate(agentProvider(_id));
      if (done != null && mounted) showSnack(context, done);
      _reload();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _editMemory(Memory m) async {
    final c = TextEditingController(text: m.content);
    final text = await showLiquidDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit memory'),
        content: SizedBox(width: 420, child: TextField(controller: c, minLines: 2, maxLines: 5, maxLength: 500, autofocus: true)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) await _run(() => _repo.updateMemory(_id, m.id, {'content': text}));
  }

  Future<void> _addExample() async {
    final input = TextEditingController();
    final output = TextEditingController();
    final ok = await showLiquidDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add an example'),
        content: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: input, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'When the user says…', alignLabelWithHint: true)),
            const SizedBox(height: 12),
            TextField(controller: output, minLines: 4, maxLines: 10, decoration: const InputDecoration(labelText: 'The agent should answer…', alignLabelWithHint: true)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add example')),
        ],
      ),
    );
    if (ok == true && input.text.trim().isNotEmpty && output.text.trim().isNotEmpty) {
      await _run(() => _repo.addExample(_id, input.text.trim(), output.text.trim()), 'Example added.');
    }
  }

  Future<void> _startFinetune() async {
    final c = TextEditingController(text: 'gpt-4o-mini-2024-07-18');
    final base = await showLiquidDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fine-tune with OpenAI'),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Your approved examples are uploaded to OpenAI with your key and a fine-tuning job starts. OpenAI bills your account for training and for using the resulting model.'),
            const SizedBox(height: 14),
            TextField(controller: c, decoration: const InputDecoration(labelText: 'Base model (a fine-tunable snapshot)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Start fine-tune')),
        ],
      ),
    );
    if (base != null && base.isNotEmpty) await _run(() => _repo.startFinetune(_id, base), 'Fine-tune started. It can take from minutes to hours.');
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (!widget.agent.learningEnabled)
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: nx.raised, borderRadius: BorderRadius.circular(14)),
          child: const Text('Learning from feedback is off for this agent. Turn it on in Persona to collect lessons automatically.'),
        ),
      Text('Memories', style: context.text.titleLarge),
      const SizedBox(height: 4),
      Text('Facts, preferences, standing instructions and lessons. Only the relevant ones are used for each message.', style: TextStyle(color: nx.muted)),
      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            controller: _newMemory,
            maxLength: 500,
            decoration: const InputDecoration(hintText: 'e.g. I deploy on Cloudflare Workers'),
            onSubmitted: (_) => _addMemory(),
          ),
        ),
        const SizedBox(width: 8),
        DropdownButton<String>(
          value: _category,
          underline: const SizedBox.shrink(),
          items: const [
            DropdownMenuItem(value: 'preference', child: Text('Preference')),
            DropdownMenuItem(value: 'fact', child: Text('Fact')),
            DropdownMenuItem(value: 'instruction', child: Text('Always do')),
          ],
          onChanged: (v) => setState(() => _category = v ?? 'preference'),
        ),
        IconButton(tooltip: 'Add memory', onPressed: _addMemory, icon: const Icon(Icons.add_circle_outline_rounded)),
      ]),
      FutureBuilder<List<Memory>>(
        future: _memories,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const ShimmerBars();
          if (snap.hasError) return Text(errorText(snap.error!), style: TextStyle(color: nx.danger));
          final all = snap.data!;
          final suggested = all.where((m) => m.suggested).toList();
          final list = all.where((m) => !m.suggested).toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (suggested.isNotEmpty) ...[
              const SizedBox(height: 8),
              GlassPanel(
                radius: 18,
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.auto_awesome, size: 18, color: NxColors.accentLavender),
                    const SizedBox(width: 8),
                    Text('${suggested.length} waiting for your approval', style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                  for (final m in suggested)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(m.content),
                            if (m.reason != null) Text('Why: ${m.reason}', style: TextStyle(fontSize: 12, color: nx.muted)),
                            Text('${_categoryLabel(m.category)} · ${(m.confidence * 100).round()}% confident', style: TextStyle(fontSize: 12, color: nx.faint)),
                          ]),
                        ),
                        IconButton(tooltip: 'Reject', icon: const Icon(Icons.close_rounded), onPressed: () => _run(() => _repo.updateMemory(_id, m.id, {'status': 'rejected'}))),
                        IconButton(tooltip: 'Approve', icon: Icon(Icons.check_rounded, color: nx.success), onPressed: () => _run(() => _repo.updateMemory(_id, m.id, {'status': 'active'}), 'Approved.')),
                      ]),
                    ),
                ]),
              ),
            ],
            if (list.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text('Nothing remembered yet.', style: TextStyle(color: nx.faint)))
            else ...[
              for (final m in list)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () => _editMemory(m),
                  leading: IconButton(
                    tooltip: m.pinned ? 'Unpin' : 'Pin: always use this',
                    icon: Icon(m.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 18),
                    onPressed: () => _run(() => _repo.updateMemory(_id, m.id, {'pinned': !m.pinned})),
                  ),
                  title: Text(m.content, style: TextStyle(color: m.enabled ? nx.ink : nx.faint)),
                  subtitle: Text(
                    '${_categoryLabel(m.category)}${m.source != 'manual' ? ' · learned from ${m.source}' : ''}${m.reason != null && m.source != 'manual' ? '\n${m.reason}' : ''}',
                    style: TextStyle(fontSize: 12, color: m.source != 'manual' ? NxColors.accentLavender : nx.muted),
                  ),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    LiquidSwitch(value: m.enabled, onChanged: (v) => _run(() => _repo.updateMemory(_id, m.id, {'enabled': v}))),
                    IconButton(tooltip: 'Delete', icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => _run(() => _repo.deleteMemory(_id, m.id))),
                  ]),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    if (await confirmDialog(context, title: 'Clear learned memories?', message: 'Removes everything the agent learned on its own. Memories you added stay.', confirmLabel: 'Clear', destructive: true)) {
                      await _run(() => _repo.clearMemories(_id), 'Learned memories cleared.');
                    }
                  },
                  child: Text('Clear learned memories', style: TextStyle(color: nx.danger)),
                ),
              ),
            ],
          ]);
        },
      ),
      const SizedBox(height: 32),
      Row(children: [
        Expanded(child: Text('Approved examples', style: context.text.titleLarge)),
        TextButton.icon(onPressed: _addExample, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Add')),
      ]),
      Text('Answers you gave a thumbs-up, plus ones you write. They guide style now and become fine-tuning data later.', style: TextStyle(color: nx.muted)),
      const SizedBox(height: 8),
      FutureBuilder<List<Example>>(
        future: _examples,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const ShimmerBars();
          if (snap.hasError) return Text(errorText(snap.error!), style: TextStyle(color: nx.danger));
          final list = snap.data!;
          if (list.isEmpty) return Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text('Give a thumbs-up to a good answer in chat to save it here.', style: TextStyle(color: nx.faint)));
          return Column(children: [
            for (final e in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SurfaceCard(
                  padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(e.input.replaceAll(RegExp(r'<attachment[\s\S]*</attachment>'), '[attachment]'),
                            maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text(e.output, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: nx.muted)),
                      ]),
                    ),
                    Column(children: [
                      LiquidSwitch(value: e.approved, onChanged: (v) => _run(() => _repo.updateExample(_id, e.id, {'approved': v}))),
                      IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded, size: 20), onPressed: () => _run(() => _repo.deleteExample(_id, e.id))),
                    ]),
                  ]),
                ),
              ),
          ]);
        },
      ),
      const SizedBox(height: 32),
      SurfaceCard(
        onTap: () => DefaultTabController.of(context).animateTo(3),
        child: Row(children: [
          const Icon(Icons.tune_rounded),
          const SizedBox(width: 12),
          const Expanded(child: Text('Fine-tuning moved to the Tune tab: free instant tuning, datasets and weight fine-tunes.')),
          Icon(Icons.chevron_right_rounded, color: nx.muted),
        ]),
      ),
      const SizedBox(height: 32),
      Text('Learning history', style: context.text.titleLarge),
      const SizedBox(height: 4),
      Text('Every change to what this agent knows, newest first.', style: TextStyle(color: nx.muted)),
      const SizedBox(height: 12),
      FutureBuilder<List<LearningEvent>>(
        future: _events,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const ShimmerBars();
          final events = snap.data ?? const <LearningEvent>[];
          if (events.isEmpty) return Text('No learning yet.', style: TextStyle(color: nx.faint));
          return Column(children: [
            for (var i = 0; i < events.length; i++)
              IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(
                    width: 28,
                    child: Column(children: [
                      Container(
                        width: 12,
                        height: 12,
                        margin: const EdgeInsets.only(top: 4),
                        decoration: BoxDecoration(shape: BoxShape.circle, color: _eventColor(events[i].type, nx)),
                      ),
                      if (i < events.length - 1) Expanded(child: Container(width: 1.5, color: nx.border)),
                    ]),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(events[i].summary),
                        Text(relativeTime(events[i].createdAt), style: TextStyle(fontSize: 12, color: nx.faint)),
                      ]),
                    ),
                  ),
                ]),
              ),
          ]);
        },
      ),
    ]);
  }

  Color _eventColor(String type, NxColors nx) => switch (type) {
        'memory' || 'approved' => NxColors.accentLavender,
        'suggestion' => NxColors.accentPink,
        'example' => nx.success,
        'knowledge' => NxColors.accentBlue,
        'rejected' || 'cleared' => nx.danger,
        _ => nx.muted,
      };

  Future<void> _addMemory() async {
    final text = _newMemory.text.trim();
    if (text.isEmpty) return;
    _newMemory.clear();
    await _run(() => _repo.addMemory(_id, text, _category), 'Memory saved.');
  }

  String _categoryLabel(String c) => switch (c) {
        'lesson' => 'Lesson',
        'instruction' => 'Always do',
        'preference' => 'Preference',
        _ => 'Fact',
      };
}

/* ---------------------------------------------------------------- API */

class _ApiTab extends ConsumerStatefulWidget {
  const _ApiTab({required this.agent});
  final Agent agent;
  @override
  ConsumerState<_ApiTab> createState() => _ApiTabState();
}

class _ApiTabState extends ConsumerState<_ApiTab> {
  AgentsRepository get _repo => ref.read(agentsRepositoryProvider);
  late Future<List<AgentApiKey>> _keys = _repo.apiKeys(widget.agent.id);
  void _reload() => setState(() => _keys = _repo.apiKeys(widget.agent.id));

  Future<void> _create() async {
    final cfg = await showLiquidDialog<_KeyConfig>(context: context, builder: (_) => const _KeyConfigDialog());
    if (cfg == null) return;
    try {
      final secret = await _repo.createApiKey(widget.agent.id, cfg.name, scopes: cfg.scopes, settings: cfg.settings, expiresAt: cfg.expiresAt);
      _reload();
      if (!mounted) return;
      await showLiquidDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Copy your key now'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('This is the only time the full key is shown. Store it in your app’s server-side secrets, never in client code.'),
              const SizedBox(height: 14),
              CopyableCode(secret, label: 'API key'),
            ]),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('I’ve saved it'))],
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final base = AppConfig.publicApiBase;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Use ${widget.agent.name} in your own apps', style: context.text.titleLarge),
      const SizedBox(height: 4),
      Text('The endpoint is OpenAI-compatible: point any OpenAI SDK at this base URL with an agent key. Requests use this agent’s instructions, memories, knowledge and examples, and are billed to your provider key.',
          style: TextStyle(color: nx.muted)),
      const SizedBox(height: 16),
      CopyableCode(base, label: 'Base URL'),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: Text('API keys', style: context.text.titleMedium)),
        FilledButton.icon(onPressed: _create, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Create API key')),
      ]),
      const SizedBox(height: 8),
      FutureBuilder<List<AgentApiKey>>(
        future: _keys,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const ShimmerBars();
          if (snap.hasError) return Text(errorText(snap.error!), style: TextStyle(color: nx.danger));
          final keys = snap.data!;
          if (keys.isEmpty) return Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text('No keys yet.', style: TextStyle(color: nx.faint)));
          return Column(children: [
            for (final k in keys)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.vpn_key_outlined),
                title: Text(k.name),
                subtitle: Text('${k.keyPrefix}…  ·  ${k.scopes.join(', ')}  ·  ${k.requestCount} requests'
                    '${k.settings.rateLimitPerMinute != null ? '  ·  ${k.settings.rateLimitPerMinute}/min' : ''}'
                    '${k.settings.dailyCap != null ? '  ·  ${k.settings.dailyCap}/day' : ''}'
                    '${k.expiresAt != null ? '  ·  expires ${k.expiresAt!.toLocal().toString().substring(0, 10)}' : ''}'),
                onTap: () async {
                  final cfg = await showLiquidDialog<_KeyConfig>(context: context, builder: (_) => _KeyConfigDialog(existing: k));
                  if (cfg == null) return;
                  try {
                    await _repo.updateApiKey(widget.agent.id, k.id, scopes: cfg.scopes, settings: cfg.settings, expiresAt: cfg.expiresAt);
                    _reload();
                    if (context.mounted) showSnack(context, 'Key settings saved.');
                  } catch (e) {
                    if (context.mounted) showSnack(context, errorText(e));
                  }
                },
                trailing: TextButton(
                  onPressed: () async {
                    final ok = await confirmDialog(context, title: 'Revoke “${k.name}”?', message: 'Apps using this key stop working immediately.', confirmLabel: 'Revoke', destructive: true);
                    if (!ok) return;
                    try {
                      await _repo.revokeApiKey(widget.agent.id, k.id);
                      _reload();
                    } catch (e) {
                      if (context.mounted) showSnack(context, errorText(e));
                    }
                  },
                  child: Text('Revoke', style: TextStyle(color: nx.danger)),
                ),
              ),
          ]);
        },
      ),
      const SizedBox(height: 24),
      Text('Examples', style: context.text.titleMedium),
      const SizedBox(height: 10),
      CopyableCode(label: 'cURL', '''curl $base/chat/completions \\
  -H "Authorization: Bearer \$RABBIT_API_KEY" \\
  -H "Content-Type: application/json" \\
  -d '{"messages":[{"role":"user","content":"Hello!"}]}\''''),
      const SizedBox(height: 10),
      CopyableCode(label: 'JavaScript (openai SDK)', '''import OpenAI from "openai";

const client = new OpenAI({ baseURL: "$base", apiKey: process.env.RABBIT_API_KEY });
const res = await client.chat.completions.create({
  model: "${widget.agent.id}",
  messages: [{ role: "user", content: "Hello!" }],
});
console.log(res.choices[0].message.content);'''),
      const SizedBox(height: 10),
      CopyableCode(label: 'Python (openai SDK)', '''from openai import OpenAI
import os

client = OpenAI(base_url="$base", api_key=os.environ["RABBIT_API_KEY"])
stream = client.chat.completions.create(
    model="${widget.agent.id}",
    messages=[{"role": "user", "content": "Hello!"}],
    stream=True,
)
for chunk in stream:
    print(chunk.choices[0].delta.content or "", end="")'''),
    ]);
  }
}


class _KeyConfig {
  _KeyConfig(this.name, this.scopes, this.settings, this.expiresAt);
  final String name;
  final List<String> scopes;
  final KeySettings settings;
  final DateTime? expiresAt;
}

/// API key customization: scopes, limits, model behaviour, origin lock and expiry.
class _KeyConfigDialog extends StatefulWidget {
  const _KeyConfigDialog({this.existing});
  final AgentApiKey? existing;
  @override
  State<_KeyConfigDialog> createState() => _KeyConfigDialogState();
}

class _KeyConfigDialogState extends State<_KeyConfigDialog> {
  late final _name = TextEditingController(text: widget.existing?.name ?? 'My app');
  late final Set<String> _scopes = {...(widget.existing?.scopes ?? const ['chat'])};
  late final _rpm = TextEditingController(text: widget.existing?.settings.rateLimitPerMinute?.toString() ?? '');
  late final _daily = TextEditingController(text: widget.existing?.settings.dailyCap?.toString() ?? '');
  late final _maxTokens = TextEditingController(text: widget.existing?.settings.maxTokens?.toString() ?? '');
  late final _origins = TextEditingController(text: widget.existing?.settings.allowedOrigins.join(', ') ?? '');
  late double? _temperature = widget.existing?.settings.temperature;
  late bool _allowSystem = widget.existing?.settings.allowSystemPrompt ?? true;
  late bool _web = widget.existing?.settings.webSearch ?? false;
  late DateTime? _expires = widget.existing?.expiresAt;
  String? _error;

  static const _scopeInfo = {
    'chat': ('Chat', 'Call /chat/completions'),
    'knowledge:write': ('Teach', 'Push knowledge (CLI, GitHub import)'),
    'resume:grade': ('Grade resumes', 'Call /resume/grade'),
  };

  @override
  void dispose() {
    for (final c in [_name, _rpm, _daily, _maxTokens, _origins]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _int(TextEditingController c) => c.text.trim().isEmpty ? null : int.tryParse(c.text.trim());

  void _save() {
    final origins = _origins.text.split(',').map((o) => o.trim()).where((o) => o.isNotEmpty).toList();
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Give the key a name.');
    if (_scopes.isEmpty) return setState(() => _error = 'Pick at least one permission.');
    if (origins.any((o) => !RegExp(r'^https?://[^/]+$').hasMatch(o))) return setState(() => _error = 'Origins look like https://app.example.com (no path).');
    for (final c in [_rpm, _daily, _maxTokens]) {
      if (c.text.trim().isNotEmpty && _int(c) == null) return setState(() => _error = 'Limits must be whole numbers.');
    }
    Navigator.pop(
      context,
      _KeyConfig(
        _name.text.trim(),
        _scopes.toList(),
        KeySettings(
          rateLimitPerMinute: _int(_rpm),
          dailyCap: _int(_daily),
          maxTokens: _int(_maxTokens),
          temperature: _temperature,
          allowSystemPrompt: _allowSystem,
          allowedOrigins: origins,
          webSearch: _web,
        ),
        _expires,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    Widget num(TextEditingController c, String label, String hint) => Expanded(
          child: TextField(controller: c, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: label, hintText: hint)),
        );
    return AlertDialog(
      title: Text(widget.existing == null ? 'Create API key' : 'Key settings'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(controller: _name, maxLength: 60, decoration: const InputDecoration(labelText: 'Key name')),
            Text('Permissions', style: context.text.titleSmall),
            for (final e in _scopeInfo.entries)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _scopes.contains(e.key),
                title: Text(e.value.$1),
                subtitle: Text(e.value.$2),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _scopes.add(e.key);
                  } else {
                    _scopes.remove(e.key);
                  }
                }),
              ),
            const SizedBox(height: 8),
            Text('Limits (leave blank for none)', style: context.text.titleSmall),
            const SizedBox(height: 8),
            Row(children: [num(_rpm, 'Requests / minute', 'e.g. 30'), const SizedBox(width: 10), num(_daily, 'Requests / day', 'e.g. 1000')]),
            const SizedBox(height: 10),
            Row(children: [num(_maxTokens, 'Max tokens per reply', 'e.g. 800'), const SizedBox(width: 10), const Expanded(child: SizedBox())]),
            const SizedBox(height: 16),
            Text('Behaviour', style: context.text.titleSmall),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _temperature != null,
              title: const Text('Fix creativity'),
              subtitle: Text(_temperature == null ? 'Callers or the agent decide' : 'Always ${_temperature!.toStringAsFixed(1)}'),
              onChanged: (v) => setState(() => _temperature = v ? 0.7 : null),
            ),
            if (_temperature != null)
              Slider(value: _temperature!, min: 0, max: 1.5, divisions: 15, label: _temperature!.toStringAsFixed(1), onChanged: (v) => setState(() => _temperature = v)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _allowSystem,
              title: const Text('Allow caller system prompts'),
              subtitle: const Text('Off = apps can’t add instructions on top of the agent’s'),
              onChanged: (v) => setState(() => _allowSystem = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _web,
              title: const Text('Web search on every request'),
              subtitle: const Text('DuckDuckGo results are added with citations'),
              onChanged: (v) => setState(() => _web = v),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _origins,
              decoration: const InputDecoration(labelText: 'Allowed browser origins (optional)', hintText: 'https://app.example.com, https://admin.example.com'),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text(_expires == null ? 'Never expires' : 'Expires ${_expires!.toLocal().toString().substring(0, 10)}')),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    firstDate: DateTime.now().add(const Duration(days: 1)),
                    lastDate: DateTime.now().add(const Duration(days: 730)),
                    initialDate: _expires ?? DateTime.now().add(const Duration(days: 90)),
                  );
                  if (d != null) setState(() => _expires = d);
                },
                child: const Text('Set expiry'),
              ),
              if (_expires != null) TextButton(onPressed: () => setState(() => _expires = null), child: const Text('Clear')),
            ]),
            if (_error != null) Text(_error!, style: TextStyle(color: nx.danger)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: Text(widget.existing == null ? 'Create key' : 'Save')),
      ],
    );
  }
}


/* ---------------------------------------------------------------- Tune */

/// Fine-tune studio: build a dataset (AI-drafted, imported or from feedback), run a free
/// measured instant tune, or train real weights on OpenAI / Together with your key.
class _TuneTab extends ConsumerStatefulWidget {
  const _TuneTab({required this.agent});
  final Agent agent;
  @override
  ConsumerState<_TuneTab> createState() => _TuneTabState();
}

class _TuneTabState extends ConsumerState<_TuneTab> {
  AgentsRepository get _repo => ref.read(agentsRepositoryProvider);
  String get _id => widget.agent.id;
  final _goal = TextEditingController();
  late Future<List<Example>> _examples = _repo.examples(_id);
  late Future<List<TuningRun>> _runs = _repo.tuningRuns(_id);
  late Future<FinetuneState> _ft = _repo.finetune(_id);
  bool _busy = false;
  String _busyLabel = '';
  double _count = 8;
  String _provider = 'openai';

  void _reload() => setState(() {
        _examples = _repo.examples(_id);
        _runs = _repo.tuningRuns(_id);
        _ft = _repo.finetune(_id);
      });

  @override
  void dispose() {
    _goal.dispose();
    super.dispose();
  }

  Future<void> _run(String label, Future<void> Function() f, [String? done]) async {
    setState(() {
      _busy = true;
      _busyLabel = label;
    });
    try {
      await f();
      ref.invalidate(agentProvider(_id));
      if (done != null && mounted) showSnack(context, done);
      _reload();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['jsonl', 'json', 'csv', 'txt'], withData: true);
    final f = r?.files.single;
    if (f?.bytes == null) return;
    await _run('Importing', () async {
      final n = await _repo.importDataset(_id, String.fromCharCodes(f!.bytes!));
      if (mounted) showSnack(context, 'Imported $n examples.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    Widget step(int n, String title, String sub) => Padding(
          padding: const EdgeInsets.only(bottom: 10, top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, gradient: NxColors.accentGradient),
              child: Text('$n', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: context.text.titleLarge),
                Text(sub, style: TextStyle(color: nx.muted)),
              ]),
            ),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Reveal(
        child: TextField(
          controller: _goal,
          onChanged: (_) => setState(() {}),
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'What should this agent be great at?', alignLabelWithHint: true, hintText: 'e.g. Review Flutter pull requests: flag state-management bugs, suggest Riverpod fixes, keep it under 150 words.'),
        ),
      ),
      const SizedBox(height: 18),
      Reveal(index: 1, child: step(1, 'Training data', 'Approved examples teach the agent. Draft them with AI, import a dataset, or 👍 good answers in chat.')),
      Reveal(
        index: 2,
        child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DepthButton(
            onPressed: _busy || _goal.text.trim().length < 5
                ? null
                : () => _run('Drafting examples', () async {
                      final n = await _repo.draftExamples(_id, _goal.text.trim(), _count.round());
                      if (mounted) showSnack(context, 'Drafted $n examples. Review them below.');
                    }),
            height: 44,
            child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.auto_awesome, size: 18), const SizedBox(width: 8), Text('Draft ${_count.round()} with AI')]),
          ),
          SizedBox(width: 150, child: Slider(value: _count, min: 3, max: 12, divisions: 9, label: '${_count.round()}', onChanged: (v) => setState(() => _count = v))),
          DepthButton(onPressed: _busy ? null : _import, variant: DepthVariant.glass, height: 44, child: const Text('Import JSONL / CSV')),
        ]),
      ),
      const SizedBox(height: 10),
      FutureBuilder<List<Example>>(
        future: _examples,
        builder: (context, snap) {
          if (!snap.hasData) return const ShimmerBars();
          final drafts = snap.data!.where((e) => !e.approved).toList();
          final approved = snap.data!.where((e) => e.approved).length;
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              AnimatedCount(approved, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
              Text('  approved examples', style: TextStyle(color: nx.muted)),
              if (drafts.isNotEmpty) Text('  ·  ${drafts.length} drafts to review', style: const TextStyle(color: NxColors.accentLavender, fontWeight: FontWeight.w600)),
            ]),
            for (final (i, e) in drafts.take(12).indexed)
              Reveal(
                index: i,
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: SurfaceCard(
                    padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(e.input, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(e.output, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: nx.muted, fontSize: 13)),
                        ]),
                      ),
                      IconButton(tooltip: 'Discard', icon: const Icon(Icons.close_rounded), onPressed: () => _run('Updating', () => _repo.deleteExample(_id, e.id))),
                      IconButton(tooltip: 'Approve', icon: Icon(Icons.check_rounded, color: nx.success), onPressed: () => _run('Updating', () => _repo.updateExample(_id, e.id, {'approved': true}))),
                    ]),
                  ),
                ),
              ),
            if (drafts.length > 1)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => _run('Approving', () async {
                    for (final e in drafts) {
                      await _repo.updateExample(_id, e.id, {'approved': true});
                    }
                  }, 'All drafts approved.'),
                  child: const Text('Approve all drafts'),
                ),
              ),
          ]);
        },
      ),
      const SizedBox(height: 24),
      Reveal(
        index: 3,
        child: SurfaceCard(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
          child: _AutoRetrainSwitch(agent: widget.agent),
        ),
      ),
      const SizedBox(height: 14),
      Reveal(index: 3, child: step(2, 'Instant tune · free', 'Optimizes the agent’s instructions on your examples, then proves it on held-out ones. Works with any model, including the free tier.')),
      DepthButton(
        onPressed: _busy ? null : () => _run('Tuning and evaluating', () async => _repo.instantTune(_id, _goal.text.trim()), 'Tuning finished. Compare the scores below.'),
        height: 50,
        child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.bolt_rounded), SizedBox(width: 8), Text('Run instant tune')]),
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 350),
        child: _busy
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Row(children: [
                  DotFace(size: 64, mood: FaceMood.thinking, style: AvatarStyle.of(widget.agent.avatarStyle), palette: DotPalette.of(widget.agent.color)),
                  const SizedBox(width: 12),
                  Expanded(child: RotatingHint(hints: ['$_busyLabel…', 'Writing candidate instructions…', 'Answering held-out examples…', 'Judging against your references…'], style: TextStyle(color: nx.muted))),
                ]),
              )
            : const SizedBox(width: double.infinity),
      ),
      const SizedBox(height: 12),
      FutureBuilder<List<TuningRun>>(
        future: _runs,
        builder: (context, snap) {
          if (!snap.hasData) return const ShimmerBars();
          final runs = snap.data!.where((r) => r.kind == 'prompt').toList();
          if (runs.isEmpty) return Text('No tuning runs yet.', style: TextStyle(color: nx.faint));
          return Column(children: [for (final (i, r) in runs.take(5).indexed) Reveal(index: i, child: _RunCard(run: r, onApply: (revert) async {
            await _run('Saving', () => _repo.applyRun(_id, r.id, revert: revert), revert ? 'Reverted.' : 'Tuned instructions applied.');
            if (!revert && context.mounted) celebrate(context);
          }))]);
        },
      ),
      const SizedBox(height: 28),
      Reveal(index: 4, child: step(3, 'Weight fine-tune', 'Train a custom model on your approved examples with your own key. The provider bills training and usage.')),
      SegmentedButton<String>(
        segments: const [ButtonSegment(value: 'openai', label: Text('OpenAI')), ButtonSegment(value: 'together', label: Text('Together AI (LoRA)'))],
        selected: {_provider},
        onSelectionChanged: (v) => setState(() => _provider = v.first),
      ),
      const SizedBox(height: 12),
      FutureBuilder<FinetuneState>(
        future: _ft,
        builder: (context, snap) {
          if (!snap.hasData) return const ShimmerBars();
          final ft = snap.data!;
          final ready = ft.exampleCount >= ft.minExamples;
          return SurfaceCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${ft.exampleCount} of ${ft.minExamples} approved examples needed', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              AnimatedBar(value: ft.exampleCount / ft.minExamples),
              const SizedBox(height: 14),
              Wrap(spacing: 10, runSpacing: 10, children: [
                DepthButton(
                  onPressed: !ready || _busy
                      ? null
                      : () async {
                          final base = _provider == 'openai' ? 'gpt-4o-mini-2024-07-18' : 'meta-llama/Meta-Llama-3.1-8B-Instruct-Reference';
                          final c = TextEditingController(text: base);
                          final model = await showLiquidDialog<String>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: Text('Fine-tune on ${_provider == 'openai' ? 'OpenAI' : 'Together AI'}'),
                              content: SizedBox(width: 420, child: TextField(controller: c, decoration: const InputDecoration(labelText: 'Base model (must be fine-tunable)'))),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                                FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Start')),
                              ],
                            ),
                          );
                          if (model != null && model.isNotEmpty) await _run('Starting fine-tune', () => _repo.startFinetune(_id, model, provider: _provider), 'Fine-tune started.');
                        },
                  height: 44,
                  child: const Text('Start fine-tune'),
                ),
                if (ft.jobs.isNotEmpty) DepthButton(onPressed: () => _run('Refreshing', () => _repo.refreshFinetune(_id)), variant: DepthVariant.glass, height: 44, child: const Text('Refresh status')),
              ]),
              for (final j in ft.jobs) ...[
                const Divider(height: 28),
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${j.baseModel} · ${j.status}', style: const TextStyle(fontWeight: FontWeight.w500)),
                      Text(j.fineTunedModel ?? j.error ?? '${j.exampleCount} examples, started ${relativeTime(j.createdAt)}', style: TextStyle(color: j.error != null ? nx.danger : nx.muted, fontSize: 12.5)),
                    ]),
                  ),
                  if (j.status == 'succeeded' && j.fineTunedModel != null)
                    DepthButton(
                      onPressed: widget.agent.model == j.fineTunedModel ? null : () => _run('Switching model', () => _repo.applyFinetune(_id, j.id), 'Agent now uses its fine-tuned model.'),
                      height: 40,
                      child: Text(widget.agent.model == j.fineTunedModel ? 'In use' : 'Use model'),
                    ),
                ]),
              ],
            ]),
          );
        },
      ),
    ]);
  }
}

class _RunCard extends StatefulWidget {
  const _RunCard({required this.run, required this.onApply});
  final TuningRun run;
  final ValueChanged<bool> onApply;
  @override
  State<_RunCard> createState() => _RunCardState();
}

class _RunCardState extends State<_RunCard> {
  bool _showPrompt = false;
  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final r = widget.run;
    final delta = (r.tuned ?? 0) - (r.baseline ?? 0);
    Widget bar(String label, double? v, Color c) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            SizedBox(width: 70, child: Text(label, style: TextStyle(color: nx.muted, fontSize: 13))),
            Expanded(child: AnimatedBar(value: (v ?? 0) / 10, color: c, height: 10)),
            SizedBox(width: 44, child: Align(alignment: Alignment.centerRight, child: AnimatedCount(v ?? 0, decimals: 1, style: const TextStyle(fontWeight: FontWeight.w700)))),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassPanel(
        radius: 22,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(r.goal.isEmpty ? 'Instant tune' : r.goal, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), color: (delta > 0 ? nx.success : nx.danger).withValues(alpha: 0.14)),
              child: Text('${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(1)}', style: TextStyle(color: delta > 0 ? nx.success : nx.danger, fontWeight: FontWeight.w800)),
            ),
          ]),
          Text('${r.cases.length} held-out examples · ${relativeTime(r.createdAt)}', style: TextStyle(color: nx.faint, fontSize: 12)),
          const SizedBox(height: 12),
          bar('Before', r.baseline, nx.faint),
          bar('Tuned', r.tuned, NxColors.accentLavender),
          TextButton.icon(
            onPressed: () => setState(() => _showPrompt = !_showPrompt),
            icon: AnimatedRotation(turns: _showPrompt ? 0.5 : 0, duration: const Duration(milliseconds: 250), child: const Icon(Icons.keyboard_arrow_down_rounded)),
            label: Text(_showPrompt ? 'Hide instructions' : 'Compare instructions'),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 300),
            child: _showPrompt
                ? Column(children: [CopyableCode(r.before ?? '', label: 'Before'), const SizedBox(height: 8), CopyableCode(r.after ?? '', label: 'Tuned')])
                : const SizedBox(width: double.infinity),
          ),
          const SizedBox(height: 8),
          Row(children: [
            if (!r.applied) DepthButton(onPressed: () => widget.onApply(false), height: 40, child: const Text('Apply tuned instructions')),
            if (r.applied) ...[
              Icon(Icons.check_circle_rounded, color: nx.success, size: 18),
              const SizedBox(width: 6),
              const Text('Applied'),
              const Spacer(),
              DepthButton(onPressed: () => widget.onApply(true), variant: DepthVariant.glass, height: 40, child: const Text('Revert')),
            ],
          ]),
        ]),
      ),
    );
  }
}


/// The agent retrains itself hourly once it has 5+ new approved examples, and keeps the
/// new instructions only if they score clearly higher on held-out examples.
class _AutoRetrainSwitch extends ConsumerStatefulWidget {
  const _AutoRetrainSwitch({required this.agent});
  final Agent agent;
  @override
  ConsumerState<_AutoRetrainSwitch> createState() => _AutoRetrainSwitchState();
}

class _AutoRetrainSwitchState extends ConsumerState<_AutoRetrainSwitch> {
  late bool _on = widget.agent.autoRetrain;
  @override
  Widget build(BuildContext context) => Row(children: [
        const LiquidIcon(Icons.autorenew_rounded, color: NxColors.indigo),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Retrain itself', style: TextStyle(fontWeight: FontWeight.w700)),
            Text('After 5 new approved examples it re-tunes and keeps the result only if it scores higher. Every decision appears in Learning history.',
                style: TextStyle(color: context.nx.muted, fontSize: 12.5)),
          ]),
        ),
        LiquidSwitch(
          value: _on,
          onChanged: (v) async {
            setState(() => _on = v);
            try {
              await ref.read(agentsRepositoryProvider).update(widget.agent.id, {'autoRetrain': v});
            } catch (e) {
              setState(() => _on = !v);
              if (context.mounted) showSnack(context, errorText(e));
            }
          },
        ),
      ]);
}
