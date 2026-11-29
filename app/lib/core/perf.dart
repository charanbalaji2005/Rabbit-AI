import 'package:flutter/foundation.dart';

/// True on phones and tablets. Mobile GPUs struggle with live backdrop blurs and animated
/// image blurs (they re-render every frame anything behind them moves), so on these devices
/// glass becomes a frosted fill and entrance/page transitions use opacity + transforms only.
/// Visually almost identical on the app's light backgrounds, and far smoother.
final bool lowFx = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
