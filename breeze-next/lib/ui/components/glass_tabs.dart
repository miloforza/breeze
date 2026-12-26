import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show FragmentShader, Image, lerpDouble;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show PaintingContextCallback;
import '../state/breeze_scope.dart';
import '../theme/glass_follow.dart';
import '../theme/glass_surface.dart';
import '../theme/liquid_glass.dart';
import '../theme/tokens.dart';

const _capsule = BorderRadius.all(Radius.circular(999));

/// Tabs with the bottom menu's glass: pressing or dragging lifts the highlight
/// into a clear lens that bends whatever it passes. With a mouse, hovering is
/// enough. A row in a glass bar, or with [BreezeGlassTabs.menu] a column of
/// icons and labels.
class BreezeGlassTabs<T> extends StatefulWidget {
  /// Value, label and key of each tab.
  final List<(T, String, String)> tabs;

  /// One for each tab, for a menu.
  final List<IconData>? icons;

  /// Null when the open page is not one of the tabs.
  final T? selected;
  final ValueChanged<T> onSelected;

  /// Of the bar, or of one entry in a menu.
  final double height;

  /// Drawn behind the tabs instead of glass.
  final Decoration? background;

  /// Nothing but a soft colour is behind the bar; see
  /// [BreezeGlassSurface.still].
  final bool still;

  const BreezeGlassTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    this.height = 38,
    this.background,
    this.still = false,
  }) : icons = null;

  const BreezeGlassTabs.menu({
    super.key,
    required this.tabs,
    required List<IconData> this.icons,
    required this.selected,
    required this.onSelected,
    this.height = 40,
  }) : background = const BoxDecoration(),
       still = true;

  @override
  State<BreezeGlassTabs<T>> createState() => _BreezeGlassTabsState<T>();
}

