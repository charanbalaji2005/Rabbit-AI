import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// Monochrome Liquid Glass palette. Colour is reserved for meaning (ok / warning / danger);
/// the former brand hues are now neutral greys so charts and accents stay black-and-white.
class Brand {
  static const indigo = Color(0xFF71717A);
  static const purple = Color(0xFF8E8E96);
  static const teal = Color(0xFFA1A1AA);
  static const emerald = Color(0xFF10B981);
  static const amber = Color(0xFFF59E0B);
  static const red = Color(0xFFEF4444);
  static const gradient = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF18181B), Color(0xFF52525B)]);
}

/// Surface tokens for the current brightness: white/black backdrops with black/white ink.
@immutable
class AdminColors extends ThemeExtension<AdminColors> {
  const AdminColors({required this.bg, required this.surface, required this.raised, required this.border, required this.ink, required this.muted, required this.faint, required this.inverse});
  final Color bg, surface, raised, border, ink, muted, faint;

  /// Text/icon colour on top of [ink]-filled surfaces (white in light mode, black in dark).
  final Color inverse;

  static const light = AdminColors(
    bg: Color(0xFFF4F4F5),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFEDEDEF),
    border: Color(0xFFE2E2E6),
    ink: Color(0xFF0A0A0A),
    muted: Color(0xFF52525B),
    faint: Color(0xFF8A8A93),
    inverse: Color(0xFFFFFFFF),
  );
  static const dark = AdminColors(
    bg: Color(0xFF000000),
    surface: Color(0xFF0E0E10),
    raised: Color(0xFF1A1A1D),
    border: Color(0xFF2A2A2E),
    ink: Color(0xFFFAFAFA),
    muted: Color(0xFFA1A1AA),
    faint: Color(0xFF71717A),
    inverse: Color(0xFF000000),
  );

  @override
  AdminColors copyWith() => this;
  @override
  AdminColors lerp(AdminColors? other, double t) => t < 0.5 || other == null ? this : other;
}

extension AdminThemeX on BuildContext {
  AdminColors get ac => Theme.of(this).extension<AdminColors>()!;
  TextTheme get tt => Theme.of(this).textTheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}

/// Light / dark / system, switchable from the sidebar and the sign-in screen (in memory).
final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.system);

/// Icons and labels inside buttons grow a touch on hover.
Widget _hoverForeground(BuildContext context, Set<WidgetState> states, Widget? child) => AnimatedScale(
      scale: states.contains(WidgetState.disabled) ? 1 : (states.contains(WidgetState.hovered) ? 1.03 : 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      child: child,
    );

enum _Fill { solid, glass, danger }

/// The whole button (pill + content) squashes like jelly while pressed and springs back.
ButtonLayerBuilder _jelly(_Fill fill) => (context, states, child) => _JellyPill(
      fill: fill,
      pressed: states.contains(WidgetState.pressed),
      hovered: states.contains(WidgetState.hovered),
      disabled: states.contains(WidgetState.disabled),
      child: child,
    );

/// Solid red jelly pill for destructive confirmations.
ButtonStyle dangerButtonStyle() => const ButtonStyle(
      backgroundColor: WidgetStatePropertyAll(Colors.transparent),
      foregroundColor: WidgetStatePropertyAll(Colors.white),
    ).copyWith(backgroundBuilder: _jelly(_Fill.danger));

/// Pill painted behind a themed button: solid ink (primary), frosted glass (outlined) or red.
/// A specular top highlight and hairline rim give it the Liquid Glass edge.
class _JellyPill extends StatefulWidget {
  const _JellyPill({required this.fill, required this.pressed, required this.hovered, required this.disabled, this.child});
  final _Fill fill;
  final bool pressed, hovered, disabled;
  final Widget? child;
  @override
  State<_JellyPill> createState() => _JellyPillState();
}

class _JellyPillState extends State<_JellyPill> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void didUpdateWidget(_JellyPill old) {
    super.didUpdateWidget(old);
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    if (widget.pressed && !old.pressed) _c.animateTo(1, duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
    if (!widget.pressed && old.pressed) _c.animateBack(0, duration: const Duration(milliseconds: 520), curve: Curves.elasticOut);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ac = context.ac;
    final dark = context.isDark;
    final (Color fill, Color rim) = switch (widget.fill) {
      _Fill.solid => (ac.ink.withValues(alpha: widget.disabled ? 0.22 : (widget.hovered ? 0.84 : 0.94)), Colors.white.withValues(alpha: dark ? 0.0 : 0.18)),
      _Fill.danger => (Brand.red.withValues(alpha: widget.disabled ? 0.35 : 0.92), Colors.white.withValues(alpha: 0.25)),
      _Fill.glass => ((dark ? Colors.white : Colors.white).withValues(alpha: dark ? (widget.hovered ? 0.1 : 0.06) : (widget.hovered ? 0.85 : 0.6)), (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.16 : 0.1)),
    };
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final p = _c.value;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.diagonal3Values(1 + 0.05 * p, 1 - 0.08 * p, 1),
          child: child,
        );
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: ShapeDecoration(
          shape: StadiumBorder(side: BorderSide(color: rim)),
          color: fill,
          shadows: widget.disabled || widget.fill == _Fill.glass
              ? const []
              : [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.5 : 0.18), blurRadius: widget.hovered ? 18 : 12, offset: const Offset(0, 6))],
        ),
        foregroundDecoration: ShapeDecoration(
          shape: const StadiumBorder(),
          // Specular sheen along the top edge.
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.center,
            colors: [Colors.white.withValues(alpha: widget.fill == _Fill.glass ? (dark ? 0.12 : 0.5) : (dark ? 0.35 : 0.22)), Colors.white.withValues(alpha: 0)],
          ),
        ),
        child: Center(widthFactor: 1, heightFactor: 1, child: widget.child),
      ),
    );
  }
}

