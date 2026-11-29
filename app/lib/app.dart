import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router.dart';
import 'core/theme.dart';
import 'features/profile/profile_repository.dart';
import 'widgets/glass.dart';

class RabbitApp extends ConsumerWidget {
  const RabbitApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
        title: 'Rabbit AI',
        debugShowCheckedModeBanner: false,
        theme: NxTheme.light(),
        darkTheme: NxTheme.dark(),
        themeMode: ref.watch(themeModeProvider),
        themeAnimationDuration: const Duration(milliseconds: 520),
        themeAnimationCurve: Curves.easeInOutCubic,
        routerConfig: ref.watch(routerProvider),
        // Springy overscroll everywhere (lists, pages, sheets), like iOS.
        scrollBehavior: const MaterialScrollBehavior().copyWith(physics: const BouncingScrollPhysics(decelerationRate: ScrollDecelerationRate.fast)),
        builder: (context, child) => AmbientBackground(child: child ?? const SizedBox.shrink()),
      );
}
