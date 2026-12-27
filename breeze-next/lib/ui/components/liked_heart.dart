import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';

/// Lays a small heart of clear glass, with a hint of red, over the top right
/// corner of a song's cover while the song is liked.
///
/// The glass is drawn, not refracted: many covers scroll by at once.
class LikedCover extends StatelessWidget {
  final Track track;
  final Widget child;
  final double heart;
  const LikedCover({
    super.key,
    required this.track,
    required this.child,
    this.heart = 24,
  });

  @override
  Widget build(BuildContext context) {
    // A favourite station is not a liked song.
    final liked =
        !track.id.startsWith('radio-') &&
        BreezeScope.of(context).reactionFor(track.id) == Reaction.like;
    return Stack(
      children: [
        child,
        if (liked)
          Positioned(
            top: heart / 3,
            right: heart / 3,
            child: IgnorePointer(
              child: Semantics(
                label: t('Liked'),
                child: CustomPaint(
                  key: ValueKey('liked-heart-${track.id}'),
                  size: Size.square(heart),
                  painter: const _GlassHeart(),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _GlassHeart extends CustomPainter {
  const _GlassHeart();

  static const _tint = Color(0xFFFF4058);

  /// A heart in a square of side 1.
  static final _unit = Path()
    ..moveTo(0.5, 0.92)
    ..cubicTo(0.44, 0.87, 0.04, 0.62, 0.04, 0.34)
    ..cubicTo(0.04, 0.18, 0.16, 0.08, 0.29, 0.08)
    ..cubicTo(0.38, 0.08, 0.46, 0.13, 0.5, 0.21)
    ..cubicTo(0.54, 0.13, 0.62, 0.08, 0.71, 0.08)
    ..cubicTo(0.84, 0.08, 0.96, 0.18, 0.96, 0.34)
    ..cubicTo(0.96, 0.62, 0.56, 0.87, 0.5, 0.92)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final box = Offset.zero & size;
    final heart = _unit.transform(Matrix4.diagonal3Values(s, s, 1).storage);

    // A soft shadow around the glass, never under it, so it stays clear.
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(box.inflate(s / 2))
        ..addPath(heart, Offset.zero),
    );
    canvas.drawPath(
      heart.shift(Offset(0, s * 0.03)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.5)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.09),
    );
    canvas.restore();

    // The body: light at the top, the red gathering at the tip.
    canvas.drawPath(
      heart,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(Colors.white, _tint, 0.35)!.withValues(alpha: 0.30),
            _tint.withValues(alpha: 0.24),
            _tint.withValues(alpha: 0.38),
          ],
          stops: const [0, 0.5, 1],
        ).createShader(box),
    );

    canvas.save();
    canvas.clipPath(heart);
    // Light caught inside the left lobe.
    canvas.drawOval(
      Rect.fromLTWH(s * 0.13, s * 0.14, s * 0.27, s * 0.17),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.5)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.04),
    );
    // The rim, half of it cut off by the edge.
    canvas.drawPath(
      heart,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.11
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.95),
            Colors.white.withValues(alpha: 0.45),
            Colors.white.withValues(alpha: 0.75),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(box),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassHeart old) => false;
}
