import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// What lies behind a pane of glass that is always on screen.
///
/// A backdrop filter copies the whole window for every pane and every picture,
/// even if only a clock moved elsewhere; on a small graphics chip that takes
/// longer than all the rest. Here [GlassSource] notes when what it shows has
/// changed, and a [GlassPane] with the same backdrop then takes a picture of
/// just the part behind it. Nothing in the source may lie over the pane.
class GlassBackdrop {
  _SourceLayer? _layer;
  RenderBox? _box;
  int _changes = 0;
  bool _taking = false;
}

/// Shows [child], an opaque part of the window, as the backdrop of glass.
class GlassSource extends SingleChildRenderObjectWidget {
  final GlassBackdrop backdrop;
  const GlassSource({super.key, required this.backdrop, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassSource(backdrop);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderGlassSource).backdrop = backdrop;
}

class _RenderGlassSource extends RenderProxyBox {
  _RenderGlassSource(this._backdrop);

  GlassBackdrop _backdrop;
  set backdrop(GlassBackdrop value) {
    if (value == _backdrop) return;
    _release();
    _backdrop = value;
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => true;

  @override
  OffsetLayer updateCompositedLayer({required OffsetLayer? oldLayer}) {
    final layer = oldLayer is _SourceLayer ? oldLayer : _SourceLayer();
    layer.backdrop = _backdrop;
    _backdrop
      .._layer = layer
      .._box = this;
    return layer;
  }

  void _release() {
    if (_backdrop._box != this) return;
    _backdrop
      .._layer = null
      .._box = null;
  }

  @override
  void detach() {
    _release();
    super.detach();
  }
}

class _SourceLayer extends OffsetLayer {
  GlassBackdrop? backdrop;

  /// Only called when something inside has changed.
  @override
  void addToScene(ui.SceneBuilder builder) {
    if (backdrop case final b? when !b._taking) b._changes++;
    super.addToScene(builder);
  }
}

/// Draws what [picture] shows through the glass: [behind] is the picture of
/// the backdrop, where the glass covers [glass]. All in physical pixels.
typedef PaintGlass = void Function(Canvas canvas, ui.Image behind, Rect glass);

/// Glass over a [GlassSource], under [child].
class GlassPane extends SingleChildRenderObjectWidget {
  final GlassBackdrop backdrop;
  final BorderRadius borderRadius;

  /// How far around itself the glass can see, in logical pixels.
  final double reach;

  /// Tells one look from another; [paint] is used again when it changes.
  final Object look;
  final PaintGlass paint;

  const GlassPane({
    super.key,
    required this.backdrop,
    required this.borderRadius,
    required this.reach,
    required this.look,
    required this.paint,
    super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGlassPane()..update(this, MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderGlassPane).update(
        this,
        MediaQuery.devicePixelRatioOf(context),
      );
}

class _RenderGlassPane extends RenderProxyBox {
  GlassPane? _pane;
  double _dpr = 1;
  final LayerHandle<_PaneLayer> _glass = LayerHandle();

  void update(GlassPane pane, double dpr) {
    final old = _pane;
    _pane = pane;
    if (old != null &&
        old.look == pane.look &&
        old.backdrop == pane.backdrop &&
        old.borderRadius == pane.borderRadius &&
        dpr == _dpr) {
      return;
    }
    _dpr = dpr;
    _glass.layer?.seen = -1;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final layer = _glass.layer ??= _PaneLayer(this);
    layer.offset = offset;
    context.addLayer(layer);
    super.paint(context, offset);
  }

  @override
  void dispose() {
    _glass.layer = null;
    super.dispose();
  }
}

class _PaneLayer extends Layer {
  _PaneLayer(this.pane);

  final _RenderGlassPane pane;
  Offset offset = Offset.zero;
  int seen = -1;
  Rect _place = Rect.zero;
  ui.Image? _image;
  ui.Picture? _drawn;
  Offset? _drawnAt;

  /// Asked on every picture, because the source may have changed.
  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  void addToScene(ui.SceneBuilder builder) {
    final backdrop = pane._pane!.backdrop, box = backdrop._box;
    if (box != null && backdrop._layer != null && box.attached) {
      final place = MatrixUtils.transformRect(
        pane.getTransformTo(box),
        Offset.zero & pane.size,
      );
      if (backdrop._changes != seen || place != _place) {
        _look(backdrop, box, place);
        seen = backdrop._changes;
        _place = place;
        _drawnAt = null;
      }
    }
    final image = _image;
    if (image == null) return;
    if (_drawnAt != offset) {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        offset &
            (Size(image.width.toDouble(), image.height.toDouble()) / pane._dpr),
        Paint()..filterQuality = FilterQuality.low,
      );
      _drawn?.dispose();
      _drawn = recorder.endRecording();
      _drawnAt = offset;
    }
    builder.addPicture(Offset.zero, _drawn!);
  }

  void _look(GlassBackdrop backdrop, RenderBox box, Rect place) {
    final widget = pane._pane!, dpr = pane._dpr;
    final seenArea = place
        .inflate(widget.reach)
        .intersect(Offset.zero & box.size);
    if (seenArea.isEmpty) return;
    // Whole pixels, or the picture would be a little soft.
    final area = Rect.fromLTRB(
      (seenArea.left * dpr).floorToDouble() / dpr,
      (seenArea.top * dpr).floorToDouble() / dpr,
      (seenArea.right * dpr).ceilToDouble() / dpr,
      (seenArea.bottom * dpr).ceilToDouble() / dpr,
    );
    backdrop._taking = true;
    final ui.Image behind;
    try {
      behind = backdrop._layer!.toImageSync(area, pixelRatio: dpr);
    } finally {
      backdrop._taking = false;
    }
    final glass = Offset.zero & (place.size * dpr);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..clipRRect((widget.borderRadius * dpr).toRRect(glass))
      ..translate((area.left - place.left) * dpr, (area.top - place.top) * dpr);
    widget.paint(
      canvas,
      behind,
      glass.shift((place.topLeft - area.topLeft) * dpr),
    );
    final picture = recorder.endRecording();
    _image?.dispose();
    _image = picture.toImageSync(glass.width.ceil(), glass.height.ceil());
    picture.dispose();
    behind.dispose();
  }

  @override
  void dispose() {
    _image?.dispose();
    _drawn?.dispose();
    super.dispose();
  }

  @override
  bool findAnnotations<S extends Object>(
    AnnotationResult<S> result,
    Offset localPosition, {
    required bool onlyFirst,
  }) => false;
}
