import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Seconds. The sound that goes with it keeps to the same ones.
abstract final class LookTimes {
  static const start = 2.25, shout = 2.85, dark = 3.65, black = 3.95;
  static const slash = 5.15, parted = slash + .92, wake = 7.40;
  static const swell = 10.35, hush = 11.89, burst = 12.11, end = burst + 2.05;
}

const _shout = LookTimes.shout, _dark = LookTimes.dark;
const _black = LookTimes.black, _slash = LookTimes.slash;
const _parted = LookTimes.parted, _wake = LookTimes.wake;
const _swell = LookTimes.swell, _hush = LookTimes.hush;
const _burst = LookTimes.burst;

/// When something strikes, how long it is and how thick. Where is new each time.
const _beats = [
  (7.57, 0.19, 4.0),
  (7.85, 0.29, 3.6),
  (8.25, 0.31, 2.8),
  (8.47, 0.21, 2.9),
  (8.89, 0.22, 3.6),
  (9.13, 0.23, 3.7),
  (9.41, 0.22, 3.2),
  (9.63, 0.35, 4.7),
  (9.85, 0.20, 3.5),
  (10.05, 0.22, 3.5),
  (10.22, 0.27, 2.8),
];

/// Cards that cannot hold it as long as the others.
const _early = [11.23, 11.51, 11.71];

typedef _Spot = (double, double, double, double, double, double);
typedef _Crack = (List<Offset>, double, double, double);

/// Its lines by thickness, and how bright it is.
typedef _Bolt = (Map<int, Path>, double);

double _hash(int n) {
  n = (n ^ 0x3D4D51CB) & 0x7fffffff;
  n = (n * 48271 + 11) & 0x7fffffff;
  n ^= n >> 13;
  n = (n * 69621 + 7) & 0x7fffffff;
  return (n ^ (n >> 11)) % 100003 / 100003;
}

