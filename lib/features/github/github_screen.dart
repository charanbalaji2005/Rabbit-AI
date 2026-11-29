import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/glass.dart';
import '../agents/agents_repository.dart';
import '../../widgets/motion.dart';

class _Repo {
  _Repo(this.fullName, this.description, this.private, this.stars, this.language);
  final String fullName;
  final String? description, language;
  final bool private;
  final int stars;
}

final _statusProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) async => Map<String, dynamic>.from(await ref.read(apiProvider).get('/v1/github/status') as Map));

class GithubScreen extends ConsumerStatefulWidget {
  const GithubScreen({super.key});
  @override
  ConsumerState<GithubScreen> createState() => _GithubScreenState();
}

class _GithubScreenState extends ConsumerState<GithubScreen> {
  final _token = TextEditingController();
  final _user = TextEditingController();
  List<_Repo>? _repos;
  bool _busy = false;
  String? _error;

  ApiClient get _api => ref.read(apiProvider);

  @override
  void dispose() {
    _token.dispose();
    _user.dispose();
    super.dispose();
  }

  Future<void> _wrap(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadRepos({String? user}) => _wrap(() async {
        final d = await _api.get('/v1/github/repos', query: user == null || user.isEmpty ? null : {'user': user}) as Map;
        setState(() => _repos = (d['repos'] as List).map((r) {
              final m = r as Map;
              return _Repo(m['fullName'] as String, m['description'] as String?, m['private'] as bool, (m['stars'] as num).toInt(), m['language'] as String?);
            }).toList());
      });

  Future<void> _import(_Repo repo) async {
    final agents = await ref.read(agentsRepositoryProvider).list();
    if (!mounted) return;
    if (agents.isEmpty) {
      showSnack(context, 'Create an agent first, then import repos into its knowledge.');
      return;
    }
    final agent = await showModalBottomSheet<Agent>(
      context: context,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        Padding(padding: const EdgeInsets.all(16), child: Text('Teach ${repo.fullName} to…', style: Theme.of(ctx).textTheme.titleMedium)),
        for (final a in agents) ListTile(title: Text(a.name), subtitle: Text(a.model), onTap: () => Navigator.pop(ctx, a)),
      ]),
    );
    if (agent == null) return;
    await _wrap(() async {
      final files = await ref.read(agentsRepositoryProvider).importGithub(agent.id, repo.fullName);
      ref.invalidate(agentsListProvider);
      if (mounted) showSnack(context, '${agent.name} learned ${files.length} files from ${repo.fullName}.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    final status = ref.watch(_statusProvider);
    return SingleChildScrollView(
      child: PageBody(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const PageTitle('GitHub', subtitle: 'Import repositories into an agent’s knowledge, and enrich resume grades with real GitHub activity.'),
          status.when(
            loading: () => const ShimmerBars(),
            error: (e, _) => Text(errorText(e), style: TextStyle(color: nx.danger)),
            data: (s) => GlassPanel(
              radius: 20,
              padding: const EdgeInsets.all(16),
              child: s['connected'] == true
                  ? Row(children: [
                      const Icon(Icons.check_circle_rounded, color: Color(0xFF1F8A5B)),
                      const SizedBox(width: 12),
                      Expanded(child: Text('Connected as @${s['login']}  ·  ${s['hint']}', style: const TextStyle(fontWeight: FontWeight.w500))),
                      TextButton(
                        onPressed: () => _wrap(() async {
                          await _api.delete('/v1/github/token');
                          ref.invalidate(_statusProvider);
                          setState(() => _repos = null);
                        }),
                        child: Text('Disconnect', style: TextStyle(color: nx.danger)),
                      ),
                    ])
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Connect a token for private repos and higher rate limits', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text('Create a fine-grained token at github.com/settings/tokens with read-only “Contents” and “Metadata”. It’s encrypted like your other keys.',
                          style: TextStyle(color: nx.muted, fontSize: 13)),
                      const SizedBox(height: 12),
                      TextField(controller: _token, obscureText: true, decoration: const InputDecoration(labelText: 'GitHub token (github_pat_…)')),
                      const SizedBox(height: 12),
                      DepthButton(
                        onPressed: _busy
                            ? null
                            : () => _wrap(() async {
                                  await _api.put('/v1/github/token', {'token': _token.text.trim()});
                                  _token.clear();
                                  ref.invalidate(_statusProvider);
                                  await _loadRepos();
                                }),
                        height: 46,
                        child: const Text('Connect GitHub'),
                      ),
                    ]),
            ),
          ),
          const SizedBox(height: 20),
          Text('Browse repositories', style: context.text.titleMedium),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _user,
                decoration: const InputDecoration(hintText: 'Any GitHub username (blank = your repos)'),
                onSubmitted: (v) => _loadRepos(user: v.trim()),
              ),
            ),
            const SizedBox(width: 8),
            DepthButton(onPressed: _busy ? null : () => _loadRepos(user: _user.text.trim()), variant: DepthVariant.light, height: 50, child: const Text('Load')),
          ]),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: nx.danger))),
          const SizedBox(height: 12),
          for (final r in _repos ?? const <_Repo>[])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SurfaceCard(
                padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                child: Row(children: [
                  Icon(r.private ? Icons.lock_outline_rounded : Icons.book_outlined, color: nx.muted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.fullName, style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (r.description != null) Text(r.description!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: nx.muted, fontSize: 13)),
                      Text('${r.language ?? 'Mixed'}  ·  ★ ${r.stars}', style: TextStyle(color: nx.faint, fontSize: 12)),
                    ]),
                  ),
                  DepthButton(onPressed: _busy ? null : () => _import(r), height: 38, variant: DepthVariant.light, padding: const EdgeInsets.symmetric(horizontal: 14), child: const Text('Teach agent')),
                ]),
              ),
            ),
          const SizedBox(height: 20),
          Text('From the terminal', style: context.text.titleMedium),
          const SizedBox(height: 8),
          const CopyableCode('npm i -g ./cli          # from the Rabbit AI repo\nnexora login            # base URL + an agent key with “Teach”\nnexora github import owner/repo   # uses `gh auth token`\nnexora knowledge push .           # teach from a local repo', label: 'rabbit CLI'),
          const SizedBox(height: 8),
          TextButton(onPressed: () => context.go('/docs'), child: const Text('Full CLI and API docs')),
          const SizedBox(height: 40),
        ]),
      ),
    );
  }
}
