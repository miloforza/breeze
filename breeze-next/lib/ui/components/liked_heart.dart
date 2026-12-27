import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';

/// Lays a small heart of clear glass, with a trace of red, over the top right
/// corner of a song's cover while the song is liked.
///
/// Under a mouse pointer ([hovered]) the heart is a button, and a song not
/// liked yet shows an empty one. A touch never lands on it: it plays the song.
///
/// The glass is drawn, not refracted: many covers scroll by at once.
class LikedCover extends StatelessWidget {
  final Track track;
  final Widget child;
  final bool hovered;
  const LikedCover({
    super.key,
    required this.track,
    required this.child,
    this.hovered = false,
  });

  static const _heart = 24.0, _margin = 8.0;

  @override
  Widget build(BuildContext context) {
    // A favourite station is not a liked song.
    if (track.id.startsWith('radio-')) return child;
    final ui = BreezeScope.of(context);
    final liked = ui.reactionFor(track.id) == Reaction.like;
    Widget? heart;
    if (liked || hovered) {
      heart = Padding(
        padding: const EdgeInsets.all(_margin),
        child: CustomPaint(
          key: ValueKey('${liked ? 'liked' : 'empty'}-heart-${track.id}'),
          size: const Size.square(_heart),
          painter: _GlassHeart(filled: liked),
        ),
      );
      heart = hovered
          ? Tooltip(
              message: t(liked ? 'Remove like' : 'Like'),
              child: InkWell(
                key: ValueKey('heart-button-${track.id}'),
                mouseCursor: SystemMouseCursors.click,
                customBorder: const CircleBorder(),
                onTap: () {
                  ui.toggleLike(track);
                  ui.showToast(
                    t(liked ? 'Like removed' : 'Added to Liked songs'),
                  );
                },
                child: heart,
              ),
            )
          : IgnorePointer(
              child: Semantics(label: t('Liked'), child: heart),
            );
    }
    return Stack(
      children: [
        child,
        if (heart != null) Positioned(top: 0, right: 0, child: heart),
      ],
    );
  }
}

class _GlassHeart extends CustomPainter {
  /// An empty heart is only a rim, for a song not liked yet.
  final bool filled;
  const _GlassHeart({required this.filled});

  static const _tint = Color(0xFFE0202C);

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
        ..color = Colors.black.withValues(alpha: 0.4)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.09),
    );
    canvas.restore();

    if (filled) _fill(canvas, heart, box);

    // The rim, half of it cut off by the edge.
    canvas.save();
    canvas.clipPath(heart);
    canvas.drawPath(
      heart,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * (filled ? 0.085 : 0.12)
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.85),
            Colors.white.withValues(alpha: filled ? 0.30 : 0.6),
            Colors.white.withValues(alpha: filled ? 0.55 : 0.7),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(box),
    );
    canvas.restore();
  }

  void _fill(Canvas canvas, Path heart, Rect box) {
    final s = box.width;
    // The body: clear, with a trace of red gathering at the tip.
    canvas.drawPath(
      heart,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.10),
            _tint.withValues(alpha: 0.07),
            _tint.withValues(alpha: 0.20),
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
        ..color = Colors.white.withValues(alpha: 0.28)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * 0.04),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassHeart old) => old.filled != filled;
}
