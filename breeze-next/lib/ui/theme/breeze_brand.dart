import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'slow_clock.dart';
import 'tokens.dart';

/// Signature `breeze.` wordmark with tinted dot and Breeze opening wind-ribbon
/// micro-animation on hover (rate-limited with a cooldown so repeated hovers
/// stay tasteful and calm).
class BreezeWordmark extends StatefulWidget {
  final BreezePalette palette;
  final double fontSize;
  final VoidCallback? onTap;
  final bool animateOnHover;

  /// Plays the ribbon once when the wordmark appears.
  final bool animateOnShow;
  final Duration hoverCooldown;

  const BreezeWordmark({
    super.key,
    required this.palette,
    this.fontSize = 20,
    this.onTap,
    this.animateOnHover = true,
    this.animateOnShow = false,
    this.hoverCooldown = const Duration(seconds: 4),
  });

  @override
  State<BreezeWordmark> createState() => _BreezeWordmarkState();
}

class _BreezeWordmarkState extends State<BreezeWordmark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  DateTime? _lastFinished;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _lastFinished = DateTime.now();
          _controller.reset();
        }
      });
  }

  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shown) return;
    _shown = true;
    if (widget.animateOnShow && !BreezeTokens.isReducedMotion(context)) {
      _controller.forward(from: 0);
    }
  }

  void _triggerHoverAnimation() {
    if (!widget.animateOnHover || BreezeTokens.isReducedMotion(context)) return;
    if (_controller.isAnimating) return;
    final last = _lastFinished;
    if (last != null && DateTime.now().difference(last) < widget.hoverCooldown) {
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final letters = const ['b', 'r', 'e', 'e', 'z', 'e'];
    final baseStyle = TextStyle(
      color: widget.palette.ink,
      fontSize: widget.fontSize,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.9,
      height: 1.0,
    );

    final content = AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final active = _controller.isAnimating && t > 0;
        final dotWave = active
            ? math.sin(((t - 0.35) / 0.55).clamp(0.0, 1.0) * math.pi)
            : 0.0;

        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerLeft,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                for (var i = 0; i < letters.length; i++)
                  Builder(
                    builder: (_) {
                      final start = 0.06 * i;
                      final local = active
                          ? ((t - start) / 0.42).clamp(0.0, 1.0)
                          : 0.0;
                      final lift = -2.8 * math.sin(local * math.pi);
                      final tint = math.sin(local * math.pi) * 0.45;
                      return Transform.translate(
                        offset: Offset(0, lift),
                        child: Text(
                          letters[i],
                          style: baseStyle.copyWith(
                            color: Color.lerp(
                              widget.palette.ink,
                              widget.palette.accent,
                              tint,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                Transform.scale(
                  scale: 1.0 + 0.38 * dotWave,
                  child: Text(
                    '.',
                    style: baseStyle.copyWith(
                      color: widget.palette.brandDot,
                      shadows: dotWave > 0.05
                          ? [
                              Shadow(
                                color: widget.palette.brandDot.withValues(
                                  alpha: 0.75 * dotWave,
                                ),
                                blurRadius: 10 * dotWave,
                              ),
                            ]
                          : null,
                    ),
                  ),
                ),
                if (active) ...[
                  const SizedBox(width: 4),
                  SizedBox(
                    width: widget.fontSize * 1.15,
                    height: widget.fontSize * 0.95,
                    child: CustomPaint(
                      painter: _BreezeWindRibbonPainter(
                        progress: t,
                        primary: widget.palette.brandDot,
                        secondary: widget.palette.accent,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );

    final interactive = MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => _triggerHoverAnimation(),
      child: widget.onTap == null
          ? content
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: content,
            ),
    );
    return interactive;
  }
}

/// Twin cubic-Bezier Breeze wind-gust curls adapted from Breeze's native
/// opening animation (`IntroOverlay.java`).
class _BreezeWindRibbonPainter extends CustomPainter {
  final double progress;
  final Color primary;
  final Color secondary;

  const _BreezeWindRibbonPainter({
    required this.progress,
    required this.primary,
    required this.secondary,
  });

  static double _cubic(double a, double b, double c, double d, double t) {
    final u = 1 - t;
    return u * u * u * a +
        3 * u * u * t * b +
        3 * u * t * t * c +
        t * t * t * d;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final fade = progress < 0.15
        ? progress / 0.15
        : progress > 0.78
        ? ((1.0 - progress) / 0.22).clamp(0.0, 1.0)
        : 1.0;
    if (fade <= 0.01) return;

    final sx = size.width / 46.0;
    final sy = size.height / 42.0;

    final head1 = (progress / 0.72).clamp(0.0, 1.0);
    final tail1 = ((progress - 0.34) / 0.66).clamp(0.0, 1.0);
    _drawCurve1(canvas, sx, sy, tail1, head1, primary.withValues(alpha: fade));

    final p2Progress = ((progress - 0.08) / 0.88).clamp(0.0, 1.0);
    final head2 = (p2Progress / 0.72).clamp(0.0, 1.0);
    final tail2 = ((p2Progress - 0.36) / 0.64).clamp(0.0, 1.0);
    _drawCurve2(
      canvas,
      sx,
      sy,
      tail2,
      head2,
      secondary.withValues(alpha: 0.9 * fade),
    );
  }

  void _drawCurve1(
    Canvas canvas,
    double sx,
    double sy,
    double start,
    double end,
    Color color,
  ) {
    if (end <= start) return;
    const steps = 40;
    final path = Path();
    var moved = false;
    for (var i = 0; i <= steps; i++) {
      final u = i / steps;
      if (u < start || u > end) continue;
      double x, y;
      if (u <= 0.5) {
        final k = u * 2;
        x = _cubic(6, 15, 16, 25, k);
        y = _cubic(18, 18, 10, 10, k);
      } else {
        final k = (u - 0.5) * 2;
        x = _cubic(25, 35, 37, 30, k);
        y = _cubic(10, 10, 20, 22, k);
      }
      if (!moved) {
        path.moveTo(x * sx, y * sy);
        moved = true;
      } else {
        path.lineTo(x * sx, y * sy);
      }
    }
    if (!moved) return;
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _drawCurve2(
    Canvas canvas,
    double sx,
    double sy,
    double start,
    double end,
    Color color,
  ) {
    if (end <= start) return;
    const steps = 44;
    final path = Path();
    var moved = false;
    for (var i = 0; i <= steps; i++) {
      final u = i / steps;
      if (u < start || u > end) continue;
      double x, y;
      if (u <= 0.48) {
        final k = u / 0.48;
        x = 4 + 30 * k;
        y = 26;
      } else if (u <= 0.82) {
        final k = (u - 0.48) / 0.34;
        x = _cubic(34, 43, 42, 34, k);
        y = _cubic(26, 26, 36, 36, k);
      } else {
        final k = (u - 0.82) / 0.18;
        x = _cubic(34, 30, 28, 29, k);
        y = _cubic(36, 36, 34, 31, k);
      }
      if (!moved) {
        path.moveTo(x * sx, y * sy);
        moved = true;
      } else {
        path.lineTo(x * sx, y * sy);
      }
    }
    if (!moved) return;
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.85
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_BreezeWindRibbonPainter old) =>
      old.progress != progress ||
      old.primary != primary ||
      old.secondary != secondary;
}

/// Subtle animated 3-bar Breeze soundwave overlay shown on the active track's
/// thumbnail. Freezes cleanly when paused or when reduced motion is enabled.
class BreezeSoundwaveBadge extends StatefulWidget {
  final bool playing;
  final double size;
  final Color color;

  const BreezeSoundwaveBadge({
    super.key,
    required this.playing,
    this.size = 24,
    this.color = Colors.white,
  });

  @override
  State<BreezeSoundwaveBadge> createState() => _BreezeSoundwaveBadgeState();
}

class _BreezeSoundwaveBadgeState extends State<BreezeSoundwaveBadge> {
  static const _loop = 900;
  final ValueNotifier<double> _phase = ValueNotifier(0);
  bool _moving = false;

  void _beat() =>
      _phase.value = SlowClock.instance.now.inMilliseconds % _loop / _loop;

  void _move(bool on) {
    if (on == _moving) return;
    _moving = on;
    on
        ? SlowClock.instance.addListener(_beat)
        : SlowClock.instance.removeListener(_beat);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(BreezeSoundwaveBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final reduced = BreezeTokens.isReducedMotion(context);
    _move(
      widget.playing && !reduced && TickerMode.valuesOf(context).enabled,
    );
  }

  @override
  void dispose() {
    _move(false);
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = BreezeTokens.isReducedMotion(context);
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.56),
        borderRadius: BorderRadius.circular(widget.size * 0.28),
      ),
      padding: EdgeInsets.all(widget.size * 0.22),
      // Painted, not laid out: a change of layout seventeen times a second would
      // make Breeze describe the whole window to screen readers each time.
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SoundwavePainter(
            phase: _phase,
            state: !widget.playing
                ? _Wave.paused
                : reduced
                ? _Wave.still
                : _Wave.moving,
            barWidth: math.max(2.0, widget.size * 0.11),
            color: widget.color,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

enum _Wave { paused, still, moving }

class _SoundwavePainter extends CustomPainter {
  final ValueNotifier<double> phase;
  final _Wave state;
  final double barWidth;
  final Color color;
  _SoundwavePainter({
    required this.phase,
    required this.state,
    required this.barWidth,
    required this.color,
  }) : super(repaint: phase);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final t = state == _Wave.moving ? phase.value : 0.25;
    for (final (i, shift) in const [0.0, 0.33, 0.66].indexed) {
      final height =
          size.height *
          (state == _Wave.paused
              ? 0.38
              : 0.35 +
                    0.65 * (0.5 + 0.5 * math.sin((t + shift) * math.pi * 2)));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            i * (size.width - barWidth) / 2,
            size.height - height,
            barWidth,
            height,
          ),
          Radius.circular(barWidth / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SoundwavePainter old) =>
      old.state != state || old.color != color || old.barWidth != barWidth;
}

/// The wind of Breeze's logo, on its own.
class BreezeWind extends StatelessWidget {
  final Color color;
  final double size;
  const BreezeWind({super.key, required this.color, this.size = 38});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _Wind(color));
}

class _Wind extends CustomPainter {
  final Color color;
  const _Wind(this.color);

  // The same lines as the launcher icon's.
  static final _lines = Path()
    ..moveTo(10, 18)
    ..cubicTo(17, 18, 17, 12, 25, 12)
    ..cubicTo(34, 12, 35, 21, 29, 23)
    ..moveTo(8, 27)
    ..lineTo(34, 27)
    ..cubicTo(42, 27, 41, 36, 34, 36)
    ..cubicTo(31, 36, 29, 34, 29, 32);

  @override
  void paint(Canvas canvas, Size size) => canvas
    ..scale(size.width / 38)
    ..translate(-5, -5)
    ..drawPath(
      _lines,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

  @override
  bool shouldRepaint(_Wind old) => old.color != color;
}