double _in(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _after(double t, double at, double rest) =>
    t < at ? 0 : exp(-(t - at) / rest);

/// How much light there is: a dip, a weak return, then nothing until the blade.
double _light(double t) {
  if (t < _dark) return 1;
  final d = t - _dark;
  if (d < .13) return ui.lerpDouble(1, .22, _in(d, 0, .04))!;
  if (d < .25) return ui.lerpDouble(.22, .66, _in(d, .13, .17))!;
  if (t < _slash) return .66 * (1 - _in(d, .25, .29));
  return 1;
}

double _back(double p) {
  final q = p - 1;
  return 1 + 2.4 * q * q * q + 1.4 * q * q;
}

Path _poly(List<double> p) {
  final path = Path()..moveTo(p[0], p[1]);
  for (var i = 2; i < p.length; i += 2) {
    path.lineTo(p[i], p[i + 1]);
  }
  return path..close();
}

/// Changes the look of the cards with some noise. [t] is one of [LookTimes].
class LookScene {
  /// The screen before; without the cards that part; and after, without and
  /// with its cards. The last three come while all is dark.
  final ui.Image from;
  ui.Image? holed, bare, to;

  /// The cards alone, not covered by anything, before and after.
  final ui.Image old;
  ui.Image? fresh;

  /// Where the left upper corner of [old] and [fresh] lies on the screen.
  final Offset origin;
  final double ratio;
  final Size size;
  final List<Rect> cards;
  final Color page;

  /// The drawn sign: per piece its width, height, turn and outlines.
  final List<
    ({double wide, double high, double turn, List<List<double>> lines})
  >
  sign;

  /// Less work for a slow device.
  bool lite;
  final Random _random;

  LookScene({
    required this.from,
    required this.old,
    required this.origin,
    required this.ratio,
    required this.size,
    required this.cards,
    required this.page,
    this.sign = const [],
    this.lite = false,
    int? seed,
  }) : _random = Random(seed);

  static const red = Color(0xFFFF2B3F);

  bool get _bright => page.computeLuminance() > .4;

  late final List<_Spot> _spots = _scatter();
  List<_Spot> _scatter() {
    final out = <_Spot>[];
    for (final (at, long, wide) in _beats) {
      // As far from the last few as a handful of tries gets.
      var best = Offset.zero, far = -1.0;
      for (var i = 0; i < 8; i++) {
        final p = Offset(
          .12 + .76 * _random.nextDouble(),
          .10 + .80 * _random.nextDouble(),
        );
        final near = out.reversed
            .take(4)
            .fold(9.0, (v, s) => min(v, (Offset(s.$2, s.$3) - p).distance));
        if (near > far) (best, far) = (p, near);
      }
      out.add((
        at,
        best.dx,
        best.dy,
        _random.nextDouble() * 2 * pi,
        long,
        wide,
      ));
    }
    return out;
  }

  late final List<double> _strikes = [for (final s in _beats) s.$1, _burst];
  late final int _turn = _random.nextInt(1 << 20);

  /// Cards that go before the rest, and when: three that are far apart.
  late final Map<int, double> _first = () {
    final whole = [
      for (final i in Iterable<int>.generate(cards.length))
        if (!halved.contains(i) &&
            (Offset.zero & size).contains(cards[i].center))
          i,
    ]..shuffle(_random);
    return {
      if (whole.length > 3)
        for (final (n, at) in _early.indexed) whole[n]: at,
    };
  }();

  double _mad(double t) => t < _wake ? 0 : .70 + .75 * _in(t, _wake, _hush);

  /// All looks well, for a moment.
  double _calm(double t) =>
      _in(t, _slash + .20, _slash + (_bright ? .60 : .42)) *
      (1 - _in(t, _wake, _wake + .10));

  void paint(Canvas c, double t) {
    final s = size;
    final all = Offset.zero & s;
    c.save();
    c.clipRect(all);
    c.drawRect(all, Paint()..color = const Color(0xFF000000));
    final shake =
        13 * _after(t, _shout, .09) +
        9 * _after(t, _dark, .10) +
        15 * _after(t, _slash, .10) +
        12 * _after(t, _wake, .12) +
        (t < _hush ? 7 * _mad(t) : 0) +
        _strikes.fold(
          0.0,
          (v, at) =>
              v +
              (at == _burst
                  ? 26 * _after(t, at, .22)
                  : 11 * _after(t, at, .10)),
        );
    final beat = (t * 40).floor();
    final jolt = Offset(
      shake * (2 * _hash(beat) - 1),
      shake * (2 * _hash(beat + 991) - 1),
    );

    if (t >= _burst) _new(c, s, t);
    if (t < _burst) {
      c.translate(jolt.dx, jolt.dy);
      if (t > _slash) {
        // The whole picture lurches, leans and is pushed at the viewer.
        final mad = _mad(t), lurch = _hash((t * 6).floor() * 13 + 5);
        c.translate(s.width / 2, s.height / 2);
        c.rotate(mad * (.04 * sin(t * 13) + .09 * (lurch - .5)));
        c.scale(
          1 +
              mad * (.06 + .06 * sin(t * 9.4) + .08 * lurch) -
              .16 * Curves.easeOut.transform(_in(t, _hush, _burst)),
        );
        c.translate(-s.width / 2, -s.height / 2);
      }
      // Everything stops and is drawn in, just before it goes.
      final still = min(t, _hush);
      final part = t > _hush
          ? 18 * Curves.easeOut.transform(_in(t, _hush, _hush + .07))
          : 0.0;
      if (part == 0) {
        _all(c, s, still, t);
      } else {
        // Now it knows: the cut opens, and light comes through.
        final d = _along(s), n = Offset(-d.dy, d.dx);
        for (final k in [-1.0, 1.0]) {
          c.save();
          c.translate(n.dx * k * part, n.dy * k * part);
          c.clipPath(_half(s, k));
          _all(c, s, still, t);
          c.restore();
        }
      }
      _ignite(c, s, t, part);
    } else {
      _blast(c, s, t);
    }
    c.restore();
    if (t >= _dark && t < _burst + .5 && !(t > _hush && t < _burst)) {
      c.save();
      c.clipRect(all);
      _bolts(c, s, t);
      c.restore();
    }
  }

  Path _half(Size s, double k, [double pad = 0]) {
    final mid = s.center(Offset.zero),
        dir = _along(s),
        side = Offset(-dir.dy, dir.dx),
        far = s.longestSide * 2;
    final a = mid + dir * far - side * (k * pad),
        b = mid - dir * far - side * (k * pad),
        out = side * (k * far);
    return Path()..addPolygon([a, b, b + out, a + out], true);
  }

  /// More than nought above the cut, less below it.
  double _above(Size s, Offset p) {
    final dir = _along(s), v = p - s.center(Offset.zero);
    return v.dx * -dir.dy + v.dy * dir.dx;
  }

  void _all(Canvas c, Size s, double still, double t) {
    _world(c, s, still);
    if (still >= _parted) _sliced(c, s, still - _parted, _calm(still));
    if (t > _swell) _swollen(c, s, t);
    _drawCracks(c, s, t);
  }

  // The cut: a line through the middle, from the upper right to the lower left.
  Offset _along(Size s) =>
      s.width < s.height ? const Offset(-.60, .80) : const Offset(-.90, .436);

  /// The cards that lie across the cut, each side at least a tenth of the card.
  late final List<int> halved = [
    for (final (i, r) in cards.indexed)
      if (_share(r) case final v when v > .1 && v < .9) i,
  ];
  double _share(Rect r) {
    final s = size;
    var n = 0;
    for (var y = 0; y < 12; y++) {
      for (var x = 0; x < 12; x++) {
        if (_above(
              s,
              Offset(
                r.left + r.width * (x + .5) / 12,
                r.top + r.height * (y + .5) / 12,
              ),
            ) >
            0)
          n++;
      }
    }
    return n / 144;
  }

  void _sliced(Canvas c, Size s, double age, double calm) {
    final dir = _along(s), mid = s.center(Offset.zero), far = s.longestSide;
    for (final (n, i) in halved.indexed) {
      final r = cards[i], own = age - min(.09, .5 / halved.length) * n;
      if (own > 1.7) continue;
      for (final k in [1.0, -1.0]) {
        // A clean cut holds for a moment, slips, and lets go.
        final slip = 20 * Curves.easeInOut.transform(_in(own, .02, .38)),
            drop = max(0.0, own - .34 - (k > 0 ? .10 : 0) - .06 * _hash(i * 9));
        c.save();
        c.translate(
          -dir.dx * k * slip - dir.dy * k * (slip * .35) + k * -46 * drop,
          -dir.dy * k * slip +
              dir.dx * k * (slip * .35) +
              max(1000, s.height * 1.1) * drop * drop -
              60 * drop,
        );
        c.translate(r.center.dx, r.center.dy);
        c.rotate(
          -k * (.9 * drop + 1.4 * drop * drop) * (.6 + .6 * _hash(i * 5)),
        );
        c.translate(-r.center.dx, -r.center.dy);
        c.clipPath(_half(s, k));
        c.clipRRect(RRect.fromRectAndRadius(r, const Radius.circular(14)));
        final lit = ui.lerpDouble(
          .55 + .45 * exp(-max(0, own) * 1.6),
          1,
          calm,
        )!;
        c.drawImageRect(
          old,
          _texture(r),
          r,
          Paint()
            ..filterQuality = FilterQuality.medium
            ..colorFilter = ColorFilter.matrix([
              lit,
              0,
              0,
              0,
              0,
              0,
              lit * (.74 + .26 * calm),
              0,
              0,
              0,
              0,
              0,
              lit * (.76 + .24 * calm),
              0,
              0,
              0,
              0,
              0,
              1,
              0,
            ]),
        );
        final hot = own <= 0 ? 0.0 : .55 * _in(own, 0, .10);
        if (hot > 0) {
          c.drawLine(
            mid - dir * far,
            mid + dir * far,
            _soft(mid, dir, 14 * hot, 6, red.withValues(alpha: .8 * hot)),
          );
          c.drawLine(
            mid - dir * far,
            mid + dir * far,
            Paint()
              ..strokeWidth = 3
              ..color = Color.lerp(
                red,
                const Color(0xFFFFEFE2),
                .9,
              )!.withValues(alpha: hot / .55),
          );
        }
        c.restore();
      }
    }
  }

  // Where the cracks run, when each starts, how long it takes, how wide it is.
  late final List<_Crack> _cracks = _crackAll(size);
  List<_Crack> _crackAll(Size s) {
    var seed = 77001 + _turn;
    double next() => _hash(seed++ * 7);
    final mid = s.center(Offset.zero),
        dir = _along(s),
        side = Offset(-dir.dy, dir.dx),
        all = <_Crack>[];
    final main = [
      for (var i = 0; i <= 34; i++)
        mid +
            dir * ((i / 34 - .5) * s.longestSide * 1.2) +
            side * (9 * (next() - .5)),
    ];
    all.add((main, _wake - .34, .20, 2.4));
    final known = [...main];
    void run(
      Offset from,
      double turn,
      double long,
      double born,
      double wide,
      int depth,
    ) {
      final pts = [from];
      var a = turn, left = long;
      while (left > 0) {
        final step = 24 + 34 * next();
        a += (next() - .5) * .42;
        pts.add(pts.last + Offset(cos(a), sin(a)) * step);
        left -= step;
        if (depth > 0 && next() < .30)
          run(
            pts.last,
            a + (next() < .5 ? -1 : 1) * (.6 + .7 * next()),
            left * .7,
            born + .10 + .12 * next(),
            wide * .7,
            depth - 1,
          );
      }
      known.addAll(pts);
      all.add((pts, born, .16 + long / 1500, wide));
    }

    for (final (n, (at, x, y, _, _, _)) in _spots.indexed) {
      // Only where they stay apart: the others hit glass that is broken already.
      if (!const [0, 1, 2, 4, 6, 9].contains(n)) continue;
      final o = Offset(x * s.width, y * s.height);
      // From the nearest crack to where the lightning hit, and out from there in a star.
      final near = known.reduce(
            (p, q) => (p - o).distance < (q - o).distance ? p : q,
          ),
          v = o - near;
      if (v.distance > 20)
        run(near, atan2(v.dy, v.dx), v.distance * .95, at, 1.9, 1);
      final first = next() * 6.28;
      const rays = 5;
      for (var k = 0; k < rays; k++) {
        run(
          o,
          first + (k + .5 * next()) * 6.28 / rays,
          90 + 150 * next(),
          at + .03,
          k.isEven ? 2.6 : 1.4,
          k % 3 == 0 ? 1 : 0,
        );
      }
      // Broken rings around the blow, as in glass.
      for (final (ring, wide) in const [(26.0, 1.4)]) {
        final at2 = [
          for (var k = 0; k <= rays; k++)
            o +
                Offset(
                      cos(first + (k % rays + .25) * 6.28 / rays),
                      sin(first + (k % rays + .25) * 6.28 / rays),
                    ) *
                    (ring *
                        (.85 +
                            .3 * _hash((o.dx * 7 + ring).toInt() + k % rays))),
        ];
        for (var k = 0; k < rays; k++) {
          if (next() < ring / 130) continue;
          all.add(([at2[k], at2[k + 1]], at + .04 + ring / 700, .06, wide));
        }
      }
    }
    for (var k = 0; k < 6; k++) {
      final p = known[(next() * known.length).floor()];
      run(
        p,
        next() * 6.28,
        50 + 90 * next(),
        _swell + (_hush - _swell - .2) * k / 6,
        1.4,
        0,
      );
    }
    return all;
  }

  void _drawCracks(Canvas c, Size s, double t) {
    final heat = Curves.easeIn.transform(_in(t, _swell, _hush)),
        dim = 1 - .8 * _calm(t);
    final thin = Path(), thick = Path();
    for (final (pts, born, takes, wide) in _cracks) {
      final p = _in(t, born, born + takes) * (pts.length - 1);
      if (p <= 0) continue;
      final path = wide > 1.75 ? thick : thin;
      path.moveTo(pts[0].dx, pts[0].dy);
      for (var i = 1; i < pts.length && i - 1 < p; i++) {
        final q = Offset.lerp(pts[i - 1], pts[i], min(1, p - i + 1))!;
        path.lineTo(q.dx, q.dy);
      }
    }
    Paint line(Color k, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.bevel
      ..strokeWidth = w
      ..color = k;
    const widths = [1.5, 2.5];
    for (final (i, path) in [thin, thick].indexed) {
      c.drawPath(
        path,
        line(Colors.black.withValues(alpha: .92), widths[i] + 1.6),
      );
      // Glass: one side of the crack catches the light.
      c.drawPath(
        path.shift(const Offset(1.1, 1.1)),
        line(
          Color.lerp(
            const Color(0xFFFFC9CC),
            Colors.white,
            1 - dim,
          )!.withValues(alpha: .62),
          .9,
        ),
      );
    }
    if (heat <= .02) return;
    final glow = const Color(
      0xFFFF6A24,
    ).withValues(alpha: (lite ? .34 : .62) * heat);
    if (!lite) c.saveLayer(Offset.zero & s, _blurred(5));
    for (final (i, path) in [thin, thick].indexed) {
      c.drawPath(path, line(glow, widths[i] * 4));
    }
    if (!lite) c.restore();
    for (final (i, path) in [thin, thick].indexed) {
      c.drawPath(
        path,
        line(
          const Color(0xFFFFE3B0).withValues(alpha: heat),
          widths[i] * .9,
        ),
      );
    }
  }

  /// Paints a straight line through [at] along [dir] as a blur would leave it,
  /// without the work of one.
  static Paint _soft(
    Offset at,
    Offset dir,
    double wide,
    double blur,
    Color color,
  ) {
    final far = wide / 2 + blur * 2.6, side = Offset(-dir.dy, dir.dx) * far;
    // How much of the line is left at [d] from its middle.
    double left(double d) {
      double sum(double x) => 1 / (1 + exp(-1.702 * x / blur));
      return sum(d + wide / 2) - sum(d - wide / 2);
    }

    const n = 12;
    return Paint()
      ..strokeWidth = far * 2
      ..shader = ui.Gradient.linear(
        at - side,
        at + side,
        [
          for (var i = 0; i <= n; i++)
            color.withValues(
              alpha: i == 0 || i == n
                  ? 0
                  : color.a * left(far * (2 * i / n - 1)),
            ),
        ],
        [for (var i = 0; i <= n; i++) i / n],
      );
  }

  /// The old cut, that nobody saw, comes alight from top to bottom.
  void _ignite(Canvas c, Size s, double t, double part) {
    final p = Curves.easeIn.transform(_in(t, _hush - .30, _hush));
    if (p <= 0) return;
    final mid = s.center(Offset.zero),
        dir = _along(s),
        a = mid - dir * (s.longestSide * .62),
        b = Offset.lerp(a, mid + dir * (s.longestSide * .62), p)!;
    c.drawLine(
      a,
      b,
      Paint()
        ..strokeWidth = 16 + part * 2.4
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14)
        ..color = const Color(0xFFFF8A3A).withValues(alpha: .85),
    );
    c.drawLine(
      a,
      b,
      Paint()
        ..strokeWidth = 3 + part * 1.7
        ..color = const Color(0xFFFFE2B4),
    );
  }

  /// The old screen, bent and darkened, with the sign on top of it.
  void _world(Canvas c, Size s, double t) {
    final kick = _strikes.fold(
      0.0,
      (v, at) => v + (at == _burst ? 1.2 : .45) * _after(t, at, .16),
    );
    final night = t < _slash ? 0.0 : 1 - _calm(t), light = _light(t);
    // It strains and lets go, and strains harder.
    final strain = _mad(t) * (.60 + .75 * pow(sin((t - _slash) * 4.6), 2));
    final panic = t < _dark
        ? 0.0
        : (.16 * (1 - _calm(t)) +
                  .9 * _after(t, _dark, .13) +
                  .9 * _after(t, _slash, .14) +
                  strain +
                  kick)
              .clamp(0.0, 2.8);
    final hit = .30 * _after(t, _shout, .07);
    final bend = panic + hit, base = t >= _parted ? holed ?? from : from;
    final g = [
      ui.lerpDouble(1, _bright ? .50 : .84, night)! * light,
      ui.lerpDouble(1, _bright ? .15 : .32, night)! * light,
      ui.lerpDouble(1, _bright ? .19 : .42, night)! * light,
    ];
    // Pulled slowly into the _dark.
    final pull = 1 + .10 * Curves.easeIn.transform(_in(t, _dark, _black));
    c.save();
    c.translate(s.width / 2, s.height / 2);
    c.scale(t < _slash ? pull : 1);
    c.translate(-s.width / 2, -s.height / 2);
    if (t >= _black && t < _slash) {
      c.drawRect((Offset.zero & s).inflate(60), Paint()..color = Colors.black);
    } else if (bend < .004) {
      _picture(c, s, base, null);
    } else {
      final split = bend * 7;
      final shader = ui.ImageShader(
        base,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.identity().storage,
        filterQuality: FilterQuality.medium,
      );
      final meshes = _meshes(s, t, bend, [
        // Red, green and blue each a little apart.
        if (lite)
          Color.from(alpha: 1, red: g[0], green: g[1], blue: g[2])
        else ...[
          Color.from(alpha: 1, red: g[0], green: 0, blue: 0),
          Color.from(alpha: 1, red: 0, green: g[1], blue: 0),
          Color.from(alpha: 1, red: 0, green: 0, blue: g[2]),
        ],
      ]);
      c.drawRect(
        (Offset.zero & s).inflate(60),
        Paint()..color = Colors.black,
      );
      for (final (i, mesh) in meshes.indexed) {
        c.save();
        if (!lite) c.translate((i - 1) * split, (i - 1) * split * -.25);
        c.drawVertices(
          mesh,
          BlendMode.modulate,
          Paint()
            ..shader = shader
            ..blendMode = lite ? BlendMode.srcOver : BlendMode.plus,
        );
        c.restore();
        mesh.dispose();
      }
      shader.dispose();
    }
    c.restore();
    if (t >= _slash) _lights(c, s, t);
    if (t >= _shout && t < _black) _sign(c, s, t);
  }

  /// After the blade the screen is only seen where something lights it.
  void _lights(Canvas c, Size s, double t) {
    final all = (Offset.zero & s).inflate(90),
        dir = _along(s),
        mid = s.center(Offset.zero);
    c.saveLayer(all, Paint()..blendMode = BlendMode.modulate);
    final low =
        (_bright ? .62 : .82) * _calm(t) +
        (.10 * _in(t, _slash + .2, _slash + .4) * (1 - _calm(t))) +
        .40 * _in(t, _wake, _wake + .3) +
        .14 * _mad(t) +
        .16 * _in(t, _swell, _hush);
    c.drawRect(
      all,
      Paint()
        ..color = Color.from(
          alpha: 1,
          red: low.clamp(0, 1),
          green: low.clamp(0, 1),
          blue: low.clamp(0, 1),
        ),
    );
    void glow(Offset at, double wide, double force) {
      if (force < .01) return;
      c.drawCircle(
        at,
        wide,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(
            at,
            wide,
            [
              Colors.white.withValues(alpha: min(1, force)),
              Colors.white.withValues(alpha: 0),
            ],
            [.12, 1],
          ),
      );
    }

    final blade = _after(t, _slash, .20);
    if (blade > .01) {
      c.drawLine(
        mid - dir * s.longestSide,
        mid + dir * s.longestSide,
        _soft(mid, dir, 95, 38, Colors.white.withValues(alpha: .85 * blade))
          ..blendMode = BlendMode.plus,
      );
    }
    for (final (at, x, y, _, _, _) in _spots) {
      glow(
        Offset(x * s.width, y * s.height),
        s.shortestSide * .52,
        1.1 * _after(t, at, .13),
      );
    }
    c.restore();
  }

  void _picture(Canvas c, Size s, ui.Image img, Paint? p) => c.drawImageRect(
    img,
    Rect.fromLTWH(0, 0, img.width + 0.0, img.height + 0.0),
    Offset.zero & s,
    p ?? (Paint()..filterQuality = FilterQuality.medium),
  );

  /// The bent screen, once in each of [tints].
  List<ui.Vertices> _meshes(Size s, double t, double a, List<Color> tints) {
    final cols = (s.width / 30).ceil(),
        rows = (s.height / (lite ? 14 : 8)).ceil(),
        beat = (t * 15).floor(),
        mid = s.center(Offset.zero);
    final now = [
      for (final p in _spots)
        if (t > p.$1 && t - p.$1 <= .5) p,
    ];
    final rings = [
      for (final at in const [_shout, _dark, _slash])
        if (t > at && t - at <= .8) (t - at, at == _shout ? 9 : 24),
    ];
    final at = Float32List((cols + 1) * (rows + 1) * 2),
        tex = Float32List(at.length);
    var n = 0;
    for (var j = 0; j <= rows; j++) {
      final y = s.height * j / rows;
      final band = (y / 34).floor(), torn = _hash(band * 7 + beat * 131);
      final tear = torn > .80 ? (torn - .90) * 330 * a : 0.0;
      // Now and then the lower part slips aside, like a picture that loses its hold.
      final slip =
          _mad(t) > 0 &&
              _hash(beat * 17 + 1) > .72 &&
              y > s.height * _hash(beat * 23 + 9)
          ? 70 * (_hash(beat * 41) - .5) * _mad(t)
          : 0.0;
      final wave = a * (9 * sin(y * .017 + t * 8) + 5 * sin(y * .061 - t * 21));
      for (var i = 0; i <= cols; i++) {
        final x = s.width * i / cols;
        var dx = wave + tear + slip, dy = a * 7 * sin(x * .024 + t * 11);
        // A swelling in the middle, and a ring that runs outwards from each strike.
        final v = Offset(x, y) - mid, d = max(1.0, v.distance);
        final _swell =
            a *
            30 *
            exp(-pow(d / (s.shortestSide * .55), 2)) *
            sin(min(pi, d / s.shortestSide * pi));
        dx += v.dx / d * _swell;
        dy += v.dy / d * _swell;
        for (final (at, px, py, turn, _, _) in now) {
          // Each strike twists the place it hits.
          final age = t - at;
          final o = Offset(x - px * s.width, y - py * s.height),
              near =
                  exp(-o.distanceSquared / 9800) *
                  exp(-age * 7) *
                  sin(min(1, age * 22) * pi / 2);
          if (near < .01) continue;
          final spin = (turn > pi ? 1.5 : -1.5) * near, big = 1 + .5 * near;
          dx += (o.dx * cos(spin) - o.dy * sin(spin)) * big - o.dx;
          dy += (o.dx * sin(spin) + o.dy * cos(spin)) * big - o.dy;
        }
        for (final (age, force) in rings) {
          final ring =
              force * exp(-pow((d - age * 1500) / 70, 2)) * exp(-age * 2.4);
          dx += v.dx / d * ring;
          dy += v.dy / d * ring;
        }
        at[n] = x + dx;
        tex[n++] = x / s.width * from.width;
        at[n] = y + dy;
        tex[n++] = y / s.height * from.height;
      }
    }
    final idx = Uint16List(cols * rows * 6);
    n = 0;
    for (var j = 0; j < rows; j++) {
      for (var i = 0; i < cols; i++) {
        final p = j * (cols + 1) + i, q = p + cols + 1;
        for (final v in [p, p + 1, q, p + 1, q + 1, q]) {
          idx[n++] = v;
        }
      }
    }
    return [
      for (final tint in tints)
        ui.Vertices.raw(
          ui.VertexMode.triangles,
          at,
          textureCoordinates: tex,
          colors: Int32List(at.length ~/ 2)
            ..fillRange(0, at.length ~/ 2, tint.toARGB32()),
          indices: idx,
        ),
    ];
  }

  void _sign(Canvas c, Size s, double t) {
    if (sign.isEmpty) return;
    final mid = s.center(Offset.zero), night = t >= _dark;
    final p = _in(t, _shout, _shout + .09);
    final fade = t < _dark
        ? 1.0
        : (t < _dark + .13 ? .45 : 1 - _in(t, _dark + .25, _dark + .29))
              .toDouble();
    if (fade <= 0) return;
    final tick = (t * 24).floor();
    if (!night) _rush(c, s, t, tick, p);
    final wide = sign.fold(0.0, (v, l) => v + l.wide) + .07 * (sign.length - 1);
    final unit = min(
          s.width * (s.width > s.height ? .60 : .83) / wide,
          s.height * .30 / 1.0,
        ),
        high = min(unit * 2.05, s.height * .5);
    final jitter = night ? 2.6 : 1.5;
    c.save();
    c.translate(
      mid.dx + jitter * (2 * _hash(tick + 5) - 1),
      mid.dy + jitter * (2 * _hash(tick + 77) - 1),
    );
    // Slams in from close up, then keeps creeping towards the viewer.
    final scale =
        ui.lerpDouble(2.6, 1, Curves.easeInCubic.transform(p))! *
        (1 + .07 * _in(t, _shout + .09, _dark)) *
        (1 + .05 * _after(t, _shout + .09, .05));
    c.scale(scale);
    c.rotate(-.045);
    c.translate(-wide * unit / 2, 0);
    final word = Path();
    var x = 0.0;
    for (var i = 0; i < sign.length; i++) {
      final (wide: w, high: tall, :turn, lines: parts) = sign[i];
      final h = high * tall;
      final m = Matrix4.identity()
        ..translateByDouble(x + w * unit / 2, 0, 0, 1)
        ..rotateZ(turn)
        ..multiply(Matrix4.skewX(-.10))
        ..scaleByDouble(unit, h, 1, 1)
        ..translateByDouble(-w / 2, -.5, 0, 1);
      final letter = Path()..fillType = PathFillType.evenOdd;
      for (final q in parts) {
        letter.addPath(_poly(q), Offset.zero);
      }
      word.addPath(letter.transform(m.storage), Offset.zero);
      x += (w + .07) * unit;
    }
    word.fillType = PathFillType.evenOdd;
    final see = min(1.0, p * 2) * fade;
    Paint edge(Color k, double w) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.miter
      ..strokeWidth = w
      ..color = k.withValues(alpha: see);
    final ember = night ? const Color(0xFFFF3A4C) : Colors.white;
    if (night) {
      c.drawPath(
        word,
        Paint()
          ..color = red.withValues(alpha: .34 * see)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, unit * .30),
      );
    }
    c.drawPath(
      word.shift(Offset(unit * .09, unit * .11)),
      edge(
        night ? const Color(0xFF4A000A) : const Color(0xFFD3122A),
        unit * .20,
      ),
    );
    c.drawPath(
      word.shift(Offset(unit * .09, unit * .11)),
      Paint()
        ..color = (night ? const Color(0xFF4A000A) : const Color(0xFFD3122A))
            .withValues(alpha: see),
    );
    c.drawPath(word, edge(const Color(0xFF0B0709), unit * .20));
    c.drawPath(word, Paint()..color = ember.withValues(alpha: see));
    c.restore();
  }

  /// Speed lines that point at it.
  void _rush(Canvas c, Size s, double t, int tick, double p) {
    final mid = s.center(Offset.zero), far = s.longestSide;
    const n = 96;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final r = _hash(i * 17 + (tick ~/ 9) * 409),
          q = _hash(i * 31 + (tick ~/ 9) * 53 + 7);
      if (r < .28) continue;
      final a = (i + q * .8) / n * 2 * pi, w = .004 + .013 * r;
      final near = Offset(
        cos(a) * s.width * (.50 + .28 * q),
        sin(a) * (min(s.height, s.width * 1.5) * (.24 + .16 * q)),
      );
      path.addPolygon([
        mid + near,
        mid + Offset(cos(a - w), sin(a - w)) * far,
        mid + Offset(cos(a + w), sin(a + w)) * far,
      ], true);
    }
    c.drawRect(
      Offset.zero & s,
      Paint()..color = Colors.black.withValues(alpha: .30 * p),
    );
    c.drawPath(path, Paint()..color = Colors.white.withValues(alpha: .62 * p));
  }

  void _bolts(Canvas c, Size s, double t) {
    final sky = <_Bolt>[];
    final mid = s.center(Offset.zero),
        dir = _along(s),
        w = s.width,
        h = s.height;
    // The blade: a long thin spindle that crosses in a blink and thins out.
    final cut = t - _slash;
    if (cut >= 0 && cut < .34) {
      final far = s.longestSide * .72,
          head = Curves.easeOut.transform(_in(cut, 0, .07));
      final a = mid - dir * far, b = Offset.lerp(a, mid + dir * far, head)!;
      final thick = 11 * pow(1 - _in(cut, .05, .34), 1.6).toDouble(),
          n = Offset(-dir.dy, dir.dx) * thick,
          m = Offset.lerp(a, b, .6)!;
      final blade = Path()..addPolygon([a, m + n, b, m - n], true);
      c.drawPath(
        blade,
        Paint()
          ..color = red.withValues(alpha: .75)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
      );
      c.drawPath(blade, Paint()..color = Colors.white);
      for (var i = 0; i < 26; i++) {
        final r = _hash(i * 71),
            q = _hash(i * 37 + 3),
            along = Offset.lerp(a, b, .1 + .85 * r)!;
        final v =
            Offset(-dir.dy, dir.dx) * ((q - .5) * 900) +
            dir * (240 * r) +
            const Offset(0, -60);
        final z = along + v * cut + Offset(0, 700 * cut * cut),
            z2 =
                along +
                v * max(0, cut - .022) +
                Offset(0, 700 * pow(max(0, cut - .022), 2).toDouble());
        c.drawLine(
          z2,
          z,
          Paint()
            ..strokeWidth = 1.8 * (1 - cut / .34)
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xFFFFC9B8),
        );
      }
    }
    void strike(int seed, Offset a, Offset b, double width, double age) {
      if (age < 0 || age > .46) return;
      // Leaps out, then returns thinner in a new shape, as lightning does.
      final again = age > .15, shape = seed + (age * 12).floor() * 1009;
      final grow = again ? 1.0 : _in(age, 0, .05);
      final force = again
          ? .75 * (1 - _in(age, .19, .46))
          : (1 - .55 * _in(age, .08, .15));
      _bolt(
        sky,
        again ? shape : seed,
        a,
        b,
        width * (.35 + .65 * force),
        grow,
        force,
      );
    }

    for (final (i, (at, x, y, turn, long, wide)) in _spots.indexed) {
      final age = t - at;
      if (age < 0 || age > .5) continue;
      final o = Offset(x * w, y * h),
          v = Offset(cos(turn), sin(turn)) * (long * h / 2);
      strike(_turn + i * 31, o - v, o + v, wide, age);
      if (i.isOdd)
        strike(
          _turn + 500 + i * 17,
          o,
          o + Offset(-v.dy, v.dx) * .8,
          wide * .5,
          age - .05,
        );
    }
    // Small ones that spit at random spots between the strikes.
    if (t > _wake + .05 && t < _burst) {
      final beat = (t * 11).floor() + _turn;
      for (
        var k = 0;
        k <
            (lite
                ? 1
                : t > _swell
                ? 4
                : 2);
        k++
      ) {
        if (_hash(beat * 3 + k) < (t > _swell ? .15 : .40)) continue;
        final a = Offset(
              _hash(beat * 5 + k * 19) * w,
              _hash(beat * 7 + k * 23 + 4) * h,
            ),
            turn = _hash(beat * 11 + k) * 2 * pi;
        _bolt(
          sky,
          beat * 7 + k,
          a,
          a +
              Offset(cos(turn), sin(turn)) *
                  (h * (.05 + .06 * _hash(beat + k * 3))),
          1.5,
          1,
          .7,
          twigs: 2,
        );
      }
    }
    _flash(c, s, sky);
  }

  /// Adds one to [sky], to be drawn by [_flash].
  void _bolt(
    List<_Bolt> sky,
    int seed,
    Offset a,
    Offset b,
    double width,
    double grow,
    double force, {
    int twigs = 7,
  }) {
    final lines = <(Offset, Offset, double)>[];
    var r = seed * 7919 & 0xFFFFFFF;
    double next() => _hash(r++);
    void run(Offset a, Offset b, double w, int depth, double upto) {
      var pts = [a, b];
      var sway = (b - a).distance * .17;
      while ((pts[1] - pts[0]).distance > 13 && pts.length < 200) {
        final out = <Offset>[pts.first];
        for (var i = 1; i < pts.length; i++) {
          final v = pts[i] - pts[i - 1],
              n = Offset(-v.dy, v.dx) / max(1, v.distance);
          out
            ..add(
              Offset.lerp(pts[i - 1], pts[i], .36 + .28 * next())! +
                  n * (sway * (2 * next() - 1)),
            )
            ..add(pts[i]);
        }
        pts = out;
        sway *= .54;
      }
      final last = (pts.length * upto).ceil();
      for (var i = 1; i < last; i++) {
        lines.add((pts[i - 1], pts[i], w * (1 - .72 * i / pts.length)));
      }
      if (depth == 0) return;
      for (var k = 0; k < (depth == 2 ? twigs : 2); k++) {
        final i = (pts.length * (.08 + .78 * next())).floor(),
            turn = (next() < .5 ? -1 : 1) * (.42 + .6 * next());
        if (i >= last) continue;
        final v = (b - a) * ((1 - i / pts.length) * (.22 + .38 * next()));
        run(
          pts[i],
          pts[i] +
              Offset(
                v.dx * cos(turn) - v.dy * sin(turn),
                v.dx * sin(turn) + v.dy * cos(turn),
              ),
          w * .5 * (1 - .5 * i / pts.length),
          depth - 1,
          upto,
        );
      }
    }

    run(a, b, width, 2, grow);
    // Joined by thickness, so it is a few drawings and not hundreds.
    final by = <int, Path>{};
    for (final (a, b, w) in lines) {
      (by[(w * 2).ceil()] ??= Path())
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
    }
    sky.add((by, force));
  }

  static Paint _blurred(double blur) => Paint()
    ..imageFilter = ui.ImageFilter.blur(
      sigmaX: blur,
      sigmaY: blur,
      tileMode: TileMode.decal,
    );

  /// All that strikes now. A blur is the dearest thing here, so there are two
  /// for all of it, only as large as they must be.
  void _flash(Canvas c, Size s, List<_Bolt> sky) {
    if (sky.isEmpty) return;
    void pass(double wide, double blur, Color Function(double force) color) {
      if (blur > 0) {
        Rect? all;
        for (final (by, _) in sky) {
          for (final path in by.values) {
            all = all?.expandToInclude(path.getBounds()) ?? path.getBounds();
          }
        }
        final seen = (all ?? Rect.zero)
            .inflate(wide * 3 + blur * 3)
            .intersect((Offset.zero & s).inflate(blur * 3));
        if (seen.isEmpty) return;
        c.saveLayer(seen, _blurred(blur));
      }
      for (final (by, force) in sky) {
        final p = Paint()
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke
          ..color = color(force);
        by.forEach(
          (w, path) => c.drawPath(path, p..strokeWidth = w / 2 * wide),
        );
      }
      if (blur > 0) c.restore();
    }

    if (lite) {
      pass(4.5, 0, (f) => red.withValues(alpha: .22 * f));
      pass(2.6, 0, (f) => const Color(0xFFFF1F38).withValues(alpha: .40 * f));
    } else {
      pass(7, 16, (f) => red.withValues(alpha: .30 * f));
      pass(3.2, 4, (f) => const Color(0xFFFF1F38).withValues(alpha: .75 * f));
    }
    pass(
      1.7,
      0,
      (f) => const Color(0xFFFF4458).withValues(alpha: min(1, .3 + f)),
    );
    pass(
      .75,
      0,
      (f) => Color.lerp(
        red,
        Colors.white,
        .5 + .5 * f,
      )!.withValues(alpha: min(1, .2 + f)),
    );
  }

  Rect _texture(Rect r) {
    final p = r.shift(-origin);
    return Rect.fromLTRB(
      p.left * ratio,
      p.top * ratio,
      p.right * ratio,
      p.bottom * ratio,
    );
  }

  /// The old cards fill up from inside: they bulge, tremble and glow.
  void _swollen(Canvas c, Size s, double t) {
    final still = min(t, _hush),
        drawn = Curves.easeOut.transform(_in(t, _hush, _burst)),
        mid = s.center(Offset.zero);
    final some = (cards.length / (lite ? 3 : 8)).ceil();
    for (var pass = 0; pass < 2; pass++) {
      final sky = <_Bolt>[];
      for (final (i, r) in cards.indexed) {
        if (halved.contains(i)) continue;
        final gone = _first[i];
        // Those about to go are in front.
        if ((gone != null) != (pass == 1)) continue;
        if (gone != null && t >= gone) {
          _shards(
            c,
            s,
            r.inflate(r.width * .14),
            4,
            3,
            t - gone,
            r.center,
            .75,
            900 + i,
            old,
          );
          _fire(c, r.center, r.width * .9, t - gone, .8);
          continue;
        }
        final full = _in(still, _swell + .12 * _hash(i * 5), gone ?? _hush);
        // In breaths, each deeper than the last.
        final breath = .5 + .5 * sin(still * (11 + 5 * full) + i * 1.9);
        final b =
            (Curves.easeIn.transform(full) * (.80 + .35 * breath)) *
            (1 - .35 * drawn);
        final beat = (still * 34).floor(), tremble = 1.5 + 8 * full * full;
        final at =
            Offset.lerp(r.center, mid, .10 * drawn)! +
            Offset(
                  _hash(beat * 3 + i * 7) - .5,
                  _hash(beat * 5 + i * 11) - .5,
                ) *
                tremble;
        const nx = 12, ny = 8;
        final pos = Float32List((nx + 1) * (ny + 1) * 2),
            tex = Float32List(pos.length),
            colors = Int32List(pos.length ~/ 2);
        final src = _texture(r), see = _in(t, _swell, _swell + .16);
        var n = 0;
        for (var y = 0; y <= ny; y++) {
          for (var x = 0; x <= nx; x++) {
            final u = 2 * x / nx - 1, v = 2 * y / ny - 1;
            final lump =
                1 +
                .16 *
                    full *
                    sin(u * 5 + still * 17 + i) *
                    cos(v * 4 - still * 13);
            final big = 1 + .16 * b;
            pos[n] =
                at.dx +
                u * r.width / 2 * big * (1 + .24 * b * (1 - v * v) * lump);
            tex[n] =
                src.center.dx +
                src.width / 2 * u * (1 - .30 * b * (1 - u * u) * (1 - v * v));
            pos[n + 1] =
                at.dy +
                v * r.height / 2 * big * (1 + .42 * b * (1 - u * u) * lump);
            tex[n + 1] =
                src.center.dy +
                src.height / 2 * v * (1 - .30 * b * (1 - u * u) * (1 - v * v));
            final lit =
                (.50 + .45 * full + .20 * (1 - u * u) * (1 - v * v)) *
                (1 - .5 * drawn);
            colors[n ~/ 2] = Color.from(
              alpha: see,
              red: min(1, lit * 1.15),
              green: min(1, lit * .72),
              blue: min(1, lit * .72),
            ).toARGB32();
            n += 2;
          }
        }
        final idx = Uint16List(nx * ny * 6);
        n = 0;
        for (var y = 0; y < ny; y++) {
          for (var x = 0; x < nx; x++) {
            final p = y * (nx + 1) + x, q = p + nx + 1;
            for (final k in [p, p + 1, q, p + 1, q + 1, q]) {
              idx[n++] = k;
            }
          }
        }
        c.drawVertices(
          ui.Vertices.raw(
            ui.VertexMode.triangles,
            pos,
            textureCoordinates: tex,
            colors: colors,
            indices: idx,
          ),
          BlendMode.modulate,
          Paint()
            ..shader = ui.ImageShader(
              old,
              TileMode.clamp,
              TileMode.clamp,
              Matrix4.identity().storage,
              filterQuality: FilterQuality.medium,
            ),
        );
        final heat = (full * full * (.55 + .45 * breath) + .5 * drawn) * see;
        final wide = r.width * (.34 + .34 * full);
        c.drawCircle(
          at,
          wide,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(
              at,
              wide,
              [
                const Color(0xFFFFE2B8).withValues(alpha: min(1, .85 * heat)),
                const Color(0xFFFF5A2A).withValues(alpha: min(1, .55 * heat)),
                const Color(0x00FF2010),
              ],
              [0, .4, 1],
            ),
        );
        // Cracks of light where it is about to give.
        if (full > .45 && t < _hush && i % some == 0) {
          final turn = _hash(beat ~/ 3 * 7 + i) * 2 * pi;
          _bolt(
            sky,
            beat ~/ 3 * 13 + i,
            at,
            at + Offset(cos(turn) * r.width * .62, sin(turn) * r.height * .72),
            1.2 + 1.6 * full,
            1,
            full,
            twigs: 3,
          );
        }
      }
      _flash(c, s, sky);
    }
  }

  /// Pieces of the old screen, thrown outwards and at the viewer.
  void _shards(
    Canvas c,
    Size s,
    Rect r,
    int nx,
    int ny,
    double age,
    Offset heart,
    double force,
    int seed,
    ui.Image image, {
    bool whole = false,
  }) {
    if (age > 1.3) return;
    final src = whole
            ? Offset.zero & Size(image.width + 0.0, image.height + 0.0)
            : _texture(r),
        pos = Float32List(nx * ny * 12),
        tex = Float32List(nx * ny * 12),
        colors = Int32List(nx * ny * 6);
    // The corners of the pieces, off their grid.
    Offset corner(int x, int y) => Offset(
      (x +
              (x == 0 || x == nx
                  ? 0
                  : .7 * (_hash(seed + x * 31 + y * 57) - .5))) /
          nx,
      (y +
              (y == 0 || y == ny
                  ? 0
                  : .7 * (_hash(seed + x * 43 + y * 91 + 5) - .5))) /
          ny,
    );
    var n = 0, m = 0;
    final slow = 1 - exp(-age * 3.2);
    for (var y = 0; y < ny; y++) {
      for (var x = 0; x < nx; x++) {
        final a = corner(x, y),
            b = corner(x + 1, y),
            d = corner(x, y + 1),
            e = corner(x + 1, y + 1);
        for (final (k, tri) in [
          [a, b, d],
          [b, e, d],
        ].indexed) {
          final id = seed + (y * nx + x) * 2 + k,
              q = _hash(id * 13),
              z = _hash(id * 29 + 3);
          final o = (tri[0] + tri[1] + tri[2]) / 3,
              at = r.topLeft + Offset(o.dx * r.width, o.dy * r.height),
              v = at - heart,
              far = max(24.0, v.distance);
          final throwing = (260 + 620 * q) * force;
          final now =
              at +
              v / far * (throwing * slow) +
              v * (.55 * slow * force) +
              Offset(60 * (z - .5) * slow, 620 * age * age * (.5 + z));
          final spin = (q - .5) * 15 * age,
              size = 1 + 1.5 * z * slow * force,
              tilt = cos(age * (4 + 9 * z));
          final fade = 1 - _in(age, .45 + .5 * q, .75 + .55 * q),
              hot = exp(-age * 5);
          // Pieces of a light page burn, or they would be a white flash.
          final (g, b) = whole && _bright ? (.44, .22) : (.62, .60);
          final color = Color.from(
            alpha: fade,
            red: whole && _bright ? .86 : 1,
            green: min(1, g + (whole && _bright ? .16 : .38) * hot),
            blue: min(1, b + (whole && _bright ? .10 : .40) * hot),
          ).toARGB32();
          for (final p in tri) {
            final w = Offset(
              (p.dx - o.dx) * r.width * size,
              (p.dy - o.dy) * r.height * size * (.25 + .75 * tilt.abs()),
            );
            pos[n] = now.dx + w.dx * cos(spin) - w.dy * sin(spin);
            tex[n++] = src.left + p.dx * src.width;
            pos[n] = now.dy + w.dx * sin(spin) + w.dy * cos(spin);
            tex[n++] = src.top + p.dy * src.height;
            colors[m++] = color;
          }
        }
      }
    }
    c.drawVertices(
      ui.Vertices.raw(
        ui.VertexMode.triangles,
        pos,
        textureCoordinates: tex,
        colors: colors,
      ),
      BlendMode.modulate,
      Paint()
        ..shader = ui.ImageShader(
          image,
          TileMode.clamp,
          TileMode.clamp,
          Matrix4.identity().storage,
          filterQuality: FilterQuality.medium,
        ),
    );
  }

  void _fire(
    Canvas c,
    Offset at,
    double wide,
    double age,
    double force, {
    bool ring = true,
  }) {
    if (age > .7) return;
    final r = wide * (.35 + .9 * (1 - exp(-age * 9))),
        f = force * exp(-age * 6.5);
    c.drawCircle(
      at,
      r,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(
          at,
          r,
          [
            const Color(0xFFFFF3DC).withValues(alpha: min(1, f)),
            const Color(0xFFFF8A3A).withValues(alpha: min(1, .8 * f)),
            const Color(0xFFFF2B1F).withValues(alpha: min(1, .45 * f)),
            const Color(0x00FF1010),
          ],
          [0, .32, .66, 1],
        ),
    );
    if (ring)
      c.drawCircle(
        at,
        wide * 2.1 * (1 - exp(-age * 5)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 26 * exp(-age * 6) + .5
          ..color = const Color(
            0xFFFFD9C0,
          ).withValues(alpha: min(1, .8 * force * exp(-age * 5))),
      );
  }

  void _blast(Canvas c, Size s, double t) {
    final age = t - _burst,
        mid = s.center(Offset.zero),
        tall = s.height > s.width;
    if (age > 1.9) return;
    _fire(c, mid, s.longestSide * .62, age, .70 * _in(age, 0, .10));
    for (final (i, r) in cards.indexed) {
      if (!halved.contains(i) && !_first.containsKey(i))
        _fire(
          c,
          r.center,
          r.width * .8,
          age - .02 - .05 * _hash(i * 3),
          age < .02 ? 0 : .5,
          ring: false,
        );
    }
    // First the rest of the screen, then the cards, which are nearer.
    _shards(
      c,
      s,
      Offset.zero & s,
      tall ? 9 : 18,
      tall ? 18 : 9,
      age,
      mid,
      .85,
      40,
      holed ?? from,
      whole: true,
    );
    for (final (i, r) in cards.indexed) {
      if (!halved.contains(i) && !_first.containsKey(i))
        _shards(
          c,
          s,
          r.inflate(r.width * .14),
          4,
          3,
          age,
          Offset.lerp(r.center, mid, .45)!,
          1.25,
          2000 + i * 60,
          old,
        );
    }
    for (var i = 0; i < 90; i++) {
      final q = _hash(i * 17 + 2),
          z = _hash(i * 23 + 9),
          a = _hash(i * 41) * 2 * pi,
          slow = 1 - exp(-age * 2.6);
      final at =
          mid +
          Offset(
                cos(a) * s.width * (.2 + .75 * q),
                sin(a) * s.height * (.12 + .5 * z),
              ) *
              (slow * 1.15) +
          Offset(14 * sin(age * 5 + i), 130 * age * age);
      final glow =
          (1 - _in(age, .7 + .6 * z, 1.1 + .75 * z)) *
          (.6 + .4 * sin(age * 30 + i * 2));
      c.drawCircle(
        at,
        1 + 1.9 * q,
        Paint()
          ..color = Color.lerp(
            const Color(0xFFFFE0A8),
            const Color(0xFFFF4A22),
            min(1, age * 1.3),
          )!.withValues(alpha: max(0, glow)),
      );
    }
    // One light, and only one: warm, never white. It swells instead of striking, and dims while the cards change.
    final light =
        Curves.easeOut.transform(_in(age, 0, .16)) *
        pow(1 - _in(age, .16, 1.7), 1.8);
    c.drawRect(
      (Offset.zero & s).inflate(60),
      Paint()
        ..blendMode = BlendMode.screen
        ..shader = ui.Gradient.radial(
          mid,
          s.longestSide * .62,
          [
            const Color(0xFFFFDCA0).withValues(alpha: .90 * light),
            const Color(0xFFFFA64D).withValues(alpha: .84 * light),
            const Color(0xFFF0662E).withValues(alpha: .76 * light),
          ],
          [0, .5, 1],
        ),
    );
  }

  /// The new screen: first its empty places, then the cards out of the middle
  /// of it, and at the end all as it really is.
  void _new(Canvas c, Size s, double t) {
    final since = t - _burst, mid = s.center(Offset.zero);
    final empty = bare ?? to;
    if (empty == null) return;
    _picture(c, s, empty, null);
    // A light page comes up out of the glow slowly, so it is not a flash.
    final cover = Color.lerp(
      const Color(0xFF1A0D06),
      page,
      _bright ? _in(since, .3, 1.5) : 1,
    )!;
    final gone = _bright ? _in(since, .35, 1.5) : _in(since, .15, .75);
    c.drawRect(
      Offset.zero & s,
      Paint()..color = cover.withValues(alpha: 1 - gone),
    );
    final image = fresh;
    if (image != null) {
      for (final (i, r) in cards.indexed) {
        // The nearest places first.
        final wait =
            .16 +
            .34 * min(1.2, (r.center - mid).distance / (s.longestSide * .5)) +
            .05 * _hash(i * 7);
        final age = since - wait;
        if (age <= 0) continue;
        final p = _in(age, 0, .46), go = _back(p), side = i.isEven ? -1 : 1;
        final at = Offset.lerp(Offset.lerp(mid, r.center, .25)!, r.center, go)!,
            z = ui.lerpDouble(.25, 1, go)! + .30 * sin(p * pi);
        c.save();
        c.translate(at.dx, at.dy);
        c.rotate(side * .55 * (1 - go));
        c.scale(z);
        c.translate(-r.center.dx, -r.center.dy);
        final shape = RRect.fromRectAndRadius(r, const Radius.circular(14));
        c.clipRRect(shape);
        c.drawImageRect(
          image,
          _texture(r),
          r,
          Paint()..filterQuality = FilterQuality.medium,
        );
        final heat = exp(-age / .16);
        if (heat > .02)
          c.drawRRect(
            shape,
            Paint()
              ..color = const Color(0xFFFFE6CF).withValues(alpha: min(1, heat)),
          );
        c.restore();
      }
    }
    // What lies over the cards comes back over them.
    final whole = _in(since, 1.05, 1.45);
    if (whole > 0 && to != null) {
      _picture(
        c,
        s,
        to!,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Colors.white.withValues(alpha: whole),
      );
    }
  }

  void dispose() {
    for (final i in [from, old, holed, bare, to, fresh]) {
      i?.dispose();
    }
  }
}