class _BreezeGlassTabsState<T> extends State<BreezeGlassTabs<T>>
    with TickerProviderStateMixin {
  static const _gap = 4.0, _menuRadius = 11.0;

  /// Room around the labels, so the lens may be larger than the bar.
  static const _spill = 10.0;

  late final GlassFollow _at = GlassFollow(
    vsync: this,
    value: _index < 0 ? 0 : _index.toDouble(),
    spring: SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: 420,
      ratio: 0.86,
    ),
  );
  late final AnimationController _lift = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 190),
  );
  late final _Lens _lens = _Lens(menu: _menu);
  final SnapshotController _picture = SnapshotController();
  double _width = 0;
  bool _held = false, _raised = false;

  /// Where the mouse is, in tabs.
  double? _hover;
  int? _focused;

  bool get _menu => widget.icons != null;
  int get _index => widget.tabs.indexWhere((t) => t.$1 == widget.selected);

  /// Before the first tab. A menu's gaps are shared out around its entries.
  double get _pad => _menu ? -_gap / 2 : 3;
  double get _pitch =>
      _menu ? widget.height + _gap : (_width - 2 * _pad) / widget.tabs.length;

  double _tabAt(Offset at) => (((_menu ? at.dy : at.dx) - _pad) / _pitch - 0.5)
      .clamp(0.0, widget.tabs.length - 1.0);

  bool get _reduced => BreezeTokens.isReducedMotion(context);

  @override
  void didUpdateWidget(BreezeGlassTabs<T> old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.tabs, widget.tabs)) _picture.clear();
    if (old.selected == widget.selected &&
        old.tabs.length == widget.tabs.length) {
      return;
    }
    if (_held || _hover != null || _index < 0) return;
    final wasHidden = !old.tabs.any((t) => t.$1 == old.selected);
    if (wasHidden && !_raised) return _at.jumpTo(_index.toDouble());
    _moveTo(_index.toDouble());
    if (!_raised) unawaited(_settle());
  }

  bool _awake = true;

  /// Another page takes over halfway through the lens's trip to its tab. Back
  /// here, the lens belongs on this page's own tab, not where it was going.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final awake = TickerMode.valuesOf(context).enabled;
    if (awake == _awake) return;
    _awake = awake;
    if (!awake) return;
    _held = _raised = false;
    _hover = null;
    _lift.value = 0;
    if (_index >= 0) _at.jumpTo(_index.toDouble());
  }

  void _moveTo(double target) =>
      _reduced ? _at.jumpTo(target) : _at.moveTo(target);

  /// Once per visit: asking again on every mouse event would start it over.
  void _raise() {
    if (_raised || _reduced) return;
    _raised = true;
    _picture.clear(); // Fonts or colours may have changed meanwhile.
    unawaited(
      _lift.animateTo(
        1,
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _hold(double target) {
    _held = true;
    _comeFrom(target);
    _moveTo(target);
    _raise();
  }

  void _release() {
    if (!_held) return;
    _held = false;
    _home();
  }

  void _hoverAt(double at) {
    _comeFrom(at);
    _hover = at;
    if (_held) return;
    _moveTo(at);
    _raise();
  }

  void _hoverEnd() {
    _hover = null;
    if (!_held) _home();
  }

  /// Without a selected tab there is nowhere to glide from.
  void _comeFrom(double at) {
    if (_index < 0 && !_raised && _lift.value == 0) _at.jumpTo(at);
  }

  void _home() {
    if (_hover != null || _index >= 0) _moveTo(_hover ?? _index.toDouble());
    unawaited(_settle());
  }

  void _select(int index) {
    _held = false;
    _moveTo(index.toDouble());
    unawaited(_settle());
    widget.onSelected(widget.tabs[index].$1);
  }

  /// The lens finishes its trip before it sinks back into the bar.
  Future<void> _settle() async {
    if (_reduced) return;
    try {
      _raise();
      if (_lift.isAnimating) await _lift.forward().orCancel;
      if (!mounted || _held || _hover != null) return;
      _raised = false;
      await _lift
          .animateBack(
            0,
            duration: const Duration(milliseconds: 420),
            curve: const Interval(0.3, 1, curve: Curves.easeInOutCubic),
          )
          .orCancel;
    } on TickerCanceled {
      // Touched again.
    }
  }

  @override
  void dispose() {
    _at.dispose();
    _lift.dispose();
    _lens.dispose();
    _picture.dispose();
    super.dispose();
  }

  /// All labels, dim or [lit], as they stand in the bar.
  Widget _labels(BreezePalette palette, {required bool lit}) {
    final colour = lit ? palette.ink : palette.inkMuted;
    final style = TextStyle(
      color: colour,
      fontSize: _menu ? 13.5 : 12.5,
      fontWeight: lit
          ? FontWeight.w700
          : _menu
          ? FontWeight.w500
          : FontWeight.w600,
    );
    Widget label(String text) => Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    if (!_menu) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: _pad),
        child: Row(
          children: [
            for (final (_, text, _) in widget.tabs)
              Expanded(child: Center(child: label(text))),
          ],
        ),
      );
    }
    return Column(
      children: [
        for (final (i, (_, text, _)) in widget.tabs.indexed)
          Container(
            height: widget.height,
            margin: EdgeInsets.only(top: i == 0 ? 0 : _gap),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Icon(widget.icons![i], size: lit ? 20 : 19, color: colour),
                SizedBox(width: lit ? 9.5 : 10),
                Expanded(child: label(text)),
              ],
            ),
          ),
      ],
    );
  }

  /// The place of the lens at [at] tabs.
  Rect _place(double at, {double lift = 0, double speed = 0}) {
    if (_menu) {
      return Rect.fromCenter(
        center: Offset(_width / 2, _pad + (at + 0.5) * _pitch),
        width: _width + 8 * lift,
        height: widget.height * (1 + 0.10 * lift + 0.12 * speed * lift),
      );
    }
    final width = _pitch * (1 + 0.14 * lift + 0.14 * speed * lift);
    final first = width / 2 + _pad - 7 * lift;
    final last = math.max<double>(first, _width - first);
    final centre = (_pad + (at + 0.5) * _pitch).clamp(first, last);
    return Rect.fromCenter(
      center: Offset(centre, widget.height / 2),
      width: width,
      height: ui.lerpDouble(widget.height - 2 * _pad, widget.height + 8, lift)!,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scope = BreezeScope.of(context);
    final palette = scope.palette;
    final light = scope.themeMode == BreezeThemeMode.light;
    final tabs = widget.tabs;
    final dim = _labels(palette, lit: false);
    // Its own layer, so the picture of it is only taken once a visit.
    final lit = SnapshotWidget(
      key: ValueKey((palette.ink, scope.themeMode)),
      controller: _picture,
      painter: _lens,
      child: Padding(
        padding: const EdgeInsets.all(_spill),
        child: _labels(palette, lit: true),
      ),
    );

    return SizedBox(
      height: _menu ? tabs.length * _pitch - _gap : widget.height,
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, box) {
            _width = box.maxWidth;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                if (!_menu)
                  Positioned.fill(
                    child: widget.background == null
                        ? BreezeGlassSurface(
                            borderRadius: _capsule,
                            appearance: scope.glassAppearance,
                            themeMode: scope.themeMode,
                            still: widget.still,
                            child: const SizedBox.expand(),
                          )
                        : DecoratedBox(decoration: widget.background!),
                  ),
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: AnimatedBuilder(
                      animation: Listenable.merge([_at, _lift]),
                      builder: (context, _) {
                        final index = _index;
                        final lift = _lift.value;
                        final shown = index >= 0 || lift > 0.01;
                        final lens = !shown
                            ? Rect.zero
                            : _place(
                                _at.value,
                                lift: lift,
                                speed: (_at.velocity.abs() / 30).clamp(
                                  0.0,
                                  1.0,
                                ),
                              );
                        final radius = _menu
                            ? _menuRadius + 4 * lift
                            : lens.shortestSide / 2;
                        final corners = BorderRadius.circular(radius);
                        final shader = lift > 0.01
                            ? LiquidGlass.lensShader()
                            : null;
                        _picture.allowSnapshotting = shader != null;
                        _lens.update(
                          lens.shift(const Offset(_spill, _spill)),
                          radius,
                          lift,
                          shader,
                        );
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            // The open tab stays marked while the lens is away.
                            if (index >= 0 && _hover != null && lift > 0)
                              Positioned.fromRect(
                                rect: _place(index.toDouble()),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: _menu
                                        ? BorderRadius.circular(_menuRadius)
                                        : _capsule,
                                    color: palette.ink.withValues(
                                      alpha: (_menu ? 0.09 : 0.12) * lift,
                                    ),
                                  ),
                                ),
                              ),
                            if (shown)
                              Positioned.fromRect(
                                rect: lens,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: corners,
                                    color: palette.ink.withValues(
                                      alpha:
                                          (_menu || light ? 0.12 : 0.22) *
                                          (1 - lift),
                                    ),
                                    border: Border.all(
                                      color: palette.ink.withValues(
                                        alpha: 0.10 * (1 - lift),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned.fill(
                              child: ClipPath(
                                clipper: GlassLensClip(
                                  lens,
                                  radius: radius,
                                  outside: true,
                                ),
                                child: dim,
                              ),
                            ),
                            Positioned.fill(
                              left: -_spill,
                              top: -_spill,
                              right: -_spill,
                              bottom: -_spill,
                              child: IgnorePointer(child: lit),
                            ),
                            if (lift > 0.01)
                              Positioned.fromRect(
                                rect: lens,
                                child: GlassLensRim(
                                  lift: lift,
                                  light: light,
                                  bent: shader != null,
                                  borderRadius: corners,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                Positioned.fill(
                  child: MouseRegion(
                    onHover: (e) => _hoverAt(_tabAt(e.localPosition)),
                    onExit: (_) => _hoverEnd(),
                    child: Listener(
                      // At once, before a scroll or a tap has been decided.
                      onPointerDown: (e) =>
                          _hold(_tabAt(e.localPosition).roundToDouble()),
                      onPointerUp: (_) => _release(),
                      onPointerCancel: (_) => _release(),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTapUp: (d) =>
                            _select(_tabAt(d.localPosition).round()),
                        onTapCancel: _release,
                        onHorizontalDragUpdate: _menu ? null : _drag,
                        onHorizontalDragEnd: _menu ? null : _drop,
                        onVerticalDragUpdate: _menu ? _drag : null,
                        onVerticalDragEnd: _menu ? _drop : null,
                        child: Padding(
                          padding: EdgeInsets.all(_menu ? 0 : _pad),
                          child: Flex(
                            direction: _menu ? Axis.vertical : Axis.horizontal,
                            spacing: _menu ? _gap : 0,
                            children: [
                              for (final (i, (_, label, id)) in tabs.indexed)
                                Expanded(child: _target(palette, i, label, id)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _drag(DragUpdateDetails d) => _hold(_tabAt(d.localPosition));
  void _drop(DragEndDetails d) => _select(_tabAt(d.localPosition).round());

  /// What the keyboard and screen readers find.
  Widget _target(BreezePalette palette, int i, String label, String id) =>
      Semantics(
        key: ValueKey(id),
        button: true,
        selected: i == _index,
        label: label,
        onTap: () => _select(i),
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowFocusHighlight: (on) => setState(
            () => _focused = on
                ? i
                : _focused == i
                ? null
                : _focused,
          ),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _select(i);
                return null;
              },
            ),
          },
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: _menu
                  ? BorderRadius.circular(_menuRadius)
                  : _capsule,
              border: _focused == i
                  ? Border.all(color: palette.accent, width: 2)
                  : null,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
}

/// Shows the lit labels only where the lens is, bent by it once it is lifted.
class _Lens extends SnapshotPainter {
  final bool menu;
  _Lens({required this.menu});

  Rect _rect = Rect.zero;
  double _radius = 0, _lift = 0;
  ui.FragmentShader? _shader;

  void update(
    Rect rect,
    double radius,
    double lift,
    ui.FragmentShader? shader,
  ) {
    final same = rect == _rect && radius == _radius && lift == _lift;
    _shader?.dispose();
    _shader = shader;
    if (same) return;
    _rect = rect;
    _radius = radius;
    _lift = lift;
    notifyListeners();
  }

  RRect get _shape => RRect.fromRectAndRadius(_rect, Radius.circular(_radius));

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    if (_rect.isEmpty) return;
    context.canvas
      ..save()
      ..clipRRect(_shape.shift(offset));
    painter(context, offset);
    context.canvas.restore();
  }

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    final shader = _shader;
    if (shader == null || _rect.isEmpty) return;
    final side = _rect.shortestSide;
    final values = [
      size.width, size.height,
      _rect.left, _rect.top, _rect.width, _rect.height,
      _radius,
      // Lines of a menu are low: a wider, softer curve keeps them readable.
      (menu ? 0.45 : 0.30) * side,
      (menu ? 0.24 : 0.30) * side * _lift,
      0.05 * _lift,
      1 + (menu ? 0.03 : 0.07) * _lift,
      0.10 * _lift,
      // Along the way the lens moves; the icons at a menu's side stay clear.
      menu ? 0.4 : 1.0, menu ? 1.0 : 0.4,
    ];
    for (final (i, v) in values.indexed) {
      shader.setFloat(i, v);
    }
    shader.setImageSampler(0, image, filterQuality: FilterQuality.low);
    context.canvas
      ..save()
      ..translate(offset.dx, offset.dy)
      ..drawRRect(_shape, Paint()..shader = shader)
      ..restore();
  }

  @override
  bool shouldRepaint(_Lens old) => false;

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }
}

/// The fine dark outline of a lifted lens, and its whole body where the glass
/// itself cannot be drawn.
class GlassLensRim extends StatelessWidget {
  final double lift;

  /// The light theme.
  final bool light;

  /// Whether glass that bends its backdrop is drawn along with this.
  final bool bent;
  final BorderRadius borderRadius;

  const GlassLensRim({
    super.key,
    required this.lift,
    required this.light,
    required this.bent,
    this.borderRadius = _capsule,
  });

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: bent
            ? null
            : Colors.white.withValues(alpha: (light ? 0.24 : 0.08) * lift),
        border: Border.all(
          color: (bent || light ? Colors.black : Colors.white).withValues(
            alpha: (bent ? 0.42 : 0.28) * lift,
          ),
          width: 0.7,
        ),
      ),
      child: const SizedBox.expand(),
    ),
  );
}

/// The bottom menu's lens: clear glass over the window, with colour fringes.
class GlassLens extends StatelessWidget {
  final double lift;
  final bool light;
  const GlassLens({super.key, required this.lift, required this.light});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ValueListenableBuilder(
      valueListenable: LiquidGlass.ready,
      builder: (context, ready, _) {
        final rim = GlassLensRim(lift: lift, light: light, bent: ready);
        return ready
            ? LiquidGlass(
                borderRadius: _capsule,
                style: LiquidGlassStyle(
                  tint: Colors.transparent,
                  edge: 0.28,
                  bend: 0.42 * lift,
                  blur: 0,
                  chroma: 0.11 * lift,
                  rim: 0.10 * lift,
                  clear: true,
                ),
                child: rim,
              )
            : rim;
      },
    ),
  );
}

class GlassLensClip extends CustomClipper<Path> {
  final Rect lens;

  /// Half the lens's height unless given.
  final double? radius;
  final bool outside;
  const GlassLensClip(this.lens, {this.radius, this.outside = false});

  @override
  Path getClip(Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          lens,
          Radius.circular(radius ?? lens.shortestSide / 2),
        ),
      );
    if (!outside) return path;
    return path
      ..addRect((Offset.zero & size).inflate(40))
      ..fillType = PathFillType.evenOdd;
  }

  @override
  bool shouldReclip(GlassLensClip old) =>
      old.lens != lens || old.radius != radius || old.outside != outside;
}
