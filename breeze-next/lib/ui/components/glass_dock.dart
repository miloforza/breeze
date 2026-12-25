import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, lerpDouble;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_follow.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import 'floating_player_pill.dart';
import 'glass_tabs.dart';

const _capsule = BorderRadius.all(Radius.circular(999));

/// The phone's floating mini player and menu. Scrolling folds it into
/// `[Home] [mini player] [Search]`; Home stretches back into the full menu
/// while the mini player rises above it.
class BreezeGlassDock extends StatefulWidget {
  final bool loadNetworkImage;
  const BreezeGlassDock({super.key, this.loadNetworkImage = true});

  static const navHeight = 62.0, miniHeight = 56.0, gap = 8.0, folded = 50.0;
  static const height = navHeight + gap + miniHeight;

  @override
  State<BreezeGlassDock> createState() => _BreezeGlassDockState();
}

class _BreezeGlassDockState extends State<BreezeGlassDock>
    with TickerProviderStateMixin {
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 330,
    ratio: 0.8,
  );

  late final AnimationController _open = AnimationController.unbounded(
    vsync: this,
    value: BreezeScope.of(context).mobileNavCollapsed ? 0 : 1,
  );
  late final AnimationController _homeGlow = _glow(),
      _searchGlow = _glow();
  bool? _expanded;

  AnimationController _glow() => AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
    reverseDuration: const Duration(milliseconds: 220),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final expanded = !BreezeScope.of(context).mobileNavCollapsed;
    if (expanded == _expanded) return;
    final first = _expanded == null;
    _expanded = expanded;
    final to = expanded ? 1.0 : 0.0;
    if (first || BreezeTokens.isReducedMotion(context)) {
      _open.value = to;
    } else {
      unawaited(
        _open.animateWith(
          SpringSimulation(_spring, _open.value, to, _open.velocity),
        ),
      );
    }
  }

  @override
  void dispose() {
    _open.dispose();
    _homeGlow.dispose();
    _searchGlow.dispose();
    super.dispose();
  }

  Widget _foldedButton({
    required Key key,
    required String label,
    required AnimationController glow,
    required BreezeRoute route,
    Widget? child,
  }) {
    final ui = BreezeScope.of(context);
    void go() {
      ui.setMobileNavCollapsed(false);
      ui.setRoute(route);
    }

    return Semantics(
      button: true,
      label: label,
      onTap: go,
      excludeSemantics: true,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => glow.forward(),
        onTapCancel: glow.reverse,
        onTapUp: (_) {
          unawaited(glow.forward().whenComplete(() {
            if (mounted) glow.reverse();
          }));
          go();
        },
        child: child ?? const SizedBox.expand(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    const h = BreezeGlassDock.height, f = BreezeGlassDock.folded;
    return SizedBox(
      height: h,
      child: LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(
          animation: Listenable.merge([_open, _homeGlow, _searchGlow]),
          builder: (context, _) {
            final w = box.maxWidth;
            final v = _open.value, c = v.clamp(0.0, 1.0);
            final foldedNow = c < 0.5;
            final nav = Rect.lerp(
              const Rect.fromLTWH(0, h - f, f, f),
              Rect.fromLTWH(
                0,
                h - BreezeGlassDock.navHeight,
                w,
                BreezeGlassDock.navHeight,
              ),
              v,
            )!.inflate(8 * _homeGlow.value * (1 - c));
            final mini = Rect.lerp(
              Rect.fromLTWH(f + 8, h - f, w - 2 * f - 16, f),
              Rect.fromLTWH(0, 0, w, BreezeGlassDock.miniHeight),
              v,
            )!;
            final search = Rect.fromLTWH(w - f + 5 * c, h - f - 3 * c, f, f)
                .inflate(8 * _searchGlow.value * (1 - c));
            // It rises over the opening menu, then rests behind it: dragged away,
            // it slides under the menu's glass.
            final player = Positioned.fromRect(
              key: const ValueKey('dock-player'),
              rect: mini,
              child: FloatingPlayerPill(
                wide: false,
                unfolded: c,
                loadNetworkImage: widget.loadNetworkImage,
              ),
            );
            return Stack(
              clipBehavior: Clip.none,
              children: [
                if (c > 0.95) player,
                // The menu soon covers this circle, so it needs no fade.
                if (c < 0.86)
                  Positioned.fromRect(
                    rect: search,
                    child: _Glowing(
                      amount: _searchGlow.value,
                      child: _foldedButton(
                        key: const ValueKey('collapsed-search-btn'),
                        label: t('Search'),
                        glow: _searchGlow,
                        route: BreezeRoute.search,
                        child: Icon(
                          Icons.search_rounded,
                          size: 24 + 3 * _searchGlow.value,
                          color: palette.ink,
                        ),
                      ),
                    ),
                  ),
                GlassNavBar(
                  bounds: nav,
                  width: w,
                  unfolded: c,
                  glow: _homeGlow.value,
                ),
                if (foldedNow)
                  Positioned.fromRect(
                    rect: nav,
                    child: _foldedButton(
                      key: const ValueKey('collapsed-home-btn'),
                      label: t('Home'),
                      glow: _homeGlow,
                      route: BreezeRoute.home,
                    ),
                  ),
                if (c <= 0.95) player,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A round button that lights up under the finger.
class _Glowing extends StatelessWidget {
  final double amount;
  final Widget child;
  const _Glowing({required this.amount, required this.child});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return BreezeGlassSurface(
      borderRadius: _capsule,
      appearance: ui.glassAppearance,
      themeMode: ui.themeMode,
      liquid: true,
      child: ColoredBox(
        color: Colors.white.withValues(alpha: 0.42 * amount),
        child: child,
      ),
    );
  }
}

/// The menu itself. The selected tab rests on a dark oval; pressing or dragging
/// lifts it into a clear lens that magnifies and colours whatever it passes.
class GlassNavBar extends StatefulWidget {
  /// The glass, inside a box [width] wide where the tabs keep their places
  /// while the glass stretches over them.
  final Rect bounds;
  final double width, unfolded, glow;

  const GlassNavBar({
    super.key,
    required this.bounds,
    required this.width,
    this.unfolded = 1,
    this.glow = 0,
  });

  static const tabs = <(String, IconData, String, BreezeRoute)>[
    ('mnav-home', Icons.home_rounded, 'Home', BreezeRoute.home),
    ('mnav-library', Icons.library_music_rounded, 'Library', BreezeRoute.library),
    ('mnav-queue', Icons.queue_music_rounded, 'Queue', BreezeRoute.queue),
    ('mnav-search', Icons.search_rounded, 'Search', BreezeRoute.search),
  ];

  /// Which tab [route] belongs to, or -1 for pages outside the menu.
  static int indexOf(BreezeRoute route) => switch (route) {
    BreezeRoute.home ||
    BreezeRoute.podcasts ||
    BreezeRoute.radio ||
    BreezeRoute.quran => 0,
    BreezeRoute.library ||
    BreezeRoute.downloads ||
    BreezeRoute.replay ||
    BreezeRoute.releases => 1,
    BreezeRoute.queue => 2,
    BreezeRoute.search => 3,
    BreezeRoute.detail || BreezeRoute.settings => -1,
  };

  @override
  State<GlassNavBar> createState() => _GlassNavBarState();
}

class _GlassNavBarState extends State<GlassNavBar>
    with TickerProviderStateMixin {
  static const _pad = 6.0;
  late final GlassFollow _at = GlassFollow(
    vsync: this,
    spring: SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: 620,
      ratio: 0.86,
    ),
  );
  late final AnimationController _lift = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
  );
  int? _pointer;
  int _index = -1, _under = -1;

  double get _pitch =>
      (widget.width - 2 * _pad) / GlassNavBar.tabs.length;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final index = GlassNavBar.indexOf(BreezeScope.of(context).route);
    if (index == _index) return;
    final hidden = _index < 0;
    _index = index;
    if (index < 0 || _pointer != null) return;
    if (hidden && _lift.value == 0) {
      _at.jumpTo(index.toDouble());
    } else {
      _moveTo(index.toDouble());
    }
  }

  void _moveTo(double target) => BreezeTokens.isReducedMotion(context)
      ? _at.jumpTo(target)
      : _at.moveTo(target);

  double _tabAt(double x) => ((x - _pad) / _pitch - 0.5)
      .clamp(0.0, GlassNavBar.tabs.length - 1.0);

  void _down(PointerDownEvent e) {
    if (_pointer != null || widget.unfolded < 0.6) return;
    _pointer = e.pointer;
    final at = _tabAt(e.localPosition.dx);
    _under = at.round();
    if (_index < 0) _at.jumpTo(at);
    _moveTo(at.roundToDouble());
    if (!BreezeTokens.isReducedMotion(context)) unawaited(_lift.forward());
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    final at = _tabAt(e.localPosition.dx);
    // Small wobbles during a tap must not pull the lens off its tab.
    if ((at - _under).abs() < 0.12 && !_at.isAnimating) return;
    _moveTo(at);
    if (at.round() != _under) {
      _under = at.round();
      unawaited(HapticFeedback.selectionClick());
    }
  }

  void _up(PointerEvent e, {required bool select}) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    if (select) {
      final index = _tabAt(e.localPosition.dx).round();
      _moveTo(index.toDouble());
      _index = index;
      BreezeScope.of(context).setRoute(GlassNavBar.tabs[index].$4);
    } else if (_index >= 0) {
      _moveTo(_index.toDouble());
    }
    unawaited(_settle());
  }

  /// The lens finishes its trip before it sinks back into the menu.
  Future<void> _settle() async {
    if (BreezeTokens.isReducedMotion(context)) return;
    try {
      await _lift.forward().orCancel;
      if (!mounted || _pointer != null) return;
      await _lift
          .animateBack(
            0,
            duration: const Duration(milliseconds: 330),
            curve: const Interval(0.3, 1, curve: Curves.easeInOut),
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final light = ui.themeMode == BreezeThemeMode.light;
    final c = widget.unfolded;
    final pitch = _pitch;
    // Labels and the other tabs arrive once the glass has room for them.
    final content = const Interval(0.4, 0.95).transform(c);

    return AnimatedBuilder(
      animation: Listenable.merge([_at, _lift]),
      builder: (context, _) {
        final lift = _lift.value;
        final bar = Rect.fromLTRB(
          widget.bounds.left - 5 * lift,
          widget.bounds.top - 2 * lift,
          widget.bounds.right + 5 * lift,
          widget.bounds.bottom + 2 * lift,
        );
        final speed = (_at.velocity.abs() / 30).clamp(0.0, 1.0);
        final lensWidth =
            pitch * (lerpDouble(1.06, 1.26, lift)! + 0.14 * speed * lift);
        final lensHeight = lerpDouble(
          BreezeGlassDock.navHeight - 6,
          BreezeGlassDock.navHeight + 8,
          lift,
        )!;
        final inset = lerpDouble(3, 0, lift)!;
        // Android may draw once before it knows how wide the screen is.
        final first = lensWidth / 2 + inset - 4 * lift;
        final centre = (_pad + (_at.value + 0.5) * pitch).clamp(
          first,
          math.max<double>(first, widget.width - first),
        );
        final lens = Rect.fromCenter(
          center: Offset(
            centre,
            BreezeGlassDock.height - BreezeGlassDock.navHeight / 2,
          ),
          width: lensWidth,
          height: lensHeight,
        );
        final selected = _index >= 0 || lift > 0;

        Widget tab(int i, {required bool lit}) {
          final (_, icon, label, _) = GlassNavBar.tabs[i];
          final home = i == 0;
          final show = home ? 1.0 : content;
          final colour = lit
              ? Color.lerp(palette.accent, Colors.white, 0.45 * widget.glow)!
              : palette.ink.withValues(alpha: 0.88);
          // Folded, Home sits alone in its circle.
          final x = home
              ? lerpDouble(BreezeGlassDock.folded / 2, _pad + pitch / 2, c)!
              : _pad + (i + 0.5) * pitch;
          final bottom = lerpDouble(
            BreezeGlassDock.folded / 2,
            BreezeGlassDock.navHeight / 2,
            home ? c : 1,
          )!;
          return Positioned(
            left: x - pitch / 2,
            width: pitch,
            bottom: bottom - 24,
            height: 48,
            child: Opacity(
              opacity: show,
              child: Transform.scale(
                scale:
                    (lit ? 1 + 0.09 * lift : 1) + 0.16 * widget.glow * (1 - c),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: lerpDouble(26, 25, c), color: colour),
                    if (content > 0)
                      Opacity(
                        opacity: content,
                        child: SizedBox(
                          height: 15 * content,
                          child: Text(
                            t(label),
                            maxLines: 1,
                            overflow: TextOverflow.visible,
                            softWrap: false,
                            style: TextStyle(
                              color: colour,
                              fontSize: 11,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        Widget row({required bool lit}) => Stack(
          children: [
            for (var i = 0; i < GlassNavBar.tabs.length; i++)
              if (i == 0 || content > 0) tab(i, lit: lit),
          ],
        );

        Widget layers = Stack(
          clipBehavior: Clip.none,
          children: [
            if (selected && c > 0.3)
              Positioned.fromRect(
                rect: lens,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: _capsule,
                    color: Colors.black.withValues(
                      alpha: (light ? 0.09 : 0.36) * (1 - lift) * content,
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              child: ClipPath(
                clipper: GlassLensClip(selected ? lens : Rect.zero, outside: true),
                child: row(lit: false),
              ),
            ),
            if (selected)
              Positioned.fill(
                child: ClipPath(
                  clipper: GlassLensClip(c < 0.4 ? bar : lens),
                  child: row(lit: true),
                ),
              ),
          ],
        );
        if (content > 0 && content < 1) {
          layers = ImageFiltered(
            imageFilter: ImageFilter.blur(
              sigmaX: 3 * (1 - content),
              sigmaY: 3 * (1 - content),
              tileMode: TileMode.decal,
            ),
            child: layers,
          );
        }

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fromRect(
              rect: bar,
              child: BreezeGlassSurface(
                borderRadius: _capsule,
                appearance: ui.glassAppearance,
                themeMode: ui.themeMode,
                liquid: true,
                child: ColoredBox(
                  color: Colors.white.withValues(
                    alpha: (light ? 0.10 : 0.07) * lift,
                  ),
                  // Home's glow stays around Home while the glass stretches.
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            colors: [
                              Colors.white.withValues(alpha: 0.42 * widget.glow),
                              Colors.white.withValues(
                                alpha: 0.42 * widget.glow * (1 - c),
                              ),
                            ],
                            stops: const [0.45, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: ExcludeSemantics(
                child: ClipPath(
                  clipper: GlassLensClip(c < 1 ? bar : bar.inflate(20)),
                  child: layers,
                ),
              ),
            ),
            if (lift > 0.01)
              Positioned.fromRect(
                rect: lens,
                child: GlassLens(lift: lift, light: light),
              ),
            Positioned.fromRect(
              rect: Rect.fromLTWH(
                0,
                BreezeGlassDock.height - BreezeGlassDock.navHeight,
                widget.width,
                BreezeGlassDock.navHeight,
              ),
              child: IgnorePointer(
                ignoring: c < 0.6,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: _move,
                  onPointerUp: (e) => _up(e, select: true),
                  onPointerCancel: (e) => _up(e, select: false),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: _pad),
                    child: Row(
                      children: [
                        for (final (i, tab) in GlassNavBar.tabs.indexed)
                          Expanded(
                            child: Semantics(
                              key: ValueKey(tab.$1),
                              button: true,
                              selected: i == _index,
                              label: t(tab.$3),
                              onTap: () => ui.setRoute(tab.$4),
                              child: const SizedBox.expand(),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
