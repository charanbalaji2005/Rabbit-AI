import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/audit_screen.dart';
import '../screens/content_screens.dart';
import '../screens/dashboard_screen.dart';
import '../screens/database_screens.dart';
import '../screens/login_screen.dart';
import '../screens/security_screen.dart';
import '../screens/emails_screen.dart';
import '../screens/server_keys_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/system_screen.dart';
import '../screens/usage_screen.dart';
import '../screens/users_screen.dart';
import '../widgets/shell.dart';
import 'keys.dart';
import 'session.dart';

CustomTransitionPage<void> _page(GoRouterState s, Widget child) => CustomTransitionPage<void>(
      key: s.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 360),
      transitionsBuilder: (context, a, _, c) {
        final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(opacity: t, child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(t), child: c));
      },
    );

/// In-shell pages: fade in while rising slightly.
CustomTransitionPage<void> _plain(GoRouterState s, Widget child) => CustomTransitionPage<void>(
      key: s.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 320),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      transitionsBuilder: (context, a, _, c) {
        final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(opacity: t, child: SlideTransition(position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(t), child: c));
      },
    );

GoRouter buildRouter(AdminSession session) => GoRouter(
      navigatorKey: rootNavKey,
      initialLocation: '/',
      refreshListenable: session,
      redirect: (context, state) {
        final atLogin = state.matchedLocation == '/login';
        final ready = session.signedIn && !session.showingRecovery;
        if (!session.signedIn && !atLogin) return '/login';
        if (ready && atLogin) return '/';
        return null;
      },
      routes: [
        GoRoute(path: '/login', pageBuilder: (_, s) => _page(s, const LoginScreen())),
        ShellRoute(
          builder: (context, state, child) => AdminShell(location: state.uri.path, child: child),
          routes: [
            GoRoute(path: '/', pageBuilder: (_, s) => _plain(s, const DashboardScreen())),
            GoRoute(path: '/users', pageBuilder: (_, s) => _plain(s, const UsersScreen())),
            GoRoute(path: '/users/:id', pageBuilder: (_, s) => _plain(s, UserDetailScreen(userId: s.pathParameters['id']!))),
            GoRoute(path: '/agents', pageBuilder: (_, s) => _plain(s, const AgentsScreen())),
            GoRoute(path: '/api-keys', pageBuilder: (_, s) => _plain(s, const ApiKeysScreen())),
            GoRoute(path: '/conversations', pageBuilder: (_, s) => _plain(s, const ConversationsScreen())),
            GoRoute(path: '/finetune', pageBuilder: (_, s) => _plain(s, const FinetuneScreen())),
            GoRoute(path: '/usage', pageBuilder: (_, s) => _plain(s, const UsageScreen())),
            GoRoute(path: '/database', pageBuilder: (_, s) => _plain(s, const DatabaseScreen())),
            GoRoute(path: '/database/tables/:name', pageBuilder: (_, s) => _plain(s, TableBrowserScreen(table: s.pathParameters['name']!))),
            GoRoute(path: '/database/sql', pageBuilder: (_, s) => _plain(s, const SqlConsoleScreen())),
            GoRoute(path: '/server-keys', pageBuilder: (_, s) => _plain(s, const ServerKeysScreen())),
            GoRoute(path: '/settings', pageBuilder: (_, s) => _plain(s, const SettingsScreen())),
            GoRoute(path: '/emails', pageBuilder: (_, s) => _plain(s, const EmailsScreen())),
            GoRoute(path: '/audit', pageBuilder: (_, s) => _plain(s, const AuditScreen())),
            GoRoute(path: '/security', pageBuilder: (_, s) => _plain(s, const SecurityScreen())),
            GoRoute(path: '/system', pageBuilder: (_, s) => _plain(s, const SystemScreen())),
          ],
        ),
      ],
    );
