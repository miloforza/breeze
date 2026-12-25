import 'dart:math';
import 'package:flutter/animation.dart' show Color;
import 'tokens.dart';

/// Breeze's openings, ported from `IntroStyle.java` (v0.6.89).
abstract final class OpeningStyle {
  static const wave = 'wave';
  static const morph = 'morph';
  static const bloom = 'bloom';
  static const cinema = 'cinema';
  static const random = 'random';
  static const off = 'off';
  static const animated = [wave, morph, bloom, cinema];
  static const all = [random, ...animated, off];

  static const labels = {
    random: 'Random',
    wave: 'Soundwave',
    morph: 'Morphing',
    bloom: 'Icon bloom',
    cinema: 'Cinema glass',
    off: 'Off',
  };

  static String normalize(Object? raw, {String fallback = wave}) =>
      all.contains(raw) ? raw! as String : fallback;

  /// What to play now, or null for none. Random never repeats [last].
  static String? pick(String configured, String last, Random rng) {
    if (configured == off) return null;
    if (configured != random) return normalize(configured);
    final pool = [
      for (final s in animated)
        if (s != last) s,
    ];
    return pool[rng.nextInt(pool.length)];
  }

  /// Phones replay the opening after a long break, like the live app.
  static bool returning(DateTime? leftAt, DateTime now) =>
      leftAt != null && now.difference(leftAt) >= const Duration(hours: 2);

  static int durationMs(String style) => switch (style) {
    morph => 1380,
    bloom => 1080,
    cinema => 1560,
    _ => 1480,
  };

  /// The moment the logo lands, marked by a light tap on phones.
  static int hapticMs(String style) => switch (style) {
    morph => 840,
    bloom => 560,
    cinema => 1020,
    _ => 920,
  };
}

class OpeningPalette {
  final Color background, ink, disc, stroke, dot, accent;
  final bool dark, oled;
  const OpeningPalette({
    required this.background,
    required this.ink,
    required this.disc,
    required this.stroke,
    required this.dot,
    required this.accent,
    required this.dark,
    required this.oled,
  });

  static const _disc = Color(0xFFB9CDEC);

  factory OpeningPalette.of(BreezeThemeMode mode) => switch (mode) {
    BreezeThemeMode.oled => const OpeningPalette(
      background: Color(0xFF000000),
      ink: Color(0xFFF1F5FC),
      disc: _disc,
      stroke: Color(0xFF1B2B44),
      dot: Color(0xFF92D3BB),
      accent: Color(0xFFA9C7FF),
      dark: true,
      oled: true,
    ),
    BreezeThemeMode.dark => const OpeningPalette(
      background: Color(0xFF101A27),
      ink: Color(0xFFE5EEFB),
      disc: _disc,
      stroke: Color(0xFF223552),
      dot: Color(0xFF8ACBB3),
      accent: Color(0xFF96B7EF),
      dark: true,
      oled: false,
    ),
    BreezeThemeMode.light => const OpeningPalette(
      background: Color(0xFFF6F8FB),
      ink: Color(0xFF172742),
      disc: _disc,
      stroke: Color(0xFF233C68),
      dot: Color(0xFF438D72),
      accent: Color(0xFF233C68),
      dark: false,
      oled: false,
    ),
  };
}
