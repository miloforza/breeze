import 'package:flutter/material.dart';
import '../../src/models.dart';
import 'tokens.dart';

/// Deterministic artwork-derived color pair and ambient wash builder.
/// Matches Breeze's subtle OLED top glow and Apple Music's full listening wash.
class ArtworkPalette {
  final Color primary;
  final Color secondary;
  final Color accent;

  const ArtworkPalette({
    required this.primary,
    required this.secondary,
    required this.accent,
  });

  static const _presets = <ArtworkPalette>[
    ArtworkPalette(
      primary: Color(0xFFB56E34),
      secondary: Color(0xFF42281D),
      accent: Color(0xFFE29D4E),
    ),
    ArtworkPalette(
      primary: Color(0xFF566B43),
      secondary: Color(0xFF1F281A),
      accent: Color(0xFF8EA86C),
    ),
    ArtworkPalette(
      primary: Color(0xFF2E6CE6),
      secondary: Color(0xFF16224C),
      accent: Color(0xFF60A5FA),
    ),
    ArtworkPalette(
      primary: Color(0xFFC23C7E),
      secondary: Color(0xFF3E1835),
      accent: Color(0xFFF472B6),
    ),
    ArtworkPalette(
      primary: Color(0xFF1C8F52),
      secondary: Color(0xFF103121),
      accent: Color(0xFF4ADE80),
    ),
    ArtworkPalette(
      primary: Color(0xFFD14F32),
      secondary: Color(0xFF471B19),
      accent: Color(0xFFFB923C),
    ),
  ];

  /// Shades of a colour read from the cover itself, never so bright that white
  /// words on the wash get hard to read.
  factory ArtworkPalette.fromCover(Color cover) {
    final hsl = HSLColor.fromColor(cover);
    final base = hsl.withSaturation(hsl.saturation.clamp(0.0, 0.8));
    var l = base.lightness.clamp(0.22, 0.52);
    while (l > 0.2 && base.withLightness(l).toColor().computeLuminance() > 0.2) {
      l -= 0.02;
    }
    return ArtworkPalette(
      primary: base.withLightness(l).toColor(),
      secondary: base.withLightness(l * 0.36).toColor(),
      accent: base.withLightness((l + 0.2).clamp(0.0, 0.8)).toColor(),
    );
  }

  static ArtworkPalette forSeed(String seed) {
    if (seed.isEmpty) return _presets.first;
    var hash = 0;
    for (final unit in seed.codeUnits) {
      hash = ((hash * 31) + unit) & 0x7fffffff;
    }
    return _presets[hash % _presets.length];
  }

  static ArtworkPalette forTrack(Track? track) =>
      forSeed(track == null ? '' : '${track.id}:${track.artist}');

  /// Builds an artwork-derived ambient background decoration with guaranteed
  /// legibility across Light, Dark, and OLED modes.
  BoxDecoration ambientDecoration({
    required BreezeThemeMode themeMode,
    bool oledSubtleGlow = true,
  }) {
    if (themeMode == BreezeThemeMode.light) {
      return BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(const Color(0xFFF4F6FA), primary, 0.24)!,
            Color.lerp(const Color(0xFFF7F8FA), secondary, 0.14)!,
            const Color(0xFFF7F8FA),
          ],
        ),
      );
    }
    if (themeMode == BreezeThemeMode.oled) {
      if (!oledSubtleGlow) {
        return const BoxDecoration(color: Color(0xFF000000));
      }
      return BoxDecoration(
        color: const Color(0xFF000000),
        gradient: RadialGradient(
          center: const Alignment(0, -0.78),
          radius: 1.05,
          colors: [
            Color.lerp(const Color(0xFF000000), primary, 0.28)!,
            Color.lerp(const Color(0xFF000000), secondary, 0.16)!,
            const Color(0xFF000000),
          ],
          stops: const [0.0, 0.42, 0.85],
        ),
      );
    }
    return BoxDecoration(
      color: const Color(0xFF09090D),
      gradient: RadialGradient(
        center: const Alignment(-0.2, -0.65),
        radius: 1.25,
        colors: [
          Color.lerp(const Color(0xFF0A0A0E), primary, 0.56)!,
          Color.lerp(const Color(0xFF0A0A0E), secondary, 0.86)!,
          const Color(0xFF09090D),
        ],
        stops: const [0.0, 0.52, 1.0],
      ),
    );
  }
}
