import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../widgets/common.dart';
import '../auth/auth_repository.dart';
import '../chat/chat_screen.dart';

/// Chat with the model bundled in the app. Needs no account and no network, so it works
/// right after install, in airplane mode, or when the server can't be reached.
class OfflineChatScreen extends ConsumerWidget {
  const OfflineChatScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nx = context.nx;
    final signedIn = ref.watch(authControllerProvider).valueOrNull != null;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 12, 0),
            child: Row(children: [
              IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => context.go(signedIn ? '/app' : '/welcome'),
              ),
              const RabbitLogo(size: 18),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: nx.raised, borderRadius: BorderRadius.circular(999), border: Border.all(color: nx.border)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.airplanemode_active_rounded, size: 14, color: nx.muted),
                  const SizedBox(width: 5),
                  Text('Offline mode', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: nx.muted)),
                ]),
              ),
              if (!signedIn) ...[
                const SizedBox(width: 6),
                TextButton(onPressed: () => context.go('/auth?mode=login'), child: const Text('Sign in')),
              ],
            ]),
          ),
          const Expanded(child: ChatScreen(key: ValueKey('offline-chat'), offlineOnly: true)),
        ]),
      ),
    );
  }
}
