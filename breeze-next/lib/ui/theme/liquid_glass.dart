import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// How a piece of liquid glass bends and tints what is behind it. [edge] and
/// [bend] are shares of its shorter side; [blur] is in logical pixels.
@immutable
class LiquidGlassStyle {
  final double edge, bend, blur, chroma, zoom, rim;
  final Color tint;

  /// Leaves the backdrop's brightness alone.
  final bool clear;

  const LiquidGlassStyle({
    required this.tint,
    this.edge = 0.36,
    this.bend = 0.62,
    this.blur = 1,
    this.chroma = 0,
    this.zoom = 1,
    this.rim = 0.16,
    this.clear = false,
  });

  @override
  bool operator ==(Object other) =>
      other is LiquidGlassStyle &&
      other.edge == edge &&
      other.bend == bend &&
      other.blur == blur &&
      other.chroma == chroma &&
      other.zoom == zoom &&
      other.rim == rim &&
      other.clear == clear &&
      other.tint == tint;

  @override
  int get hashCode =>
      Object.hash(edge, bend, blur, chroma, zoom, rim, clear, tint);
}

/// Refracting glass drawn by `shaders/liquid_glass.frag`. Only Impeller can run
/// a shader over the backdrop, so check [ready] and draw blurred glass if false.
class LiquidGlass extends SingleChildRenderObjectWidget {
  final BorderRadius borderRadius;
  final LiquidGlassStyle style;

  const LiquidGlass({
    super.key,
    required this.borderRadius,
    required this.style,
    super.child,
  });

  static ui.FragmentProgram? _program;

  /// True once the shader is loaded on a renderer that supports it.
  static final ValueNotifier<bool> ready = ValueNotifier(false);

  static ui.FragmentProgram? _lens;

  /// The lens that glides over labels. It bends a picture of them instead of
  /// the window, so any renderer can draw it. Null until it is loaded.
  static ui.FragmentShader? lensShader() => _lens?.fragmentShader();

  static Future<void> load() async {
    try {
      _lens ??= await ui.FragmentProgram.fromAsset('shaders/glass_lens.frag');
    } catch (e) {
      debugPrint('The gliding lens is unavailable: $e');
    }
    if (_program != null || !ui.ImageFilter.isShaderFilterSupported) return;
    try {
      _program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass.frag',
      );
      ready.value = true;
    } catch (e) {
      debugPrint('Liquid glass is unavailable: $e');
    }
  }

  /// The glass at [rect] over a picture of [size], in physical pixels.
  static ui.FragmentShader _shader(
    Size size,
    Rect rect,
    double cornerRadius,
    LiquidGlassStyle s,
    double dpr,
  ) {
    final short = rect.shortestSide / dpr;
    // Bends no deeper than a menu bar's glass, so big panes stay calm inside.
    final depth = math.min(short, 72.0) * dpr;
    // A new shader each time: the engine compares filters by their shader.
    final shader = _program!.fragmentShader();
    final values = [
      size.width,
      size.height,
      rect.left,
      rect.top,
      rect.width,
      rect.height,
      cornerRadius.clamp(0.0, short / 2) * dpr,
      s.edge * depth,
      s.bend * depth,
      s.blur * dpr,
      s.chroma,
      s.zoom,
      s.rim,
      s.clear ? 0.0 : 1.0,
      s.tint.r,
      s.tint.g,
      s.tint.b,
      s.tint.a,
    ];
    for (final (i, v) in values.indexed) {
      shader.setFloat(i, v);
    }
    return shader;
  }

  /// The same glass over a picture of what is behind it; see [GlassPane].
  static void paintOver(
    Canvas canvas,
    ui.Image behind,
    Rect glass,
    double cornerRadius,
    LiquidGlassStyle style,
    double dpr,
  ) {
    final size = Size(behind.width.toDouble(), behind.height.toDouble());
    final shader = _shader(size, glass, cornerRadius, style, dpr)
      ..setImageSampler(0, behind, filterQuality: FilterQuality.low);
    canvas.drawRect(glass, Paint()..shader = shader);
    shader.dispose();
  }

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderLiquidGlass(
    borderRadius,
    style,
    MediaQuery.devicePixelRatioOf(context),
    View.of(context).devicePixelRatio,
  );

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderLiquidGlass).update(
        borderRadius,
        style,
        MediaQuery.devicePixelRatioOf(context),
        View.of(context).devicePixelRatio,
      );
}

class _RenderLiquidGlass extends RenderProxyBox {
  BorderRadius _radius;
  LiquidGlassStyle _style;
  double _dpr;

  /// The window's own; [_dpr] is more where Breeze is drawn enlarged.
  double _window;

  _RenderLiquidGlass(this._radius, this._style, this._dpr, this._window);

  void update(
    BorderRadius radius,
    LiquidGlassStyle style,
    double dpr,
    double window,
  ) {
    if (radius == _radius &&
        style == _style &&
        dpr == _dpr &&
        window == _window) {
      return;
    }
    _window = window;
    _radius = radius;
    _style = style;
    _dpr = dpr;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  ui.ImageFilter _filter() => ui.ImageFilter.shader(
    LiquidGlass._shader(
      Size.zero, // The engine writes the backdrop's size.
      (localToGlobal(Offset.zero) * _window) & (size * _dpr),
      _radius.topLeft.x,
      _style,
      _dpr,
    ),
    filterQuality: FilterQuality.low,
  );

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      _radius.toRRect(Offset.zero & size),
      (context, offset) => context.pushLayer(
        BackdropFilterLayer(filter: _filter()),
        super.paint,
        offset,
      ),
    );
  }
}
