import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../i18n/i18n.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// Picks a picture, lets the listener place it in the circle, and keeps that.
Future<void> chooseAvatar(BuildContext context, BreezeUiController app) async {
  try {
    final picked = await app.onPickAvatar?.call();
    if (picked == null) return;
    final image = await _open(picked);
    try {
      if (!context.mounted) return;
      final placed = await showGeneralDialog<Uint8List>(
        context: context,
        barrierDismissible: true,
        barrierLabel: t('Close'),
        barrierColor: Colors.black54,
        transitionDuration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 260),
        ),
        pageBuilder: (_, _, _) => AvatarCropper(image: image, app: app),
        transitionBuilder: (_, animation, _, child) {
          final eased = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: eased,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, 0.08),
                end: Offset.zero,
              ).animate(eased),
              child: child,
            ),
          );
        },
      );
      if (placed != null) await app.setProfilePicture(placed);
    } finally {
      // The popup still shows it while it closes.
      Timer(const Duration(milliseconds: 600), image.dispose);
    }
  } on FormatException catch (e) {
    app.showToast(t(e.message));
  } catch (_) {
    app.showToast(t('Could not load that picture.'));
  }
}

/// A photo of many megapixels is opened no larger than this needs.
Future<ui.Image> _open(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (w, h) {
      final scale = math.min(1.0, 1600 / math.min(w, h));
      return ui.TargetImageSize(
        width: math.max(1, (w * scale).round()),
        height: math.max(1, (h * scale).round()),
      );
    },
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

class AvatarCropper extends StatefulWidget {
  final ui.Image image;
  final BreezeUiController app;
  const AvatarCropper({super.key, required this.image, required this.app});

  /// The largest side of what is kept.
  static const edge = 384;
  static const maxZoom = 5.0;

  @override
  State<AvatarCropper> createState() => _AvatarCropperState();
}

class _AvatarCropperState extends State<AvatarCropper> {
  final _view = TransformationController();
  double _side = 0;
  bool _busy = false;

  /// How large the picture is shown when it just covers the circle.
  double get _fit => _side / math.min(widget.image.width, widget.image.height);
  Size get _shown =>
      Size(widget.image.width * _fit, widget.image.height * _fit);

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void _measure(double side) {
    if (side == _side) return;
    _side = side;
    // Starts in the middle.
    _place(1, Offset(_shown.width / 2, _shown.height / 2));
  }

  /// Puts [centre] of the picture in the middle of the circle, as far as the
  /// picture reaches.
  void _place(double zoom, Offset centre) {
    double along(double c, double length) =>
        (_side / 2 - c * zoom).clamp(_side - length * zoom, 0.0);
    _view.value = Matrix4.identity()
      ..translateByDouble(
        along(centre.dx, _shown.width),
        along(centre.dy, _shown.height),
        0,
        1,
      )
      ..scaleByDouble(zoom, zoom, 1, 1);
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final zoom = _view.value.getMaxScaleOnAxis();
    final from = _view.toScene(Offset.zero) / _fit;
    final width = _side / zoom / _fit;
    final edge = math.min(AvatarCropper.edge, math.max(1, width.round()));
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      widget.image,
      from & Size.square(width),
      Offset.zero & Size.square(edge.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    Uint8List? png;
    try {
      final small = await picture.toImage(edge, edge);
      png = (await small.toByteData(
        format: ui.ImageByteFormat.png,
      ))?.buffer.asUint8List();
      small.dispose();
    } finally {
      picture.dispose();
    }
    if (mounted) navigator.pop(png);
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app, palette = app.palette;
    final screen = MediaQuery.sizeOf(context);
    _measure(math.min(300, math.min(screen.width - 88, screen.height - 260)));
    return Center(
      child: BreezeGlassSurface(
        borderRadius: BorderRadius.circular(28),
        appearance: app.glassAppearance,
        themeMode: app.themeMode,
        elevatedSheet: true,
        padding: const EdgeInsets.all(20),
        child: Material(
          type: MaterialType.transparency,
          child: SizedBox(
            width: _side,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  t('Place your picture'),
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: SizedBox.square(
                    dimension: _side,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        InteractiveViewer(
                          key: const ValueKey('avatar-place'),
                          transformationController: _view,
                          constrained: false,
                          minScale: 1,
                          maxScale: AvatarCropper.maxZoom,
                          child: SizedBox.fromSize(
                            size: _shown,
                            child: RawImage(
                              image: widget.image,
                              fit: BoxFit.fill,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                        const IgnorePointer(
                          child: CustomPaint(painter: _Circle()),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(
                      Icons.zoom_out_rounded,
                      size: 20,
                      color: palette.inkMuted,
                    ),
                    Expanded(
                      child: ValueListenableBuilder(
                        valueListenable: _view,
                        builder: (context, view, _) => Slider(
                          key: const ValueKey('avatar-zoom'),
                          min: 1,
                          max: AvatarCropper.maxZoom,
                          value: view.getMaxScaleOnAxis().clamp(
                            1,
                            AvatarCropper.maxZoom,
                          ),
                          semanticFormatterCallback: (v) =>
                              '${(v * 100).round()}%',
                          onChanged: (zoom) => _place(
                            zoom,
                            _view.toScene(Offset(_side / 2, _side / 2)),
                          ),
                        ),
                      ),
                    ),
                    Icon(
                      Icons.zoom_in_rounded,
                      size: 20,
                      color: palette.inkMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const ValueKey('avatar-cancel'),
                      onPressed: () => Navigator.pop(context),
                      child: Text(t('Cancel')),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const ValueKey('avatar-save'),
                      onPressed: _busy ? null : () => unawaited(_save()),
                      child: Text(t('Save')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dims what falls outside the circle.
class _Circle extends CustomPainter {
  const _Circle();

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(all)
          ..addOval(all.deflate(2)),
        Paint()..color = Colors.black.withValues(alpha: 0.55),
      )
      ..drawOval(
        all.deflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withValues(alpha: 0.85),
      );
  }

  @override
  bool shouldRepaint(_Circle old) => false;
}
