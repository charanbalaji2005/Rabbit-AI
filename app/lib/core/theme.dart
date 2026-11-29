import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Rabbit AI design tokens. Light theme mirrors the reference: soft white canvas,
/// black type, hairline borders, iridescent pink→lavender→blue accents.
@immutable
class NxColors extends ThemeExtension<NxColors> {
  const NxColors({
    required this.bg,
    required this.surface,
    required this.raised,
    required this.border,
    required this.borderStrong,
    required this.ink,
    required this.muted,
    required this.faint,
    required this.inverse,
    required this.onInverse,
    required this.danger,
    required this.success,
    required this.faceFeature,
  });

  final Color bg, surface, raised, border, borderStrong, ink, muted, faint, inverse, onInverse, danger, success, faceFeature;

  // Brand palette: Space Obsidian, Rabbit Indigo, Aurora Purple, Teal Mint, Free Emerald, Warm Off-White.
  static const obsidian = Color(0xFF121214);
  static const indigo = Color(0xFF6366F1);
  static const purple = Color(0xFFA855F7);
  static const teal = Color(0xFF2DD4BF);
  static const emerald = Color(0xFF10B981);
  static const offWhite = Color(0xFFF9F9F8);
  static const accentPink = purple;
  static const accentLavender = indigo;
  static const accentBlue = teal;
  static const orbTeal = Color(0xFF2EE6C9);
  static const orbCyan = Color(0xFF3EB9F6);
  static const orbViolet = Color(0xFF9B6BFF);
  static const accentGradient = LinearGradient(colors: [indigo, purple, teal]);

  static const light = NxColors(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFF2F2F0),
    border: Color(0xFFE6E5E2),
    borderStrong: Color(0xFFCFCDC9),
    ink: Color(0xFF121214),
    muted: Color(0xFF2B2A28),
    faint: Color(0xFF5E5C58),
    inverse: Color(0xFF121214),
    onInverse: Color(0xFFFFFFFF),
    danger: Color(0xFFC8372D),
    success: Color(0xFF10B981),
    faceFeature: Color(0xFF121214),
  );

  static const dark = NxColors(
    bg: Color(0xFF000000),
    surface: Color(0xFF0E0E10),
    raised: Color(0xFF17171A),
    border: Color(0xFF26262B),
    borderStrong: Color(0xFF3A3A40),
    ink: Color(0xFFF4F4F2),
    muted: Color(0xFF9C9BA1),
    faint: Color(0xFF66656B),
    inverse: Color(0xFFFFFFFF),
    onInverse: Color(0xFF000000),
    danger: Color(0xFFFF6B5E),
    success: Color(0xFF4ADE9B),
    faceFeature: Color(0xFFFFFFFF),
  );

  @override
  NxColors copyWith() => this;

  @override
  NxColors lerp(ThemeExtension<NxColors>? other, double t) {
    if (other is! NxColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return NxColors(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      raised: l(raised, other.raised),
      border: l(border, other.border),
      borderStrong: l(borderStrong, other.borderStrong),
      ink: l(ink, other.ink),
      muted: l(muted, other.muted),
      faint: l(faint, other.faint),
      inverse: l(inverse, other.inverse),
      onInverse: l(onInverse, other.onInverse),
      danger: l(danger, other.danger),
      success: l(success, other.success),
      faceFeature: l(faceFeature, other.faceFeature),
    );
  }
}

extension NxContext on BuildContext {
  NxColors get nx => Theme.of(this).extension<NxColors>()!;
  TextTheme get text => Theme.of(this).textTheme;
}

/// Every Material button's content springs: grows a little on hover, squashes on press and
/// bounces back with a slight overshoot.
Widget springForeground(BuildContext context, Set<WidgetState> states, Widget? child) => AnimatedScale(
      scale: states.contains(WidgetState.disabled)
          ? 1
          : states.contains(WidgetState.pressed)
              ? 0.9
              : states.contains(WidgetState.hovered)
                  ? 1.05
                  : 1,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutBack,
      child: child,
    );

WidgetStateProperty<Color?> _overlay(Color base) => WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.pressed)) return base.withValues(alpha: 0.16);
      if (s.contains(WidgetState.hovered)) return base.withValues(alpha: 0.08);
      if (s.contains(WidgetState.focused)) return base.withValues(alpha: 0.12);
      return null;
    });

class NxTheme {
  static ThemeData light() => _build(Brightness.light, NxColors.light);
  static ThemeData dark() => _build(Brightness.dark, NxColors.dark);

