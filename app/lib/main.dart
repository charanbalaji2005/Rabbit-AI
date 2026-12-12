import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'features/local/local_llm.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: RabbitApp()));
  // The compressed model ships inside the APK. On first launch, unpack it in the background
  // (a one-time copy) so the first chat can start right away, with or without a network.
  LocalLlm.instance.warmUp();
}
