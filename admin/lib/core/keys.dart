import 'package:material_ui/material_ui.dart';

/// Root navigator (dialogs from outside the widget tree, e.g. the step-up prompt).
final rootNavKey = GlobalKey<NavigatorState>();

/// App-wide snackbars.
final messengerKey = GlobalKey<ScaffoldMessengerState>();
