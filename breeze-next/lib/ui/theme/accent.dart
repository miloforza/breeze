import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'tokens.dart';

/// The colour of buttons, sliders, switches and selected items. The values are
/// the Android app's, except [breeze], which is this app's own blue.
enum BreezeAccent {
  breeze('Breeze', Color(0xFF6F93EA)),
  orchid(
    'Orchid',
    Color(0xFFC463A8),
    Color(0xFF8E2D74),
    Color(0xFFE59AD0),
    Color(0xFFEDA8DA),
  ),
  red(
    'Red',
    Color(0xFFD64550),
    Color(0xFFA8202C),
    Color(0xFFF08A92),
    Color(0xFFF5989F),
  ),
  orange(
    'Orange',
    Color(0xFFD97630),
    Color(0xFF9B4308),
    Color(0xFFF0A66E),
    Color(0xFFF5B07C),
  ),
  green(
    'Green',
    Color(0xFF3A9B6E),
    Color(0xFF1B6D47),
    Color(0xFF79CFA5),
    Color(0xFF86D8B0),
  ),
  teal(
    'Teal',
    Color(0xFF2D9699),
    Color(0xFF12696C),
    Color(0xFF6ECFD2),
    Color(0xFF7CD8DB),
  ),
  blue(
    'Blue',
    Color(0xFF3E7BD9),
    Color(0xFF1D53B2),
    Color(0xFF84B5FB),
    Color(0xFF94C0FF),
  ),
  purple(
    'Purple',
    Color(0xFF8363D6),
    Color(0xFF5639AD),
    Color(0xFFB7A1F5),
    Color(0xFFC3B0FA),
  ),

  /// Follows the cover of the song that is playing.
  artwork('Artwork', Color(0xFF9BA1AE));

  final String label;
  final Color swatch;
  final Color? light, dark, oled;
  const BreezeAccent(
    this.label,
    this.swatch, [
    this.light,
    this.dark,
    this.oled,
  ]);

  /// The accent for [mode], or null to keep the theme's own blue.
  Color? of(BreezeThemeMode mode, Color? art) => this == artwork
      ? (art == null ? null : readableAccent(art, mode))
      : switch (mode) {
          BreezeThemeMode.light => light,
          BreezeThemeMode.dark => dark,
          BreezeThemeMode.oled => oled,
        };
}

/// What is written on top of an accent.
Color accentInkFor(BreezeThemeMode mode) => switch (mode) {
  BreezeThemeMode.light => const Color(0xFFFFFFFF),
  BreezeThemeMode.dark => const Color(0xFF0B111A),
  BreezeThemeMode.oled => const Color(0xFF000000),
};

double contrastOf(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Keeps the hue of [art] and moves its lightness until it reads at 4.5:1 both
/// on the theme's cards and under its own ink.
Color readableAccent(Color art, BreezeThemeMode mode) {
  final light = mode == BreezeThemeMode.light;
  final ink = accentInkFor(mode);
  // The hardest background accents are drawn on.
  final surface = light ? const Color(0xFFEEEFF3) : const Color(0xFF1D1D25);
  final hsl = HSLColor.fromColor(art.withValues(alpha: 1));
  final base = hsl.saturation < 0.08
      ? hsl
      : hsl.withSaturation(math.min(hsl.saturation, light ? 0.78 : 0.85));
  // A pale accent is lovely on black; anything darker looks switched off.
  var l = light ? math.min(base.lightness, 0.55) : math.max(base.lightness, 0.62);
  Color at(double v) => base.withLightness(v.clamp(0.0, 1.0)).toColor();
  while (l > 0.05 && l < 0.95) {
    final c = at(l);
    if (contrastOf(c, surface) >= 4.5 && contrastOf(c, ink) >= 4.5) return c;
    l += light ? -0.01 : 0.01;
  }
  return at(l);
}

/// The most telling colour in RGBA [pixels]. Vivid mid-tones count more,
/// and only the strongest family of hues is averaged: a blue sky and a red
/// shirt give blue, not the grey between them. A cover without any colour
/// falls back to its average.
Color? vividColor(Uint8List pixels) {
  const bins = 24;
  // Weight, red, green and blue for each family of hues.
  final hues = List.generate(bins, (_) => Float64List(4));
  final all = Float64List(4);
  for (var i = 0; i + 3 < pixels.length; i += 4) {
    if (pixels[i + 3] < 128) continue;
    final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
    final hi = math.max(r, math.max(g, b)), lo = math.min(r, math.min(g, b));
    final luma = 0.299 * r + 0.587 * g + 0.114 * b;
    final sat = hi == 0 ? 0.0 : (hi - lo) / hi;
    void add(Float64List sum, double w) {
      sum[0] += w;
      sum[1] += r * w;
      sum[2] += g * w;
      sum[3] += b * w;
    }

    add(all, 1);
    if (luma >= 24 && luma <= 232 && sat >= 0.18) {
      final hue = HSVColor.fromColor(Color.fromARGB(255, r, g, b)).hue;
      add(
        hues[(hue * bins / 360).floor() % bins],
        // Not squared: a small bright spot must not beat half a cover of pale blue.
        sat * math.max(0.15, 1 - (luma / 255 - 0.5).abs()) + 0.05,
      );
    }
  }
  if (all[0] == 0) return null;
  // Neighbours belong together, or a family split over two would lose.
  Float64List around(int i) => Float64List.fromList([
    for (var k = 0; k < 4; k++)
      hues[(i + bins - 1) % bins][k] + hues[i][k] + hues[(i + 1) % bins][k],
  ]);
  var best = around(0);
  for (var i = 1; i < bins; i++) {
    final sum = around(i);
    if (sum[0] > best[0]) best = sum;
  }
  // A speck of colour does not speak for a grey cover.
  final sum = best[0] > all[0] * 0.004 ? best : all;
  int at(int k) => (sum[k] / sum[0]).round();
  return Color.fromARGB(255, at(1), at(2), at(3));
}

/// Reads [cover]'s colour, or null when it cannot be loaded. It shares the
/// image cache with the cover on screen, so nothing is downloaded twice.
Future<Color?> coverColor(ImageProvider cover) async {
  final stream = cover.resolve(ImageConfiguration.empty);
  final done = Completer<ui.Image?>();
  final listener = ImageStreamListener(
    (info, _) {
      if (done.isCompleted) {
        info.dispose();
      } else {
        done.complete(info.image.clone());
        info.dispose();
      }
    },
    onError: (_, _) {
      if (!done.isCompleted) done.complete(null);
    },
  );
  stream.addListener(listener);
  final image = await done.future.timeout(
    const Duration(seconds: 20),
    onTimeout: () => null,
  );
  stream.removeListener(listener);
  if (image == null) return null;
  const side = 24;
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
    const Rect.fromLTWH(0, 0, 24, 24),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  final small = await picture.toImage(side, side);
  picture.dispose();
  image.dispose();
  final data = await small.toByteData();
  small.dispose();
  return data == null ? null : vividColor(data.buffer.asUint8List());
}
