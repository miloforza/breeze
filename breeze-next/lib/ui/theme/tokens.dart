import 'package:flutter/material.dart';

/// User-selectable color theme matching Breeze's Light, Dark, and OLED modes.
enum BreezeThemeMode { light, dark, oled }

/// Surface translucency preference for floating pills and glass sheets.
enum GlassAppearance { clearGlass, frosted, solidOled }

/// Design tokens shared across Desktop, iOS, and Android.
class BreezeTokens {
  static const double wideBreakpoint = 840;

  static const Duration expandDuration = Duration(milliseconds: 375);
  static const Duration collapseDuration = Duration(milliseconds: 420);
  static const Duration sheetDuration = Duration(milliseconds: 340);
  static const Duration contextMenuDuration = Duration(milliseconds: 220);
  static const Duration reducedMotionDuration = Duration(milliseconds: 140);

  static const Curve springCurve = Curves.easeOutCubic;

  static Duration motion(BuildContext context, Duration normal) {
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return reduced ? reducedMotionDuration : normal;
  }

  static bool isReducedMotion(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;
}

/// Semantic color palette for Breeze Light, Dark, and OLED Black themes.
class BreezePalette {
  final Brightness brightness;
  final Color canvas;
  final Color sidebar;
  final Color surface;
  final Color surfaceElevated;
  final Color ink;
  final Color inkMuted;
  final Color hairline;
  final Color accent;
  final Color accentInk;
  final Color brandDot;
  final Color likePink;
  final Color playingGreen;
  final Color dangerRed;

  const BreezePalette({
    required this.brightness,
    required this.canvas,
    required this.sidebar,
    required this.surface,
    required this.surfaceElevated,
    required this.ink,
    required this.inkMuted,
    required this.hairline,
    required this.accent,
    required this.accentInk,
    required this.brandDot,
    required this.likePink,
    required this.playingGreen,
    required this.dangerRed,
  });

  static const BreezePalette light = BreezePalette(
    brightness: Brightness.light,
    canvas: Color(0xFFF7F8FA),
    sidebar: Color(0xFFEEEFF3),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFF1F3F8),
    ink: Color(0xFF0E1320),
    inkMuted: Color(0xFF5D667B),
    hairline: Color(0x1F0E1320),
    accent: Color(0xFF3E6AE1),
    accentInk: Color(0xFFFFFFFF),
    brandDot: Color(0xFF1E9E7E),
    likePink: Color(0xFFE04884),
    playingGreen: Color(0xFF16A34A),
    dangerRed: Color(0xFFDC2626),
  );

  static const BreezePalette dark = BreezePalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF050507),
    sidebar: Color(0xFF0D0D11),
    surface: Color(0xFF14141A),
    surfaceElevated: Color(0xFF1D1D25),
    ink: Color(0xFFF4F5F8),
    inkMuted: Color(0xFF9EA5B5),
    hairline: Color(0x1FFFFFFF),
    accent: Color(0xFFBFD3FF),
    accentInk: Color(0xFF0C1220),
    brandDot: Color(0xFF7AE7C7),
    likePink: Color(0xFFF5A3C7),
    playingGreen: Color(0xFF4ADE80),
    dangerRed: Color(0xFFF87171),
  );

  static const BreezePalette oled = BreezePalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF000000),
    sidebar: Color(0xFF050507),
    surface: Color(0xFF0A0A0D),
    surfaceElevated: Color(0xFF121216),
    ink: Color(0xFFFFFFFF),
    inkMuted: Color(0xFF9BA1AE),
    hairline: Color(0x1CFFFFFF),
    accent: Color(0xFFBFD3FF),
    accentInk: Color(0xFF0C1220),
    brandDot: Color(0xFF7AE7C7),
    likePink: Color(0xFFF5A3C7),
    playingGreen: Color(0xFF4ADE80),
    dangerRed: Color(0xFFF87171),
  );

  /// The same theme with another [accent].
  BreezePalette withAccent(Color accent, Color accentInk) => BreezePalette(
    brightness: brightness,
    canvas: canvas,
    sidebar: sidebar,
    surface: surface,
    surfaceElevated: surfaceElevated,
    ink: ink,
    inkMuted: inkMuted,
    hairline: hairline,
    accent: accent,
    accentInk: accentInk,
    brandDot: brandDot,
    likePink: likePink,
    playingGreen: playingGreen,
    dangerRed: dangerRed,
  );

  /// The accent as a wash inside glass: deep on dark themes so white words
  /// stay readable, pale on light ones.
  Color get glassTint {
    final hsl = HSLColor.fromColor(accent);
    return hsl
        .withLightness(brightness == Brightness.dark ? 0.34 : 0.78)
        .toColor();
  }

  static BreezePalette of(BreezeThemeMode mode) => switch (mode) {
    BreezeThemeMode.light => light,
    BreezeThemeMode.dark => dark,
    BreezeThemeMode.oled => oled,
  };

  static final Expando<ThemeData> _themes = Expando();

  /// Always the same object for the same palette. Two themes made alike do not
  /// count as equal, and Flutter fades from one to the other by rebuilding
  /// everything for 200 ms: with a new theme for every update, a single click
  /// kept the whole window busy.
  ThemeData toThemeData() => _themes[this] ??= _themeData();

  ThemeData _themeData() {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: accentInk,
      secondary: brandDot,
      onSecondary: accentInk,
      error: dangerRed,
      onError: Colors.white,
      surface: surface,
      onSurface: ink,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      dividerColor: hairline,
      iconTheme: IconThemeData(color: ink, size: 22),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: BorderSide(color: hairline),
        showCheckmark: false,
        color: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? accent
              : ink.withValues(alpha: 0.07),
        ),
        labelStyle: TextStyle(
          color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.selected) ? accentInk : ink,
          ),
          fontWeight: FontWeight.w600,
        ),
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          color: ink,
          fontSize: 28,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.7,
        ),
        titleLarge: TextStyle(
          color: ink,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
        titleMedium: TextStyle(
          color: ink,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        bodyMedium: TextStyle(color: ink, fontSize: 14, height: 1.35),
        bodySmall: TextStyle(color: inkMuted, fontSize: 12, height: 1.35),
        labelLarge: TextStyle(
          color: ink,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        labelMedium: TextStyle(
          color: inkMuted,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
