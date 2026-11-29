import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/keys.dart';
import 'core/router.dart';
import 'core/session.dart';
import 'core/theme.dart';
import 'widgets/security_dialogs.dart';

void main() {
  final session = AdminSession(AdminApi());
  session.api.onElevationRequired = () => promptElevation(session);
  runApp(ProviderScope(
    overrides: [sessionProvider.overrideWithValue(session)],
    child: AdminApp(session: session),
  ));
}

class AdminApp extends StatefulWidget {
  const AdminApp({super.key, required this.session, this.googleFonts = true});
  final AdminSession session;

  /// Tests turn this off (no network for font downloads).
  final bool googleFonts;
  @override
  State<AdminApp> createState() => _AdminAppState();
}

class _AdminAppState extends State<AdminApp> {
  late final GoRouter _router = buildRouter(widget.session);

  bool _onKey(KeyEvent _) {
    widget.session.touch();
    return false;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'Rabbit AI Admin',
        debugShowCheckedModeBanner: false,
        theme: buildAdminTheme(Brightness.light, googleFonts: widget.googleFonts),
        darkTheme: buildAdminTheme(Brightness.dark, googleFonts: widget.googleFonts),
        themeMode: ThemeMode.system,
        scaffoldMessengerKey: messengerKey,
        routerConfig: _router,
        // Any pointer input counts as activity for the idle sign-out.
        builder: (context, child) => Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => widget.session.touch(),
          onPointerSignal: (_) => widget.session.touch(),
          onPointerHover: (_) => widget.session.touch(),
          child: child ?? const SizedBox.shrink(),
        ),
      );
}
