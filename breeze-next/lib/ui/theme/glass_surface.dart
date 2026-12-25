import 'dart:math' show max, pow;
import 'dart:ui';
import 'package:flutter/material.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'glass_backdrop.dart';
import 'liquid_glass.dart';
import 'tokens.dart';

/// Transparent Apple-style Clear Glass surface with Frosted and Solid OLED
/// fallbacks plus contrast safeguards over vivid album artwork.
class BreezeGlassSurface extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final GlassAppearance appearance;
  final BreezeThemeMode themeMode;
  final EdgeInsetsGeometry? padding;
  final bool elevatedSheet;

  /// Bars refract their backdrop where the renderer can; sheets stay blurred
  /// so their text is easy to read.
  final bool liquid;

  /// Blurs liquid glass enough to read a menu over a page of text.
  final bool soften;

  /// For glass over nothing but a soft colour, where bending or blurring shows
  /// no difference. It looks the same without copying the window, which on
  /// a small graphics chip takes half a frame for each piece of glass.
  final bool still;

  /// Set for glass that is always on screen, to draw it from a small picture
  /// of what is behind it instead of copying the window.
  final GlassBackdrop? backdrop;

  const BreezeGlassSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    required this.appearance,
    required this.themeMode,
    this.padding,
    this.elevatedSheet = false,
    this.liquid = false,
    this.soften = false,
    this.still = false,
    this.backdrop,
  });

  /// Clear liquid glass for [mode]; [transparency] is the user's slider.
  static LiquidGlassStyle liquidStyle(
    BreezeThemeMode mode,
    double transparency, {
    bool soften = false,
    bool panel = false,
    Color? wash,
  }) {
    final light = mode == BreezeThemeMode.light;
    // Smoke and blur clear quickly at first, so the default already shows
    // crisp shapes behind the glass.
    final smoke = pow(1 - transparency, 1.35).toDouble();
    double mix(double smoky, double bare) => bare + (smoky - bare) * smoke;
    // Smoky glass is dark; bare glass only lifts blacks to a soft grey.
    final base = light
        ? const Color(0xFFF7F8FA)
        : Color.lerp(
            const Color(0xFF18181C),
            const Color(0xFF6C6C74),
            transparency,
          )!;
    // Dark text needs more under it than white text does.
    final alpha = light ? mix(0.92, 0.42) : mix(0.92, 0.10);
    if (panel) {
      // Text over a page of covers and text: enough body to read it, and an
      // edge that stands out from whatever is behind.
      final body = light ? base : Color.lerp(base, const Color(0xFF222228), 0.7)!;
      return LiquidGlassStyle(
        tint: (wash == null ? body : Color.lerp(body, wash, 0.4)!).withValues(
          alpha: max(alpha, light ? 0.66 : 0.60),
        ),
        blur: max(6.0, 10 * pow(1 - transparency, 3).toDouble()),
        bend: 0.8,
        rim: light ? 0.22 : 0.36,
      );
    }
    return LiquidGlassStyle(
      // A colour needs a little body to show in glass this clear.
      tint: wash == null
          ? base.withValues(alpha: alpha)
          : Color.lerp(base, wash, 0.6)!.withValues(alpha: max(alpha, 0.34)),
      blur: max(soften ? 6.0 : 0.0, 10 * pow(1 - transparency, 3).toDouble()),
      rim: light ? 0.10 : 0.15,
    );
  }

  /// Saturation matrix (~1.55x) so artwork colors glow through Clear Glass.
  static const ColorFilter _saturationFilter = ColorFilter.matrix(<double>[
    1.38,
    -0.29,
    -0.09,
    0,
    0,
    -0.12,
    1.21,
    -0.09,
    0,
    0,
    -0.12,
    -0.29,
    1.41,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  GlassAppearance effectiveAppearance(BuildContext context) {
    final mq = MediaQuery.maybeOf(context);
    final highContrast = mq?.highContrast ?? false;
    final invert = mq?.invertColors ?? false;
    if (highContrast || invert) return GlassAppearance.solidOled;
    if (themeMode == BreezeThemeMode.oled &&
        appearance == GlassAppearance.solidOled) {
      return GlassAppearance.solidOled;
    }
    return appearance;
  }

  @override
  Widget build(BuildContext context) {
    final effective = effectiveAppearance(context);
    final isLight = themeMode == BreezeThemeMode.light;
    final ui = BreezeScope.maybeOf(context);
    final palette = ui?.palette ?? BreezePalette.of(themeMode);
    final wash = ui?.glassTint == true ? palette.glassTint : null;

    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    if (effective == GlassAppearance.solidOled) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Color.lerp(
            elevatedSheet ? palette.surfaceElevated : palette.surface,
            wash,
            wash == null ? 0 : 0.28,
          ),
          borderRadius: borderRadius,
          border: Border.all(color: palette.hairline, width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isLight ? 0.12 : 0.55),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: borderRadius, child: content),
      );
    }

    final isClear = effective == GlassAppearance.clearGlass;
    final clear =
        ui?.glassTransparency ?? BreezeUiController.defaultGlassTransparency;

    if (isClear && liquid && still) {
      final style = liquidStyle(themeMode, clear, wash: wash);
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          color: style.tint,
          border: Border.all(
            color: Colors.white.withValues(alpha: style.rim),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isLight ? 0.08 : 0.22),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: borderRadius, child: content),
      );
    }
    if (isClear && liquid) {
      return ValueListenableBuilder(
        valueListenable: LiquidGlass.ready,
        builder: (context, ready, _) => !ready
            ? _blurred(wash, isLight, isClear, clear, content)
            : DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: elevatedSheet
                            ? (isLight ? 0.18 : 0.55)
                            : (isLight ? 0.08 : 0.22),
                      ),
                      blurRadius: elevatedSheet ? 30 : 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: _liquid(
                  context,
                  liquidStyle(
                    themeMode,
                    clear,
                    soften: soften,
                    panel: elevatedSheet,
                    wash: wash,
                  ),
                  content,
                ),
              ),
      );
    }
    return _blurred(wash, isLight, isClear, clear, content);
  }

  Widget _liquid(BuildContext context, LiquidGlassStyle style, Widget content) {
    final behind = backdrop;
    if (behind == null) {
      return LiquidGlass(
        borderRadius: borderRadius,
        style: style,
        child: content,
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return GlassPane(
      backdrop: behind,
      borderRadius: borderRadius,
      // As far as the rim can bend, and the blur beyond it.
      reach: 72 * style.bend * (1 + style.chroma) + style.blur + 2,
      look: style,
      paint: (canvas, image, glass) => LiquidGlass.paintOver(
        canvas,
        image,
        glass,
        borderRadius.topLeft.x,
        style,
        dpr,
      ),
      child: content,
    );
  }

  Widget _overBackdrop(ImageFilter filter, double sigma, Widget pane) {
    final behind = backdrop;
    if (behind == null) return BackdropFilter(filter: filter, child: pane);
    return GlassPane(
      backdrop: behind,
      borderRadius: borderRadius,
      reach: sigma * 2.5,
      look: (sigma, appearance),
      paint: (canvas, image, _) =>
          canvas.drawImage(image, Offset.zero, Paint()..imageFilter = filter),
      child: pane,
    );
  }

  Widget _blurred(
    Color? wash,
    bool isLight,
    bool isClear,
    double clear,
    Widget content,
  ) {
    // 1 at this transparency; more smoke below it, less above. Sheets never
    // drop below what their text needs.
    const mid = 0.45;
    final smoke = clear <= mid
        ? 1 + (mid - clear) / mid
        : 1 - 0.7 * (clear - mid) / (1 - mid);
    final amount = !isClear
        ? 1.0
        : (elevatedSheet && smoke < 0.85 ? 0.85 : smoke);
    double alpha(double base) =>
        isClear ? (base * amount).clamp(0.0, 0.94) : base;
    final blurSigma = isClear
        ? (elevatedSheet ? 26.0 : 22.0) * amount.clamp(0.3, 1.2)
        : 18.0;

    final Gradient fillGradient;
    final Color borderColor;
    if (isLight) {
      fillGradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isClear
            ? [
                // Dark text, and a dimmed page behind a sheet.
                Colors.white.withValues(
                  alpha: elevatedSheet ? 0.90 : max(alpha(0.46), 0.42),
                ),
                Colors.white.withValues(
                  alpha: elevatedSheet ? 0.84 : max(alpha(0.28), 0.36),
                ),
              ]
            : [
                Colors.white.withValues(alpha: 0.86),
                const Color(0xFFF1F3F8).withValues(alpha: 0.82),
              ],
      );
      borderColor = Colors.black.withValues(alpha: isClear ? 0.12 : 0.10);
    } else {
      fillGradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isClear
            ? [
                Colors.white.withValues(alpha: elevatedSheet ? 0.16 : 0.14),
                const Color(
                  0xFF0A0A0E,
                ).withValues(alpha: alpha(elevatedSheet ? 0.72 : 0.34)),
              ]
            : [
                const Color(0xFF1F1F26).withValues(alpha: 0.80),
                const Color(0xFF14141A).withValues(alpha: 0.84),
              ],
      );
      borderColor = Colors.white.withValues(alpha: isClear ? 0.26 : 0.15);
    }

    Gradient fill = fillGradient;
    if (wash != null) {
      fill = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          for (final c in fillGradient.colors)
            Color.alphaBlend(wash.withValues(alpha: 0.34), c),
        ],
      );
    }

    final filter = isClear
        ? ImageFilter.compose(
            outer: _saturationFilter,
            inner: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          )
        : ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma);

    final pane = DecoratedBox(
      decoration: BoxDecoration(
        gradient: fill,
        borderRadius: borderRadius,
        border: Border.all(color: borderColor, width: 1),
      ),
      child: content,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isLight ? 0.10 : 0.42),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: still ? pane : _overBackdrop(filter, blurSigma, pane),
      ),
    );
  }
}
