import 'package:flutter/material.dart';

/// Semantic colour tokens (see design-system/shams/pages/app.md).
@immutable
class ShamsColors extends ThemeExtension<ShamsColors> {
  final Color bg, surface, surfaceRaised, text, textMuted, sun, onSun;
  final Color good, warn, stop, border, chartFill, chartLine;

  const ShamsColors({
    required this.bg,
    required this.surface,
    required this.surfaceRaised,
    required this.text,
    required this.textMuted,
    required this.sun,
    required this.onSun,
    required this.good,
    required this.warn,
    required this.stop,
    required this.border,
    required this.chartFill,
    required this.chartLine,
  });

  static const night = ShamsColors(
    bg: Color(0xFF0E1422),
    surface: Color(0xFF172035),
    surfaceRaised: Color(0xFF1F2A44),
    text: Color(0xFFF3EEE3),
    textMuted: Color(0xFFB4BCCB),
    sun: Color(0xFFF5B544),
    onSun: Color(0xFF1C1A16),
    good: Color(0xFF5CC98A),
    warn: Color(0xFFF0A04B),
    stop: Color(0xFFFF7A6B),
    border: Color(0xFF2C3956),
    chartFill: Color(0x1AD08C1C),
    chartLine: Color(0xFFD08C1C),
  );

  static const day = ShamsColors(
    bg: Color(0xFFFAF6EE),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFF2ECE0),
    text: Color(0xFF1C1A16),
    textMuted: Color(0xFF5A5447),
    sun: Color(0xFFB26A00),
    onSun: Color(0xFFFFFFFF),
    good: Color(0xFF1E7A46),
    warn: Color(0xFF9A5200),
    stop: Color(0xFFB42318),
    border: Color(0xFFE2D9C6),
    chartFill: Color(0x1AB26A00),
    chartLine: Color(0xFFB26A00),
  );

  @override
  ShamsColors copyWith() => this;

  @override
  ShamsColors lerp(ShamsColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return ShamsColors(
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      text: l(text, other.text),
      textMuted: l(textMuted, other.textMuted),
      sun: l(sun, other.sun),
      onSun: l(onSun, other.onSun),
      good: l(good, other.good),
      warn: l(warn, other.warn),
      stop: l(stop, other.stop),
      border: l(border, other.border),
      chartFill: l(chartFill, other.chartFill),
      chartLine: l(chartLine, other.chartLine),
    );
  }
}

extension ThemeX on BuildContext {
  ShamsColors get c => Theme.of(this).extension<ShamsColors>()!;
  TextTheme get tt => Theme.of(this).textTheme;
}

/// Spacing (4/8 rhythm), radii, sizes.
class Sp {
  static const xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 20.0, xxl = 24.0, xxxl = 32.0;
  static const cardRadius = 20.0;
  static const chipRadius = 14.0;
  static const touch = 48.0;
}

/// Motion tokens.
class Motion {
  static const fast = Duration(milliseconds: 150);
  static const base = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;
}

ThemeData buildTheme(Brightness b) {
  final k = b == Brightness.dark ? ShamsColors.night : ShamsColors.day;
  final scheme = ColorScheme(
    brightness: b,
    primary: k.sun,
    onPrimary: k.onSun,
    secondary: k.sun,
    onSecondary: k.onSun,
    error: k.stop,
    onError: b == Brightness.dark ? const Color(0xFF1C1A16) : Colors.white,
    surface: k.surface,
    onSurface: k.text,
    surfaceContainerHighest: k.surfaceRaised,
    outline: k.border,
    outlineVariant: k.border,
  );
  const base = TextTheme(
    displaySmall: TextStyle(fontSize: 28, height: 36 / 28, fontWeight: FontWeight.w700, letterSpacing: -0.2),
    headlineSmall: TextStyle(fontSize: 22, height: 30 / 22, fontWeight: FontWeight.w700),
    titleLarge: TextStyle(fontSize: 20, height: 28 / 20, fontWeight: FontWeight.w600),
    titleMedium: TextStyle(fontSize: 17, height: 24 / 17, fontWeight: FontWeight.w600),
    bodyLarge: TextStyle(fontSize: 16, height: 24 / 16),
    bodyMedium: TextStyle(fontSize: 15, height: 22 / 15),
    labelLarge: TextStyle(fontSize: 15, height: 20 / 15, fontWeight: FontWeight.w600),
    labelMedium: TextStyle(fontSize: 14, height: 20 / 14, fontWeight: FontWeight.w500),
    bodySmall: TextStyle(fontSize: 13, height: 18 / 13),
  );
  final text = base.apply(bodyColor: k.text, displayColor: k.text);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Sp.chipRadius));
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    // System Roboto on Android; Arabic falls back to the system Noto Sans
    // Arabic. Declared so every component (buttons, app bar) uses one face.
    fontFamily: 'Roboto',
    colorScheme: scheme,
    scaffoldBackgroundColor: k.bg,
    textTheme: text,
    extensions: [k],
    appBarTheme: AppBarTheme(
      backgroundColor: k.bg,
      foregroundColor: k.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    cardTheme: CardThemeData(
      color: k.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Sp.cardRadius),
        side: BorderSide(color: k.border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        backgroundColor: k.sun,
        foregroundColor: k.onSun,
        textStyle: text.labelLarge?.copyWith(fontSize: 16),
        shape: shape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, Sp.touch),
        foregroundColor: k.text,
        side: BorderSide(color: k.border, width: 1.5),
        textStyle: text.labelLarge,
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, Sp.touch),
        foregroundColor: k.sun,
        textStyle: text.labelLarge,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: k.surface,
      selectedColor: k.sun.withValues(alpha: 0.18),
      side: BorderSide(color: k.border, width: 1.5),
      labelStyle: text.labelLarge,
      shape: shape,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      showCheckmark: true,
      checkmarkColor: k.sun,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: k.surface,
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Sp.chipRadius),
          borderSide: BorderSide(color: k.border)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Sp.chipRadius),
          borderSide: BorderSide(color: k.border, width: 1.5)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Sp.chipRadius),
          borderSide: BorderSide(color: k.sun, width: 2)),
      labelStyle: TextStyle(color: k.textMuted),
      helperStyle: TextStyle(color: k.textMuted, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? k.onSun : k.textMuted),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? k.sun : k.surfaceRaised),
      trackOutlineColor: WidgetStateProperty.all(k.border),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: k.sun,
      thumbColor: k.sun,
      inactiveTrackColor: k.border,
      valueIndicatorColor: k.sun,
      valueIndicatorTextStyle: TextStyle(color: k.onSun),
    ),
    dividerTheme: DividerThemeData(color: k.border, thickness: 1, space: 1),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: k.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: k.surfaceRaised,
      contentTextStyle: text.bodyMedium,
      behavior: SnackBarBehavior.floating,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
        color: k.sun, linearTrackColor: k.surfaceRaised),
    listTileTheme: ListTileThemeData(
      iconColor: k.textMuted,
      textColor: k.text,
      minVerticalPadding: 12,
    ),
  );
}
