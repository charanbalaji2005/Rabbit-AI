import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/agents/agent_editor_screen.dart';
import '../features/agents/agents_screen.dart';
import '../features/auth/auth_forms.dart';
import '../features/auth/auth_repository.dart';
import '../features/auth/get_started_screen.dart';
import '../features/auth/unified_auth_screen.dart';
import '../features/auth/verify_email_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/share/shared_chat_screen.dart';
import '../features/docs/docs_screen.dart';
import '../features/github/github_screen.dart';
import '../features/keys/connect_claude_screen.dart';
import '../features/profile/memory_screen.dart';
import '../features/resume/resume_screen.dart';
import '../features/history/history_screen.dart';
import '../features/keys/provider_keys_screen.dart';
import '../features/local/offline_chat_screen.dart';
import '../features/legal/legal_screen.dart';
import '../features/profile/profile_screen.dart';
import '../widgets/app_shell.dart';
import '../widgets/common.dart';
import '../widgets/dot_face.dart';
import '../widgets/motion.dart';
import 'theme.dart';
import 'util.dart';

CustomTransitionPage<void> _fade(GoRouterState state, Widget child) => CustomTransitionPage<void>(
      key: state.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 260),
      transitionsBuilder: liquidTransition,
    );

// '/offline' chats with the model bundled in the app: no account or network needed.
const _public = {'/welcome', '/auth', '/verify', '/privacy', '/terms', '/offline'};

/// Shared chats (`/s/<token>`) open without an account, from https links (App Links) or `rabbitai://open/s/<token>`.
bool _isPublic(String loc) => _public.contains(loc) || loc.startsWith('/s/');

/// A deep link that arrived before sign-in finished (or that needs an account): opened right after.
String? _pendingLocation;

/// Remember where to go once the user has signed in (e.g. "Continue this chat" from a shared link).
void openAfterSignIn(String location) => _pendingLocation = location;

String? _takePending({required bool signedIn}) {
  final p = _pendingLocation;
  if (p == null) return null;
  // Signed-out users may only be sent to public pages.
  if (!signedIn && !_isPublic(Uri.parse(p).path)) return null;
  _pendingLocation = null;
  return p;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authControllerProvider, (_, __) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/app',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider);
      final loc = state.matchedLocation;
      // Offline chat must open even while the session can't be checked (no network).
      if (loc == '/offline') return null;
      if (auth.isLoading || auth.hasError) {
        // Keep a cold-start deep link (e.g. a shared chat) instead of losing it to the splash screen.
        if (loc != '/splash' && loc.startsWith('/s/')) _pendingLocation = state.uri.toString();
        return loc == '/splash' ? null : '/splash';
      }
      final signedIn = auth.valueOrNull != null;
      if (loc == '/splash') return _takePending(signedIn: signedIn) ?? (signedIn ? '/app' : '/welcome');
      if (!signedIn && !_isPublic(loc)) return '/welcome';
      if (signedIn && (loc == '/welcome' || loc == '/auth' || loc == '/verify')) return _takePending(signedIn: true) ?? '/app';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', pageBuilder: (_, s) => _fade(s, const SplashScreen())),
      GoRoute(path: '/welcome', pageBuilder: (_, s) => _fade(s, const GetStartedScreen())),
      GoRoute(
        path: '/auth',
        pageBuilder: (_, s) => _fade(
          s,
          UnifiedAuthScreen(initialMode: s.uri.queryParameters['mode'] == 'register' ? AuthMode.register : AuthMode.login),
        ),
      ),
      GoRoute(path: '/verify', pageBuilder: (_, s) => _fade(s, VerifyEmailScreen(email: s.uri.queryParameters['email'] ?? ''))),
      GoRoute(path: '/s/:token', pageBuilder: (_, s) => _fade(s, SharedChatScreen(token: s.pathParameters['token'] ?? ''))),
      GoRoute(path: '/privacy', pageBuilder: (_, s) => _fade(s, const LegalScreen(kind: LegalKind.privacy))),
      GoRoute(path: '/terms', pageBuilder: (_, s) => _fade(s, const LegalScreen(kind: LegalKind.terms))),
      GoRoute(path: '/offline', pageBuilder: (_, s) => _fade(s, const OfflineChatScreen())),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: '/app',
            pageBuilder: (_, s) => _fade(s, ChatScreen(key: ValueKey(s.uri.toString()), agentId: s.uri.queryParameters['agent'])),
            routes: [
              GoRoute(
                path: 'c/:id',
                pageBuilder: (_, s) => _fade(s, ChatScreen(key: ValueKey(s.pathParameters['id']), conversationId: s.pathParameters['id'])),
              ),
            ],
          ),
          GoRoute(path: '/agents', pageBuilder: (_, s) => _fade(s, const AgentsScreen())),
          GoRoute(path: '/agents/new', pageBuilder: (_, s) => _fade(s, AgentEditorScreen(template: s.uri.queryParameters['template']))),
          GoRoute(
            path: '/agents/:id',
            pageBuilder: (_, s) => _fade(
              s,
              AgentEditorScreen(key: ValueKey(s.uri.toString()), agentId: s.pathParameters['id'], initialTab: s.uri.queryParameters['tab']),
            ),
          ),
          GoRoute(path: '/history', pageBuilder: (_, s) => _fade(s, const HistoryScreen())),
          GoRoute(path: '/keys', pageBuilder: (_, s) => _fade(s, const ProviderKeysScreen())),
          GoRoute(path: '/profile', pageBuilder: (_, s) => _fade(s, const ProfileScreen())),
          GoRoute(path: '/docs', pageBuilder: (_, s) => _fade(s, const DocsScreen())),
          GoRoute(path: '/resume', pageBuilder: (_, s) => _fade(s, const ResumeScreen())),
          GoRoute(path: '/github', pageBuilder: (_, s) => _fade(s, const GithubScreen())),
          GoRoute(path: '/connect/claude', pageBuilder: (_, s) => _fade(s, const ConnectClaudeScreen())),
          GoRoute(path: '/memory', pageBuilder: (_, s) => _fade(s, const MemoryScreen())),
        ],
      ),
    ],
  );
});

class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    return Scaffold(
      backgroundColor: context.nx.bg,
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DotFace(size: 140, mood: auth.hasError ? FaceMood.error : FaceMood.thinking),
          const SizedBox(height: 16),
          if (auth.hasError) ...[
            Text(errorText(auth.error!), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              OutlinedButton(onPressed: () => ref.read(authControllerProvider.notifier).retry(), child: const Text('Try again')),
              // The model is bundled in the app, so chat still works without a connection.
              FilledButton.icon(
                onPressed: () => context.go('/offline'),
                icon: const Icon(Icons.phone_android_rounded, size: 18),
                label: const Text('Chat offline'),
              ),
            ]),
          ] else
            const RabbitLogo(size: 20),
        ]),
      ),
    );
  }
}
