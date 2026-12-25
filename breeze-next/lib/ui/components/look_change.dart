import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as dart_ui show Image, ImageFilter, PictureRecorder;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import '../tv/tv_focus.dart';
import '../tv/tv_widgets.dart';
import 'genre_card.dart';
import 'look_scene.dart';

/// An empty field. The right words change the look of the genre cards by
/// themselves; other words do nothing.
class LookChange extends StatefulWidget {
  const LookChange({super.key});

  @override
  State<LookChange> createState() => _LookChangeState();
}

enum _Stage { asking, readying, playing, leaving }

/// A genre card on the screen, and the layer it is painted in.
typedef _Card = ({
  GenreCard card,
  BuildContext context,
  Rect place,
  Rect? own,
  RenderRepaintBoundary? layer,
});

class _LookChangeState extends State<LookChange> with TickerProviderStateMixin {
  final _text = TextEditingController(), _typed = FocusNode();
  final _scope = FocusScopeNode(debugLabel: 'look all');
  final _keys = FocusNode(debugLabel: 'look'), _time = ValueNotifier(0.0);
  final FocusNode? _before = FocusManager.instance.primaryFocus;
  late final BreezeUiController _ui = BreezeScope.of(context);
  late final Ticker _ticker = createTicker(_tick);
  late final AnimationController _cover = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final AppLifecycleListener _life = AppLifecycleListener(onHide: _hidden);
  _Stage _stage = _Stage.asking;
  LookScene? _scene;
  Timer? _wait, _fade;
  bool _busy = false, _again = false, _started = false, _turned = false;
  bool _worn = false, _quiet = false, _watched = false;
  double _level = 1;
  List<int> _key = const [];
  Map<String, Uint8List> _art = const {};
  final _slow = <int>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _text.addListener(_watch);
    // Made now: too late once this is being taken away.
    _life;
    _ticker;
    _cover;
    _ui
      ..lookClose = _close
      ..lookScope = _scope;
  }

  @override
  void dispose() {
    _wait?.cancel();
    _fade?.cancel();
    if (_watched) SchedulerBinding.instance.removeTimingsCallback(_timed);
    if (_level != 1) unawaited(_ui.onVolumeChanged?.call(_ui.localVolume));
    if (_stage != _Stage.asking) unawaited(_ui.onClipStop?.call());
    _life.dispose();
    _ticker.dispose();
    _cover.dispose();
    _scene?.dispose();
    _text.dispose();
    _typed.dispose();
    _keys.dispose();
    _scope.dispose();
    _time.dispose();
    // On a phone that would open its keyboard again.
    final before = _ui.phone == null || _ui.isTv ? _before : null;
    if (before?.context != null) before!.requestFocus();
    super.dispose();
  }

  // ---- The words ----
  TextEditingValue _was = TextEditingValue.empty;
  bool _dropped = false;

  /// Words that arrive all at once, and not from a keyboard that composes
  /// them, were not typed: they stay there and do nothing, until the field is
  /// empty again.
  void _watch() {
    final now = _text.value, before = _was;
    _was = now;
    if (now.text.isEmpty) {
      _dropped = false;
    } else if (now.text.characters.length - before.text.characters.length > 3 &&
        !now.isComposingRangeValid &&
        !before.isComposingRangeValid) {
      _dropped = true;
    }
  }

  void _changed(String _) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 140), _check);
  }

  Future<void> _check({bool last = false}) async {
    _wait?.cancel();
    if (_stage != _Stage.asking) return;
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    List<int>? key;
    do {
      _again = false;
      try {
        key = _dropped ? null : await _ui.tryLook(_text.text);
      } on Object {
        key = null;
      }
      if (!mounted || _stage != _Stage.asking) return;
    } while (key == null && _again);
    _busy = false;
    if (key != null) {
      await _begin(key);
    } else if (last) {
      _ui.endLook();
    }
  }

  void _close() {
    if (_stage == _Stage.asking) {
      _ui.endLook();
    } else {
      _skip();
    }
  }

  void _hidden() {
    if (_stage != _Stage.asking) _skip();
  }

  // ---- The change ----
  Future<void> _begin(List<int> key) async {
    final calm = BreezeTokens.isReducedMotion(context);
    setState(() => _stage = _Stage.readying);
    _keys.requestFocus();
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
    final [art, more] = await Future.wait([
      _ui.openLook(key, 0),
      _ui.openLook(key, 1),
    ]);
    if (!mounted) return;
    if (art == null) return _ui.endLook();
    _key = key;
    // The same words again bring the usual pictures back.
    _art = _ui.lookIs(key) ? const {} : art;
    if (_stage != _Stage.readying) return;
    if (calm) return _calmly();
    await _keyboardGone();
    if (!mounted || _stage != _Stage.readying) return;
    try {
      await _photograph(more ?? const {});
    } on Object {
      if (mounted) return _calmly();
    }
    if (!mounted || _scene == null || _stage != _Stage.readying) return;
    _volume(.16, const Duration(milliseconds: 260));
    if (more?['a'] case final sound?) {
      try {
        await _ui.onClip
            ?.call(sound, _ui.localVolume)
            .timeout(const Duration(seconds: 2));
      } on Object {
        // Without the sound, then.
      }
    }
    if (!mounted || _stage != _Stage.readying) return;
    _watched = true;
    SchedulerBinding.instance.addTimingsCallback(_timed);
    _time.value = LookTimes.start;
    // Read now, or it would hold up what comes after the dark.
    unawaited(_fetch(_cards()));
    setState(() => _stage = _Stage.playing);
    unawaited(_ticker.start());
  }

  void _tick(Duration since) {
    final t = _time.value =
        LookTimes.start + since.inMicroseconds / Duration.microsecondsPerSecond;
    if (!_turned && t > LookTimes.black + .05) {
      _turned = true;
      unawaited(_turnOver());
    }
    if (!_quiet && t > LookTimes.burst + .6) {
      _quiet = true;
      _volume(1, const Duration(milliseconds: 1400));
    }
    if (t >= LookTimes.end && _worn) _leave(const Duration(milliseconds: 160));
  }

  /// A device that cannot keep up gets less to do, for the rest of it.
  void _timed(List<FrameTiming> all) {
    final scene = _scene, t = _time.value;
    if (scene == null || scene.lite || t < LookTimes.shout) return;
    // The dark is when the new pictures are made; that says nothing.
    if (t > LookTimes.black && t < LookTimes.slash) return;
    for (final f in all) {
      _slow.add(
        max(f.rasterDuration.inMicroseconds, f.buildDuration.inMicroseconds),
      );
    }
    if (_slow.length < 24) return;
    _slow.sort();
    if (_slow[_slow.length ~/ 2] > 21000) scene.lite = true;
    _slow.clear();
  }

  /// While all is dark: the screen without the cards that part, then the new
  /// one without and with its cards.
  Future<void> _turnOver() async {
    final scene = _scene!, cards = _cards();
    try {
      _ui.veilLook({
        for (final i in scene.halved)
          if (i < _titles.length) _titles[i],
      });
      await _frames(2);
      if (!mounted || _stage != _Stage.playing) return;
      scene.holed = await _shoot();
      await _wear(cards);
      if (!mounted || _stage != _Stage.playing) return;
      _ui.veilLook(_titles.toSet());
      await _frames(2);
      if (!mounted || _stage != _Stage.playing) return;
      scene.bare = await _shoot();
      _ui.veilLook(const {});
      await _frames(2);
      if (!mounted || _stage != _Stage.playing) return;
      scene
        ..to = await _shoot()
        ..fresh = await _atlas(_cards(), scene.origin, scene.old);
    } on Object {
      if (mounted) _skip();
    }
  }

  Future<void> _wear(List<_Card> cards) async {
    if (_worn) return;
    _worn = true;
    _ui.wearLook(_key, _art);
    await _fetch(cards);
  }

  /// Reads the new pictures of [cards].
  Future<void> _fetch(List<_Card> cards) => Future.wait([
    for (final c in cards)
      if (c.context.mounted)
        if (GenreCard.picture(
              c.context,
              c.card.art,
              c.place.height,
              look: _art,
            )
            case final image?)
          precacheImage(image, c.context, onError: (_, _) {}),
  ]).timeout(const Duration(seconds: 3), onTimeout: () => const []);

  /// For whoever asked their device for less motion.
  Future<void> _calmly() async {
    _stage = _Stage.leaving;
    setState(() {});
    await _cover.forward();
    if (!mounted) return;
    await _wear(_cards());
    await _frames(2);
    if (!mounted) return;
    _cover.duration = const Duration(milliseconds: 1200);
    await _cover.reverse();
    if (mounted) _ui.endLook();
  }

  void _skip() {
    if (_stage == _Stage.leaving) return;
    unawaited(_ui.onClipStop?.call());
    if (_key.isNotEmpty && !_worn) unawaited(_wear(const []));
    _ui.veilLook(const {});
    _volume(1, const Duration(milliseconds: 500));
    _leave(const Duration(milliseconds: 260));
  }

  /// Shows the app again, through what is on top of it.
  void _leave(Duration length) {
    if (_stage == _Stage.leaving) return;
    _ticker.stop();
    if (_scene == null) return _ui.endLook();
    _cover
      ..duration = length
      ..value = 1;
    setState(() => _stage = _Stage.leaving);
    unawaited(
      _cover.reverse().whenComplete(() {
        if (mounted) _ui.endLook();
      }),
    );
  }

  void _volume(double to, Duration length) {
    _fade?.cancel();
    final from = _level, clock = Stopwatch()..start();
    void step() {
      final p = min(1.0, clock.elapsedMicroseconds / length.inMicroseconds);
      _level = from + (to - from) * p;
      unawaited(_ui.onVolumeChanged?.call(_ui.localVolume * _level));
      if (p >= 1) _fade?.cancel();
    }

    _fade = Timer.periodic(const Duration(milliseconds: 50), (_) => step());
  }

  // ---- Pictures of the screen ----
  List<String> _titles = const [];

  RenderRepaintBoundary get _shell =>
      _ui.lookShell.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;

  double get _ratio {
    final size = _shell.size;
    final most = _ui.isTv ? 1.5 : 2.0;
    return min(
      min(MediaQuery.devicePixelRatioOf(context), most),
      2600 / size.longestSide,
    );
  }

  Future<dart_ui.Image> _shoot() =>
      _shell.toImage(pixelRatio: _scene?.ratio ?? _ratio);

  static Future<void> _frames(int n) async {
    for (var i = 0; i < n; i++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// The phone's keyboard slides away, and the page grows back behind it.
  Future<void> _keyboardGone() async {
    final clock = Stopwatch()..start();
    while (mounted &&
        View.of(context).viewInsets.bottom > 0 &&
        clock.elapsedMilliseconds < 900) {
      await _frames(1);
    }
    await _frames(2);
  }

  List<_Card> _cards() {
    final shell = _shell, screen = Offset.zero & shell.size, out = <_Card>[];
    void look(Element e) {
      if (e.widget case final Offstage w when w.offstage) return;
      // A page that sleeps behind the one on the screen.
      if (e.widget case final TickerMode w when !w.enabled) return;
      if (e.widget case final GenreCard card) {
        final box = e.findRenderObject();
        if (box is! RenderBox || !box.attached || !box.hasSize) return;
        final all = Offset.zero & box.size;
        final place = MatrixUtils.transformRect(box.getTransformTo(shell), all);
        final seen = place.intersect(screen);
        if (seen.width < 8 || seen.height < 8) return;
        RenderObject? up = box.parent;
        while (up != null && up is! RenderRepaintBoundary) {
          up = up.parent;
        }
        final layer = up == shell ? null : up as RenderRepaintBoundary?;
        out.add((
          card: card,
          context: e,
          place: place,
          layer: layer,
          own: layer == null
              ? null
              : MatrixUtils.transformRect(box.getTransformTo(layer), all),
        ));
        return;
      }
      e.visitChildElements(look);
    }

    _ui.lookShell.currentContext!.visitChildElements(look);
    return out;
  }

  /// The cards alone, each from its own layer, so nothing lies over them.
  Future<dart_ui.Image> _atlas(
    List<_Card> cards,
    Offset origin, [
    dart_ui.Image? like,
  ]) async {
    final ratio = _scene?.ratio ?? _ratio;
    final layers = <RenderRepaintBoundary, dart_ui.Image>{};
    for (final c in cards) {
      final layer = c.layer;
      if (layer == null || layers.containsKey(layer)) continue;
      layers[layer] = await layer.toImage(pixelRatio: ratio);
    }
    final whole = cards.any((c) => c.layer == null) ? await _shoot() : null;
    final recorder = dart_ui.PictureRecorder(), canvas = Canvas(recorder);
    var far = Offset.zero;
    Rect scaled(Rect r) => Rect.fromLTRB(
      r.left * ratio,
      r.top * ratio,
      r.right * ratio,
      r.bottom * ratio,
    );
    for (final c in cards) {
      final to = c.place.shift(-origin);
      far = Offset(max(far.dx, to.right), max(far.dy, to.bottom));
      canvas.drawImageRect(
        layers[c.layer] ?? whole!,
        scaled(c.own ?? c.place),
        scaled(to),
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      like?.width ?? max(1, (far.dx * ratio).ceil()),
      like?.height ?? max(1, (far.dy * ratio).ceil()),
    );
    picture.dispose();
    for (final i in [...layers.values, ?whole]) {
      i.dispose();
    }
    return image;
  }

  Future<void> _photograph(Map<String, Uint8List> more) async {
    final cards = _cards(), page = _ui.palette.canvas;
    if (cards.isEmpty) throw StateError('no cards');
    _titles = [for (final c in cards) c.card.title];
    final origin = cards
        .map((c) => c.place.topLeft)
        .reduce((a, b) => Offset(min(a.dx, b.dx), min(a.dy, b.dy)));
    final from = await _shoot(), old = await _atlas(cards, origin);
    if (!mounted) return;
    _scene = LookScene(
      from: from,
      old: old,
      origin: origin,
      ratio: _ratio,
      size: _shell.size,
      cards: [for (final c in cards) c.place],
      page: page,
      sign: _sign(more['b']),
      lite: _ui.isTv,
    );
  }

  static List<
    ({double wide, double high, double turn, List<List<double>> lines})
  >
  _sign(Uint8List? file) {
    if (file == null) return const [];
    double n(Object? v) => (v! as num).toDouble();
    final all = jsonDecode(utf8.decode(file)) as Map<String, Object?>;
    return [
      for (final s in all['shapes']! as List)
        if (s case {
          'w': final w,
          'h': final h,
          'r': final r,
          'p': final List p,
        })
          (
            wide: n(w),
            high: n(h),
            turn: n(r),
            lines: [
              for (final line in p) [for (final v in line as List) n(v)],
            ],
          ),
    ];
  }

  // ---- On the screen ----
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (_stage == _Stage.asking) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _close();
        return KeyEventResult.handled;
      }
      final direction = _ui.isTv ? arrowOf(event.logicalKey) : null;
      if (direction != null) {
        if (event is! KeyUpEvent) tvMove(_scope, direction);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_stage == _Stage.playing &&
        event is KeyDownEvent &&
        (isSelectKey(event.logicalKey) ||
            event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.space)) {
      _skip();
    }
    // Back is the shell's.
    return event.logicalKey == LogicalKeyboardKey.goBack
        ? KeyEventResult.ignored
        : KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final asking = _stage == _Stage.asking, scene = _scene;
    final playing = _stage == _Stage.playing;
    return FocusScope(
      node: _scope,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Focus(
        focusNode: _keys,
        child: GestureDetector(
          key: const ValueKey('look-stage'),
          behavior: HitTestBehavior.opaque,
          onTap: _close,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (!playing)
                IgnorePointer(
                  ignoring: !asking,
                  child: AnimatedOpacity(
                    opacity: asking ? 1 : 0,
                    duration: BreezeTokens.motion(
                      context,
                      const Duration(milliseconds: 140),
                    ),
                    child: _box(context),
                  ),
                ),
              if (scene != null && _stage.index >= _Stage.playing.index)
                FadeTransition(
                  opacity: playing ? const AlwaysStoppedAnimation(1) : _cover,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      if (playing && box.biggest != scene.size) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _skip();
                        });
                      }
                      return RepaintBoundary(
                        child: CustomPaint(
                          painter: _ScenePainter(scene, _time),
                          size: Size.infinite,
                        ),
                      );
                    },
                  ),
                )
              else if (_stage == _Stage.leaving)
                FadeTransition(
                  opacity: _cover,
                  child: ColoredBox(color: _ui.palette.canvas),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _box(BuildContext context) {
    final ui = _ui, tv = ui.isTv, media = MediaQuery.of(context);
    final field = tv
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvField(
                controller: _text,
                hint: '',
                icon: Icons.chevron_right_rounded,
                onChanged: _changed,
                onSubmitted: (_) => unawaited(_check(last: true)),
              ),
              const SizedBox(height: 10),
              TvKeyboard(
                firstTag: tvEntry,
                onType: (c) => _set(_text.text + c),
                onDelete: () => _set(
                  _text.text.isEmpty
                      ? ''
                      : _text.text.characters.skipLast(1).string,
                ),
                onClear: () => _set(''),
              ),
            ],
          )
        : TextField(
            key: const ValueKey('look-words'),
            controller: _text,
            focusNode: _typed,
            autofocus: true,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            onChanged: _changed,
            onSubmitted: (_) => unawaited(_check(last: true)),
            style: TextStyle(color: ui.palette.ink, fontSize: 18),
            decoration: const InputDecoration(border: InputBorder.none),
          );
    final box = SizedBox(
      width: tv
          ? TvKeyboard.widthOf(ui) + 32
          : min(330, media.size.width * .82),
      // A touch on it is not a touch beside it.
      child: GestureDetector(
        onTap: () {},
        child: BreezeGlassSurface(
          borderRadius: BorderRadius.circular(20),
          appearance: ui.glassAppearance,
          themeMode: ui.themeMode,
          elevatedSheet: true,
          padding: tv
              ? const EdgeInsets.all(16)
              : const EdgeInsets.symmetric(horizontal: 20, vertical: 7),
          child: Material(type: MaterialType.transparency, child: field),
        ),
      ),
    );
    final dim = ColoredBox(
      color: Colors.black.withValues(alpha: tv ? .66 : .5),
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Align(alignment: Alignment(0, tv ? 0 : -.12), child: box),
      ),
    );
    return tv
        ? dim
        : BackdropFilter(
            filter: dart_ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: dim,
          );
  }

  void _set(String text) {
    _text.text = text;
    _changed(text);
  }
}

class _ScenePainter extends CustomPainter {
  final LookScene scene;
  final ValueNotifier<double> time;
  _ScenePainter(this.scene, this.time) : super(repaint: time);

  @override
  void paint(Canvas canvas, Size size) => scene.paint(canvas, time.value);

  @override
  bool shouldRepaint(_ScenePainter old) => old.scene != scene;
}
