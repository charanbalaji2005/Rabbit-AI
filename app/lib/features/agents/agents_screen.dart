import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../core/util.dart';
import '../../widgets/common.dart';
import '../../widgets/dot_face.dart';
import '../../widgets/motion.dart';
import '../../widgets/glass.dart';
import 'agents_repository.dart';

/// Dashboard: every agent the user has built and how much each has learned.
class AgentsScreen extends ConsumerWidget {
  const AgentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agents = ref.watch(agentsListProvider);
    return RefreshIndicator(
      onRefresh: () => ref.refresh(agentsListProvider.future),
      child: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: PageBody(
            maxWidth: 1100,
            child: PageTitle(
              'Your agents',
              subtitle: 'Each agent learns from your feedback, knowledge and memories.',
              trailing: DepthButton(
                onPressed: () => context.go('/agents/new'),
                height: 44,
                child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add_rounded, size: 20), SizedBox(width: 6), Text('New agent')]),
              ),
            ),
          ),
        ),
        ...agents.when(
          loading: () => [const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))],
          error: (e, _) => [SliverFillRemaining(child: ErrorView(message: errorText(e), onRetry: () => ref.invalidate(agentsListProvider)))],
          data: (list) => list.isEmpty
              ? [const SliverToBoxAdapter(child: _Empty())]
              : [
                  SliverToBoxAdapter(
                    child: PageBody(
                      maxWidth: 1100,
                      child: LayoutBuilder(builder: (context, c) {
                        final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 560 ? 2 : 1);
                        final w = (c.maxWidth - (cols - 1) * 14) / cols;
                        return Wrap(spacing: 14, runSpacing: 14, children: [
                          for (final (i, a) in list.indexed) SizedBox(width: w, child: Reveal(index: i, child: _AgentCard(agent: a))),
                        ]);
                      }),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 40)),
                ],
        ),
      ]),
    );
  }
}

class _AgentCard extends StatelessWidget {
  const _AgentCard({required this.agent});
  final Agent agent;

  @override
  Widget build(BuildContext context) {
    final nx = context.nx;
    return SurfaceCard(
      onTap: () => context.go('/agents/${agent.id}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Hero(tag: 'agent-${agent.id}', child: DotFace(size: 64, palette: DotPalette.of(agent.color), style: AvatarStyle.of(agent.avatarStyle), followPointer: false, animate: false, pose: (agent.id.hashCode % 40) / 4)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(agent.name, style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(agent.model, style: TextStyle(color: nx.muted, fontSize: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        SizedBox(
          height: 40,
          child: Text(agent.description.isEmpty ? 'No description yet.' : agent.description,
              maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: nx.muted, height: 1.4)),
        ),
        const SizedBox(height: 10),
        Text('${agent.memoryCount} memories, ${agent.exampleCount} examples, ${agent.knowledgeCount} sources'
            '${agent.suggestionCount > 0 ? ' · ${agent.suggestionCount} to review' : ''}',
            style: TextStyle(fontSize: 12.5, color: agent.suggestionCount > 0 ? NxColors.accentLavender : nx.faint)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: DepthButton(onPressed: () => context.go('/app?agent=${agent.id}'), height: 44, child: const Text('Chat'))),
          const SizedBox(width: 8),
          Expanded(child: DepthButton(onPressed: () => context.go('/agents/${agent.id}?tab=learning'), variant: DepthVariant.glass, height: 44, child: const Text('Teach'))),
        ]),
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  static const templates = [
    ('coding-mentor', 'Coding mentor', 'Reviews code, explains fixes, and learns your stack.'),
    ('research-analyst', 'Research analyst', 'Summarizes sources and keeps notes on what you care about.'),
    ('support-writer', 'Support writer', 'Drafts replies in your team’s voice from your help docs.'),
    ('resume-grader', 'Resume grader', 'Grades resumes to your hiring bar and learns from your corrections.'),
  ];

  @override
  Widget build(BuildContext context) => PageBody(
        maxWidth: 1100,
        child: Column(children: [
          EmptyState(
            title: 'Build your first agent',
            message: 'Pick a starting point or start blank. You can change everything later, and it gets better every time you give feedback.',
            mood: FaceMood.happy,
            action: FilledButton(onPressed: () => context.go('/agents/new'), child: const Text('Start blank')),
          ),
          Wrap(spacing: 12, runSpacing: 12, alignment: WrapAlignment.center, children: [
            for (final t in templates)
              SizedBox(
                width: 300,
                child: SurfaceCard(
                  onTap: () => context.go('/agents/new?template=${t.$1}'),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.$2, style: context.text.titleMedium),
                    const SizedBox(height: 4),
                    Text(t.$3, style: TextStyle(color: context.nx.muted)),
                  ]),
                ),
              ),
          ]),
        ]),
      );
}
