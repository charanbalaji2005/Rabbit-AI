import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Brand colours shared with the Rabbit AI app.
class Brand {
  static const indigo = Color(0xFF6366F1);
  static const purple = Color(0xFFA855F7);
  static const teal = Color(0xFF14B8A6);
  static const emerald = Color(0xFF10B981);
  static const amber = Color(0xFFF59E0B);
  static const red = Color(0xFFEF4444);
  static const gradient = LinearGradient(colors: [indigo, purple, teal]);
}

/// Surface tokens for the current brightness.
@immutable
class AdminColors extends ThemeExtension<AdminColors> {
  const AdminColors({required this.bg, required this.surface, required this.raised, required this.border, required this.ink, required this.muted, required this.faint});
  final Color bg, surface, raised, border, ink, muted, faint;

  static const light = AdminColors(
    bg: Color(0xFFF4F4F6),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFEDEDF1),
    border: Color(0xFFE1E1E7),
    ink: Color(0xFF0B0B10),
    muted: Color(0xFF4B4B57),
    faint: Color(0xFF8A8A96),
  );
  static const dark = AdminColors(
    bg: Color(0xFF0B0C10),
    surface: Color(0xFF15161C),
    raised: Color(0xFF1E2028),
    border: Color(0xFF2A2C36),
    ink: Color(0xFFF2F2F5),
    muted: Color(0xFFB4B4C0),
    faint: Color(0xFF7C7C8A),
  );

  @override
  AdminColors copyWith() => this;
  @override
  AdminColors lerp(AdminColors? other, double t) => t < 0.5 || other == null ? this : other;
}

extension AdminThemeX on BuildContext {
  AdminColors get ac => Theme.of(this).extension<AdminColors>()!;
  TextTheme get tt => Theme.of(this).textTheme;
}

/// Buttons grow slightly on hover and squash on press.
Widget _springForeground(BuildContext context, Set<WidgetState> states, Widget? child) => AnimatedScale(
      scale: states.contains(WidgetState.disabled)
          ? 1
          : states.contains(WidgetState.pressed)
              ? 0.92
              : states.contains(WidgetState.hovered)
                  ? 1.04
                  : 1,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      child: child,
    );

ThemeData buildAdminTheme(Brightness b, {bool googleFonts = true}) {
  final c = b == Brightness.dark ? AdminColors.dark : AdminColors.light;
  final base = ThemeData(brightness: b, useMaterial3: true, colorSchemeSeed: Brand.indigo);
  final text = (googleFonts ? GoogleFonts.manropeTextTheme(base.textTheme) : base.textTheme).apply(bodyColor: c.ink, displayColor: c.ink);
  final scheme = base.colorScheme.copyWith(primary: Brand.indigo, secondary: Brand.purple, tertiary: Brand.teal, surface: c.surface, onSurface: c.ink, outline: c.border, error: Brand.red);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    textTheme: text,
    extensions: [c],
    dividerColor: c.border,
    dividerTheme: DividerThemeData(color: c.border, space: 1, thickness: 1),
    splashFactory: InkSparkle.splashFactory,
    cardTheme: CardThemeData(color: c.surface, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.border))),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: Brand.indigo, width: 1.6)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(backgroundColor: Brand.indigo, foregroundColor: Colors.white, minimumSize: const Size(0, 46), shape: shape, splashFactory: InkSparkle.splashFactory)
          .copyWith(foregroundBuilder: _springForeground),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: c.ink, minimumSize: const Size(0, 44), shape: shape, side: BorderSide(color: c.border), splashFactory: InkSparkle.splashFactory)
          .copyWith(foregroundBuilder: _springForeground),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: Brand.indigo, shape: shape).copyWith(foregroundBuilder: _springForeground)),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom().copyWith(foregroundBuilder: _springForeground)),
    chipTheme: ChipThemeData(shape: const StadiumBorder(), side: BorderSide(color: c.border), backgroundColor: c.raised),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: shape),
    dialogTheme: DialogThemeData(backgroundColor: c.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: Colors.transparent, indicatorColor: Brand.indigo.withValues(alpha: 0.14)),
    dataTableTheme: DataTableThemeData(headingTextStyle: TextStyle(fontWeight: FontWeight.w700, color: c.muted, fontSize: 13), dividerThickness: 0.6),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}

/// Monospace style for code, IDs and SQL.
TextStyle mono(BuildContext context, {double size = 13, Color? color}) => TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Consolas', 'Menlo', 'Courier New'], fontSize: size, color: color ?? context.ac.ink);

Future<void> copyText(String text) => Clipboard.setData(ClipboardData(text: text));
