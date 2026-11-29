import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router.dart';
import 'core/theme.dart';
import 'features/profile/profile_repository.dart';
import 'widgets/glass.dart';

class NexoraApp extends ConsumerWidget {
  const NexoraApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
        title: 'Nexora AI',
        debugShowCheckedModeBanner: false,
        theme: NxTheme.light(),
        darkTheme: NxTheme.dark(),
        themeMode: ref.watch(themeModeProvider),
        themeAnimationDuration: const Duration(milliseconds: 520),
        themeAnimationCurve: Curves.easeInOutCubic,
        routerConfig: ref.watch(routerProvider),
        builder: (context, child) => AmbientBackground(child: child ?? const SizedBox.shrink()),
      );
}