ThemeData buildAdminTheme(Brightness b, {bool googleFonts = true}) {
  final c = b == Brightness.dark ? AdminColors.dark : AdminColors.light;
  final dark = b == Brightness.dark;
  final base = ThemeData(brightness: b, useMaterial3: true);
  final text = (googleFonts ? GoogleFonts.manropeTextTheme(base.textTheme) : base.textTheme).apply(bodyColor: c.ink, displayColor: c.ink);
  final scheme = ColorScheme(
    brightness: b,
    primary: c.ink,
    onPrimary: c.inverse,
    secondary: c.muted,
    onSecondary: c.inverse,
    tertiary: c.faint,
    onTertiary: c.inverse,
    error: Brand.red,
    onError: Colors.white,
    surface: c.surface,
    onSurface: c.ink,
    surfaceContainerHighest: c.raised,
    outline: c.border,
    outlineVariant: c.border,
  );
  final pill = const StadiumBorder();
  OutlineInputBorder border(Color color, [double w = 1]) => OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: color, width: w));
  final glassFill = dark ? Colors.white.withValues(alpha: 0.05) : Colors.white.withValues(alpha: 0.62);
  return base.copyWith(
    colorScheme: scheme,
    // The animated monochrome backdrop is painted behind every page (see GlassBackdrop).
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: c.surface,
    textTheme: text,
    extensions: [c],
    dividerColor: c.border,
    dividerTheme: DividerThemeData(color: c.border, space: 1, thickness: 1),
    splashFactory: InkSparkle.splashFactory,
    cardTheme: CardThemeData(color: glassFill, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: c.border))),
    appBarTheme: AppBarTheme(backgroundColor: Colors.transparent, surfaceTintColor: Colors.transparent, foregroundColor: c.ink, elevation: 0, scrolledUnderElevation: 0),
    drawerTheme: const DrawerThemeData(backgroundColor: Colors.transparent, elevation: 0),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: glassFill,
      border: border(c.border),
      enabledBorder: border(c.border),
      focusedBorder: border(c.ink, 1.6),
      errorBorder: border(Brand.red),
      focusedErrorBorder: border(Brand.red, 1.6),
      floatingLabelStyle: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        foregroundColor: c.inverse,
        disabledForegroundColor: c.inverse.withValues(alpha: 0.7),
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        shape: pill,
        elevation: 0,
        splashFactory: NoSplash.splashFactory,
      ).copyWith(foregroundBuilder: _hoverForeground, backgroundBuilder: _jelly(_Fill.solid), overlayColor: const WidgetStatePropertyAll(Colors.transparent)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.ink,
        backgroundColor: Colors.transparent,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: pill,
        side: BorderSide.none,
        splashFactory: NoSplash.splashFactory,
      ).copyWith(foregroundBuilder: _hoverForeground, backgroundBuilder: _jelly(_Fill.glass), overlayColor: const WidgetStatePropertyAll(Colors.transparent)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: c.ink, shape: pill).copyWith(foregroundBuilder: _hoverForeground)),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: c.ink).copyWith(foregroundBuilder: _hoverForeground)),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: c.ink,
        selectedForegroundColor: c.inverse,
        foregroundColor: c.ink,
        backgroundColor: glassFill,
        side: BorderSide(color: c.border),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.inverse : c.faint),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.ink : c.raised),
      trackOutlineColor: WidgetStatePropertyAll(c.border),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.ink : Colors.transparent),
      checkColor: WidgetStatePropertyAll(c.inverse),
      side: BorderSide(color: c.muted, width: 1.4),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.ink, linearTrackColor: c.raised, circularTrackColor: Colors.transparent),
    chipTheme: ChipThemeData(shape: const StadiumBorder(), side: BorderSide(color: c.border), backgroundColor: glassFill, selectedColor: c.ink, labelStyle: TextStyle(color: c.ink), secondaryLabelStyle: TextStyle(color: c.inverse), checkmarkColor: c.inverse),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: (dark ? const Color(0xFF1C1C1F) : const Color(0xFF111113)).withValues(alpha: 0.94),
      contentTextStyle: const TextStyle(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: Colors.white.withValues(alpha: 0.12))),
      elevation: 0,
    ),
    // Dialogs are frosted: the dialog route blurs the page behind them (see showAdminDialog).
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface.withValues(alpha: dark ? 0.78 : 0.8),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28), side: BorderSide(color: (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.14 : 0.08))),
    ),
    popupMenuTheme: PopupMenuThemeData(color: c.surface, surfaceTintColor: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.border))),
    tooltipTheme: TooltipThemeData(decoration: BoxDecoration(color: c.ink.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(10)), textStyle: TextStyle(color: c.inverse, fontSize: 12)),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: Colors.transparent, indicatorColor: c.ink.withValues(alpha: 0.1)),
    dataTableTheme: DataTableThemeData(headingTextStyle: TextStyle(fontWeight: FontWeight.w700, color: c.muted, fontSize: 13), dividerThickness: 0.6),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(backgroundColor: Colors.transparent),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(backgroundColor: Colors.transparent),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(backgroundColor: Colors.transparent),
    }),
  );
}

/// Monospace style for code, IDs and SQL.
TextStyle mono(BuildContext context, {double size = 13, Color? color}) => TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Consolas', 'Menlo', 'Courier New'], fontSize: size, color: color ?? context.ac.ink);

Future<void> copyText(String text) => Clipboard.setData(ClipboardData(text: text));
