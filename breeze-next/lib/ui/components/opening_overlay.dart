import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui show Gradient, PointMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import '../theme/opening_style.dart';
import '../theme/tokens.dart';

/// Plays a Breeze opening above the app, waits briefly for the first content,
/// then fades away. It never blocks: a tap skips it and it always ends.
class BreezeOpening extends StatefulWidget {
  final String style;
  final OpeningPalette palette;
  final bool Function() contentReady;
  final VoidCallback onDone;
  final bool haptics;

  const BreezeOpening({
    super.key,
    required this.style,
    required this.palette,
    required this.contentReady,
    required this.onDone,
    this.haptics = false,
  });

  @override
  State<BreezeOpening> createState() => _BreezeOpeningState();
}

class _BreezeOpeningState extends State<BreezeOpening>
    with TickerProviderStateMixin {
  static const _maxContentWait = Duration(milliseconds: 1000);

  late final AnimationController _play = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: OpeningStyle.durationMs(widget.style)),
  );
  late final AnimationController _exit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  Timer? _poll;
  bool _started = false, _tapped = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (BreezeTokens.isReducedMotion(context)) {
      scheduleMicrotask(widget.onDone);
      return;
    }
    _play.addListener(() {
      final ms = _play.value * _play.duration!.inMilliseconds;
      if (!_tapped && ms >= OpeningStyle.hapticMs(widget.style)) {
        _tapped = true;
        if (widget.haptics) unawaited(HapticFeedback.lightImpact());
      }
    });
    _play.addStatusListener((s) {
      if (s == AnimationStatus.completed) _awaitContent(Stopwatch()..start());
    });
    _exit.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onDone();
    });
    unawaited(_play.forward());
  }

  void _awaitContent(Stopwatch waited) {
    if (!mounted) return;
    if (widget.contentReady() || waited.elapsed >= _maxContentWait) {
      _leave();
    } else {
      _poll = Timer(
        const Duration(milliseconds: 40),
        () => _awaitContent(waited),
      );
    }
  }

  void _leave() {
    _poll?.cancel();
    if (!_exit.isAnimating && !_exit.isCompleted) unawaited(_exit.forward());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _play.dispose();
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final out = CurvedAnimation(parent: _exit, curve: Curves.easeOutCubic);
    return ExcludeSemantics(
      child: GestureDetector(
        key: const ValueKey('breeze-opening'),
        behavior: HitTestBehavior.opaque,
        onTap: _leave,
        child: FadeTransition(
          opacity: Tween(begin: 1.0, end: 0.0).animate(out),
          child: ScaleTransition(
            scale: Tween(begin: 1.0, end: 1.045).animate(out),
            child: RepaintBoundary(
              child: CustomPaint(
                painter: OpeningPainter(widget.style, widget.palette, _play),
                size: Size.infinite,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The vector drawing itself, translated from `IntroOverlay.java`. Every shape
/// is computed per frame, so it is sharp at any size and refresh rate.
class OpeningPainter extends CustomPainter {
  final String style;
  final OpeningPalette palette;
  final Animation<double> progress;

  OpeningPainter(this.style, this.palette, this.progress)
    : super(repaint: progress);

  static final _path1 = [
    for (var i = 0; i <= 40; i++) _cubic(10, 18, 17, 18, 17, 12, 25, 12, i / 40),
    for (var i = 1; i <= 40; i++) _cubic(25, 12, 34, 12, 35, 21, 29, 23, i / 40),
  ];
  static final _path2 = [
    for (var i = 0; i <= 43; i++) Offset(8 + 26 * i / 43, 27),
    for (var i = 1; i <= 29; i++) _cubic(34, 27, 42, 27, 41, 36, 34, 36, i / 29),
    for (var i = 1; i <= 18; i++) _cubic(34, 36, 31, 36, 29, 34, 29, 32, i / 18),
  ];
  static const _motes = [
    (-0.85, -0.42, 1.8), (0.78, -0.58, 2.2), (-0.62, 0.65, 1.5),
    (0.92, 0.32, 1.9), (0.18, -0.88, 1.6), (-0.28, 0.85, 2.0),
    (0.52, 0.74, 1.4), (-0.95, 0.12, 1.6),
  ];

  late Canvas _c;
  late double _w, _h, _cx, _cy, _r, _icon, _word, _t;

  final _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  bool shouldRepaint(OpeningPainter old) =>
      old.style != style || old.palette != palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    _c = canvas;
    _w = size.width;
    _h = size.height;
    _t = progress.value * OpeningStyle.durationMs(style) / 1000;
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.background);
    _r = (math.min(_w, _h) * 0.125).clamp(34.0, 62.0);
    _icon = _r / 23.5;
    _word = (_r * 0.72).clamp(23.0, 34.0);
    _cx = _w / 2;
    _cy = _h * (style == OpeningStyle.bloom ? 0.47 : 0.455);
    switch (style) {
      case OpeningStyle.morph:
        _morph();
      case OpeningStyle.bloom:
        _bloom();
      case OpeningStyle.cinema:
        _cinema();
      default:
        _wave();
    }
  }

  Color _accent(double a) => _alpha(palette.accent, a);

  double _glowLevel(double light, double dark, double oled) =>
      palette.oled ? oled : palette.dark ? dark : light;

  void _wave() {
    final t = _t;
    final energy = math.sin(_seg(t, 0.02, 0.58) * math.pi);
    final settled = _outCubic(_seg(t, 0.55, 1.05));
    _glow(
      _cx, _cy, _r * 4.9, palette.accent,
      _glowLevel(0.14, 0.24, 0.16) * (0.4 + 0.6 * math.max(energy, settled)),
    );
    final split = _inOutCubic(_seg(t, 0.28, 0.78));
    final lift = _lerp(0, -_r * 0.34, _outCubic(_seg(t, 0.62, 1.0)));

    final phase = _seg(t, 0.30, 1.15);
    if (phase > 0 && phase < 1) {
      final paint = Paint()
        ..color = _accent(math.sin(phase * math.pi) * (palette.dark ? 0.55 : 0.40));
      final dist = _lerp(_r * 0.62, _r * 2.45, _outCubic(phase));
      for (final (x, y, size) in _motes) {
        _c.drawCircle(
          Offset(_cx + x * dist, _cy + lift + y * dist),
          size * (1 - phase * 0.4),
          paint,
        );
      }
    }

    final bloom = _outBack(_seg(t, 0.52, 0.90));
    if (bloom > 0.01) {
      _badge(_cy + lift, _r * bloom.clamp(0, 1.05), _seg(t, 0.76, 1.16), 1);
    }
    final mix = _inOutCubic(_seg(t, 0.52, 0.82));
    final end = _outCubic(_seg(t, 0, 0.35));
    final span = _lerp(
      18,
      math.min(_w * 0.76, math.max(_w * 0.52, _r * 7.4)),
      _outCubic(_seg(t, 0, 0.24)),
    );
    final amp = (1 - split) * _r * 0.46;
    void lines() {
      for (final (path, dir) in [(_path1, 1.0), (_path2, -0.7)]) {
        _line(path, end, 1, lift, split, (u) => Offset(
          _cx - span / 2 + u * span,
          _cy + amp * math.sin(u * math.pi) * math.sin(t * 14 + u * 8.5) * dir,
        ));
      }
    }
    final width = _lerp(2.2, 2.55 * _icon, split);
    _halo(mix, _lerp(2.4, 2.55 * _icon, split), lines);
    _stroke
      ..color = Color.lerp(palette.accent, palette.stroke, mix)!
      ..strokeWidth = width;
    lines();
    _wordmark(
      _cy + _r + _word * 0.88,
      _outCubic(_seg(t, 0.68, 1.02)),
      _lerp(12, 0, _outCubic(_seg(t, 0.68, 1.06))),
      _outBack(_seg(t, 0.88, 1.18)),
      math.sin(_seg(t, 0.90, 1.42) * math.pi),
    );
  }

  void _morph() {
    final t = _t;
    final open = _outCubic(_seg(t, 0, 0.65));
    _glow(
      _cx, _cy, _lerp(_r * 2, _r * 5.2, open), palette.accent,
      _glowLevel(0.13, 0.22, 0.16) * open,
    );
    final morph = _inOutCubic(_seg(t, 0.18, 0.72));
    final trail =
        math.sin(_seg(t, 0.02, 0.68) * math.pi) * (palette.dark ? 0.32 : 0.25);
    if (trail > 0.01) {
      for (final k in const [-1, 1]) {
        final delay = k > 0 ? 0.05 : 0.0;
        _ribbon(
          _inOutCubic(_seg(t, 0.18 + delay, 0.70)),
          _outCubic(_seg(t, delay, 0.52)),
          40,
          _accent(trail),
          1.25,
          (u) => Offset(
            _lerp(-30, _cx + _r * 1.25, u),
            _cy + k * _r * 0.62 +
                math.sin(u * math.pi * 2.1 + k) * _r * 0.42 * (1 - morph * 0.6),
          ),
        );
      }
    }
    final lift = _lerp(0, -_r * 0.34, _outCubic(_seg(t, 0.56, 0.96)));
    final bloom = _outBack(_seg(t, 0.44, 0.84));
    if (bloom > 0.01) {
      _badge(_cy + lift, _r * bloom.clamp(0, 1.06), _seg(t, 0.66, 1.08), 1);
    }
    final mix = _inOutCubic(_seg(t, 0.44, 0.76));
    void lines() {
      for (final (path, end, lane) in [
        (_path1, _outQuart(_seg(t, 0.04, 0.62)), -_r * 0.42),
        (_path2, _outQuart(_seg(t, 0.10, 0.68)), _r * 0.42),
      ]) {
        _line(path, end, 1, lift, morph, (u) => Offset(
          _lerp(-46, _cx + 18, u),
          _cy + lane + math.sin(u * math.pi * 1.9) * 18,
        ));
      }
    }
    final width = _lerp(3.2, 2.55 * _icon, morph);
    _halo(mix, width, lines);
    _stroke
      ..color = Color.lerp(palette.accent, palette.stroke, mix)!
      ..strokeWidth = width;
    lines();
    _wordmark(
      _cy + _r + _word * 0.88,
      _outCubic(_seg(t, 0.62, 0.96)),
      _lerp(12, 0, _outCubic(_seg(t, 0.62, 1.0))),
      _outBack(_seg(t, 0.80, 1.08)),
      math.sin(_seg(t, 0.82, 1.32) * math.pi),
    );
  }

  void _bloom() {
    final t = _t;
    _glow(
      _cx, _cy - _r * 0.3, _r * 5, palette.accent,
      _glowLevel(0.13, 0.22, 0.14) * _outCubic(_seg(t, 0, 0.45)),
    );
    final ripple = _outQuart(_seg(t, 0.06, 0.72));
    if (ripple > 0 && ripple < 1) {
      _stroke
        ..color = _accent((1 - ripple) * 0.48)
        ..strokeWidth = _lerp(2.2, 0.6, ripple);
      _c.drawCircle(Offset(_cx, _cy), _r + ripple * _r * 1.75, _stroke);
    }
    final breathe = 1 + math.sin(_seg(t, 0.04, 0.48) * math.pi) * 0.06;
    final lift = _lerp(0, -_r * 0.44, _inOutCubic(_seg(t, 0.20, 0.62)));
    _badge(_cy + lift, _r * breathe, _seg(t, 0.18, 0.72), 1);
    _stroke.strokeWidth = 2.55 * _icon * breathe;
    final ghost = _lerp(0.28, 0, _seg(t, 0.12, 0.45));
    if (ghost > 0.01) {
      _stroke.color = _alpha(palette.stroke, ghost);
      _line(_path1, 1, breathe, lift);
      _line(_path2, 1, breathe, lift);
    }
    _stroke.color = palette.stroke;
    _line(_path1, _outQuart(_seg(t, 0.08, 0.56)), breathe, lift);
    _line(_path2, _outQuart(_seg(t, 0.14, 0.62)), breathe, lift);
    _wordmark(
      _cy + lift + _r + _word * 0.96,
      _outCubic(_seg(t, 0.34, 0.68)),
      _lerp(10, 0, _outCubic(_seg(t, 0.34, 0.72))),
      _outBack(_seg(t, 0.52, 0.80)),
      math.sin(_seg(t, 0.54, 1.02) * math.pi),
    );
  }

  void _cinema() {
    final t = _t;
    final p = _inOutCubic(_seg(t, 0, 1.1));
    _glow(
      _lerp(_w * 0.18, _w * 0.62, p), _lerp(_h * 0.34, _h * 0.44, p),
      _r * 5.1, palette.accent, palette.dark ? 0.28 : 0.17,
    );
    _glow(
      _lerp(_w * 0.82, _w * 0.38, p), _lerp(_h * 0.56, _h * 0.47, p),
      _r * 4.6,
      palette.dark ? const Color(0xFF92D3BB) : const Color(0xFF438D72),
      palette.dark ? 0.18 : 0.12,
    );
    final curtain = math.sin(_seg(t, 0, 0.86) * math.pi);
    if (curtain > 0.01) {
      for (var k = 0; k < 5; k++) {
        _ribbon(
          _inOutCubic(_seg(t, 0.24 + k * 0.03, 0.86 + k * 0.02)),
          _outCubic(_seg(t, k * 0.03, 0.62 + k * 0.03)),
          48,
          _accent(curtain * (0.48 - k * 0.07)),
          2.4 - k * 0.28,
          (u) => Offset(
            _lerp(-30, _w + 30, u),
            _cy + (k - 2) * 11 + math.sin(u * math.pi * 2.3 + k * 0.25) * 28,
          ),
        );
      }
    }
    final badge = _outQuart(_seg(t, 0.46, 0.94));
    if (badge > 0.01) {
      final lift = _lerp(6, -_r * 0.30, _outCubic(_seg(t, 0.56, 1.05)));
      final center = Offset(_cx, _cy + lift);
      final glass = _r * 1.24 * _lerp(0.82, 1, badge);
      _c.drawCircle(
        center,
        glass,
        Paint()
          ..shader = ui.Gradient.linear(
            center - Offset(glass, glass),
            center + Offset(glass, glass),
            [
              _alpha(Colors.white, (palette.dark ? 0.16 : 0.82) * badge),
              _alpha(Colors.white, (palette.dark ? 0.03 : 0.32) * badge),
            ],
          ),
      );
      _c.drawCircle(
        center,
        glass,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = palette.dark
              ? _alpha(Colors.white, 0.22 * badge)
              : _alpha(const Color(0xFF192B50), 0.12 * badge),
      );
      final scale = _lerp(0.84, 1, badge);
      _badge(_cy + lift, _r * scale, _seg(t, 0.68, 1.24), badge);
      _stroke
        ..color = _alpha(palette.stroke, badge)
        ..strokeWidth = 2.55 * _icon * scale;
      _line(_path1, _outQuart(_seg(t, 0.58, 1.02)), scale, lift);
      _line(_path2, _outQuart(_seg(t, 0.64, 1.08)), scale, lift);
    }
    _wordmark(
      _cy + _r * 1.24 + _word * 0.92,
      _outCubic(_seg(t, 0.78, 1.16)),
      _lerp(10, 0, _outCubic(_seg(t, 0.78, 1.18))),
      _outBack(_seg(t, 0.98, 1.28)),
      math.sin(_seg(t, 1.0, 1.52) * math.pi),
    );
    _grain();
  }

  // Fixed film grain, as two sparse point sets (light and dark specks).
  static final _specks = List.generate(2, (seed) {
    final rng = math.Random(0xB4EE2E + seed);
    return Float32List.fromList([
      for (var i = 0; i < 1800 * 2; i++) rng.nextDouble() * 480,
    ]);
  });

  void _grain() {
    _c.save();
    _c.clipRect(Rect.fromLTWH(0, 0, _w, _h));
    final a = palette.dark ? 0.035 : 0.025;
    for (var x = 0.0; x < _w; x += 480) {
      for (var y = 0.0; y < _h; y += 480) {
        _c.save();
        _c.translate(x, y);
        for (final (i, color) in const [(0, Colors.white), (1, Colors.black)]) {
          _c.drawRawPoints(
            ui.PointMode.points,
            _specks[i],
            Paint()
              ..color = _alpha(color, a)
              ..strokeWidth = 1,
          );
        }
        _c.restore();
      }
    }
    _c.restore();
  }

  void _halo(double mix, double width, VoidCallback draw) {
    if (mix >= 0.85) return;
    _stroke
      ..color = _accent((1 - mix) * 0.28)
      ..strokeWidth = width + 4.5;
    draw();
  }

  /// Draws [points] up to [end] in logo space, blended from [origin].
  void _line(
    List<Offset> points,
    double end,
    double scale,
    double lift, [
    double blend = 1,
    Offset Function(double u)? origin,
  ]) {
    if (end <= 0.001) return;
    final n = points.length - 1;
    final last = end.clamp(0.0, 1.0) * n;
    final path = Path();
    for (var i = 0; i <= last.ceil(); i++) {
      final at = math.min(i.toDouble(), last);
      final low = at.floor();
      final s = low >= n
          ? points[n]
          : Offset.lerp(points[low], points[low + 1], at - low)!;
      final target =
          Offset(_cx, _cy + lift) + (s - const Offset(24, 24)) * (_icon * scale);
      final p = origin == null
          ? target
          : Offset.lerp(origin(at / n), target, blend)!;
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    _c.drawPath(path, _stroke);
  }

  void _ribbon(
    double tail,
    double head,
    int steps,
    Color color,
    double width,
    Offset Function(double u) at,
  ) {
    if (head <= tail) return;
    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final p = at(_lerp(tail, head, i / steps));
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    _stroke
      ..color = color
      ..strokeWidth = width;
    _c.drawPath(path, _stroke);
  }

  void _glow(double x, double y, double r, Color color, double a) {
    if (a <= 0.004 || r <= 1) return;
    _c.drawCircle(
      Offset(x, y),
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(x, y),
          r,
          [_alpha(color, a), _alpha(color, a * 0.35), _alpha(color, 0)],
          const [0, 0.55, 1],
        ),
    );
  }

  void _badge(double cy, double r, double sheen, double a) {
    if (r <= 0.5 || a <= 0.01) return;
    final center = Offset(_cx, cy);
    _glow(_cx, cy + 5, r * 1.48, palette.accent, (palette.dark ? 0.24 : 0.18) * a);
    _c.drawCircle(
      center,
      r,
      Paint()
        ..shader = ui.Gradient.linear(
          center - Offset(r, r),
          center + Offset(r, r),
          [
            _alpha(const Color(0xFFCADBFA), a),
            _alpha(palette.disc, a),
            _alpha(const Color(0xFF9FB9E3), a),
          ],
          const [0, 0.55, 1],
        ),
    );
    _c.drawCircle(
      center,
      r - 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..color = _alpha(Colors.white, (palette.dark ? 0.42 : 0.85) * a),
    );
    if (sheen <= 0 || sheen >= 1) return;
    final bounds = Rect.fromCircle(center: center, radius: r);
    final x = _lerp(_cx - r * 2.2, _cx + r * 2.2, sheen);
    _c.save();
    _c.clipPath(Path()..addOval(bounds));
    _c.drawRect(
      bounds,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(x - r * 0.7, cy - r),
          Offset(x + r * 0.7, cy + r),
          [
            const Color(0x00FFFFFF),
            _alpha(Colors.white, 0.42 * a),
            const Color(0x00FFFFFF),
          ],
          const [0, 0.5, 1],
        ),
    );
    _c.restore();
  }

  late final _text = TextPainter(textDirection: TextDirection.ltr);

  void _wordmark(double y, double a, double slide, double dot, double glow) {
    if (a <= 0.005) return;
    _text
      ..text = TextSpan(
        text: 'breeze',
        style: TextStyle(
          color: _alpha(palette.ink, a),
          fontSize: _word,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.045 * _word,
        ),
      )
      ..layout();
    final dotR = _word * 0.095, gap = _word * 0.14;
    final x = _cx - (_text.width + gap + dotR * 2) / 2;
    _text.paint(_c, Offset(x, y + slide - _text.height / 2));
    if (dot <= 0.01) return;
    final at = Offset(x + _text.width + gap + dotR * 0.5, y + slide + _word * 0.24);
    if (glow > 0.01) {
      _glow(at.dx, at.dy, dotR * 5.2, palette.dot, a * glow * 0.65);
    }
    _c.drawCircle(at, dotR * dot, Paint()..color = _alpha(palette.dot, a));
  }

  static Offset _cubic(
    double x0, double y0, double x1, double y1,
    double x2, double y2, double x3, double y3, double t,
  ) {
    final u = 1 - t;
    double at(double a, double b, double c, double d) =>
        u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;
    return Offset(at(x0, x1, x2, x3), at(y0, y1, y2, y3));
  }

  static Color _alpha(Color c, double a) => c.withValues(alpha: a.clamp(0.0, 1.0));
  static double _lerp(double a, double b, double t) => a + (b - a) * t;
  static double _seg(double t, double a, double b) =>
      ((t - a) / (b - a)).clamp(0.0, 1.0);
  static double _outCubic(double t) => 1 - math.pow(1 - t, 3).toDouble();
  static double _outQuart(double t) => 1 - math.pow(1 - t, 4).toDouble();
  static double _inOutCubic(double t) =>
      t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3) / 2;
  static double _outBack(double t) {
    final u = t - 1;
    return 1 + 2.70158 * u * u * u + 1.70158 * u * u;
  }
}