  static ThemeData _build(Brightness brightness, NxColors c) {
    final base = ThemeData(brightness: brightness, useMaterial3: true);
    final text = GoogleFonts.manropeTextTheme(base.textTheme).apply(bodyColor: c.ink, displayColor: c.ink);
    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.inverse,
      onPrimary: c.onInverse,
      secondary: NxColors.accentLavender,
      onSecondary: Colors.white,
      error: c.danger,
      onError: Colors.white,
      surface: c.surface,
      onSurface: c.ink,
      surfaceContainerHighest: c.raised,
      outline: c.border,
      outlineVariant: c.border,
    );
    OutlineInputBorder border(Color color, [double w = 1]) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: color, width: w));
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: Colors.transparent,
      textTheme: text.copyWith(
        displaySmall: text.displaySmall?.copyWith(fontWeight: FontWeight.w400, letterSpacing: -1.2, height: 1.05),
        headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w400, letterSpacing: -0.8),
        titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.3),
        titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        bodyMedium: text.bodyMedium?.copyWith(height: 1.5),
        bodySmall: text.bodySmall?.copyWith(color: c.muted),
      ),
      extensions: [c],
      dividerColor: c.border,
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
      splashFactory: InkSparkle.splashFactory,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface.withValues(alpha: brightness == Brightness.dark ? 0.35 : 0.55),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        labelStyle: TextStyle(color: c.muted),
        floatingLabelStyle: TextStyle(color: c.muted),
        hintStyle: TextStyle(color: c.faint),
        border: border(c.borderStrong),
        enabledBorder: border(c.borderStrong),
        focusedBorder: border(c.ink, 1.4),
        errorBorder: border(c.danger),
        focusedErrorBorder: border(c.danger, 1.4),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.inverse,
          foregroundColor: c.onInverse,
          disabledBackgroundColor: c.borderStrong,
          minimumSize: const Size(0, 48),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          splashFactory: InkSparkle.splashFactory,
          animationDuration: const Duration(milliseconds: 220),
          enabledMouseCursor: SystemMouseCursors.click,
        ).copyWith(foregroundBuilder: springForeground, overlayColor: _overlay(Colors.white)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.ink,
          minimumSize: const Size(0, 44),
          side: BorderSide(color: c.border),
          shape: const StadiumBorder(),
          splashFactory: InkSparkle.splashFactory,
          animationDuration: const Duration(milliseconds: 220),
          enabledMouseCursor: SystemMouseCursors.click,
        ).copyWith(
          foregroundBuilder: springForeground,
          overlayColor: _overlay(NxColors.purple),
          side: WidgetStateProperty.resolveWith((s) => BorderSide(color: s.contains(WidgetState.hovered) || s.contains(WidgetState.focused) ? NxColors.purple.withValues(alpha: 0.6) : c.border, width: s.contains(WidgetState.hovered) ? 1.4 : 1)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: c.ink, splashFactory: InkSparkle.splashFactory, enabledMouseCursor: SystemMouseCursors.click)
            .copyWith(foregroundBuilder: springForeground, overlayColor: _overlay(NxColors.purple)),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(splashFactory: InkSparkle.splashFactory, enabledMouseCursor: SystemMouseCursors.click)
            .copyWith(foregroundBuilder: springForeground, overlayColor: _overlay(NxColors.purple)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(splashFactory: InkSparkle.splashFactory, animationDuration: const Duration(milliseconds: 260))
            .copyWith(foregroundBuilder: springForeground),
      ),
      chipTheme: ChipThemeData(shape: const StadiumBorder(), side: BorderSide(color: c.border), pressElevation: 0),
      listTileTheme: ListTileThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), mouseCursor: WidgetStateMouseCursor.clickable),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.inverse.withValues(alpha: 0.86),
        elevation: 0,
        contentTextStyle: TextStyle(color: c.onInverse),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface.withValues(alpha: brightness == Brightness.dark ? 0.82 : 0.86),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface.withValues(alpha: 0.9),
        modalBarrierColor: Colors.black.withValues(alpha: 0.25),
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.onInverse : c.faint),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.inverse : c.raised),
        trackOutlineColor: WidgetStateProperty.all(c.border),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: ZoomPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      }),
      tabBarTheme: TabBarThemeData(
        splashFactory: InkSparkle.splashFactory,
        indicatorAnimation: TabIndicatorAnimation.elastic,
        labelColor: c.ink,
        unselectedLabelColor: c.muted,
        indicatorColor: c.ink,
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: c.border,
        labelStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
        unselectedLabelStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w400),
      ),
    );
  }
}
