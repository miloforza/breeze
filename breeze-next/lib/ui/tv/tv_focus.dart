import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/breeze_scope.dart';
import '../theme/tokens.dart';

/// Distances for a TV, in logical pixels of a 960 × 540 picture (every 1080p
/// or 4K television reports that size). [side] and [top] keep words and
/// buttons inside the part no television cuts off.
abstract final class Tv {
  static const side = 48.0, top = 27.0;
  static const railLeft = 32.0, railWidth = 64.0, railOpen = 236.0;

  /// Where a page begins; its content starts [ring] further in, so a focused
  /// card at the very left still has room for its ring.
  static const page = 104.0, ring = 12.0;
  static const move = Duration(milliseconds: 170);
  static const reveal = Duration(milliseconds: 240);
  static const hold = Duration(milliseconds: 450);
}

/// A focus node a page can find again by [tag].
class TvNode extends FocusNode {
  String tag;
  TvNode(this.tag) : super(debugLabel: 'tv $tag');
}

/// The tag of the item that gets the focus when a page or panel first opens.
const tvEntry = 'entry';

bool isSelectKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.gameButtonA;

TraversalDirection? arrowOf(LogicalKeyboardKey key) => switch (key) {
  LogicalKeyboardKey.arrowUp => TraversalDirection.up,
  LogicalKeyboardKey.arrowDown => TraversalDirection.down,
  LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
  LogicalKeyboardKey.arrowRight => TraversalDirection.right,
  _ => null,
};

/// Anything the remote can reach. OK selects it; holding OK, or the Menu
/// button, opens its menu. Focused, it grows a little, gets a ring in the
/// accent colour and scrolls to the middle of the screen.
class TvFocusable extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback? onSelect, onMenu;

  /// How long OK, a finger or the mouse stays down for [onMenu]. Longer than
  /// usual, and the Menu button does nothing here.
  final Duration hold;

  /// Uses an arrow itself, as a progress bar does. False lets the focus move.
  final bool Function(TraversalDirection direction)? onMove;
  final ValueChanged<bool>? onFocus;

  /// Finds this item again; see [tvEntry].
  final String tag;
  final double radius, scale;
  final bool ring, round;

  /// Filled with the accent colour, so the ring takes another one.
  final bool filled;
  final String? label;
  final bool? selected;

  const TvFocusable({
    super.key,
    required this.builder,
    this.onSelect,
    this.onMenu,
    this.hold = Tv.hold,
    this.onMove,
    this.onFocus,
    this.tag = '',
    this.radius = 14,
    this.scale = 1.05,
    this.ring = true,
    this.round = false,
    this.filled = false,
    this.label,
    this.selected,
  });

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  late final TvNode _node = TvNode(widget.tag);
  bool _focused = false;
  Timer? _hold;

  @override
  void didUpdateWidget(TvFocusable old) {
    super.didUpdateWidget(old);
    _node.tag = widget.tag;
  }

  @override
  void dispose() {
    _hold?.cancel();
    _node.dispose();
    super.dispose();
  }

  void _onFocus(bool focused) {
    if (!mounted) return;
    if (!focused) {
      _hold?.cancel();
      _hold = null;
    }
    setState(() => _focused = focused);
    widget.onFocus?.call(focused);
    if (focused) _reveal();
  }

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_focused) return;
    unawaited(
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: BreezeTokens.motion(context, Tv.reveal),
        curve: Curves.easeOutCubic,
      ),
    );
  });

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Keys of a text field inside belong to that field.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (isSelectKey(key)) {
      if (event is KeyDownEvent) {
        if (widget.onMenu == null) {
          widget.onSelect?.call();
        } else {
          _hold?.cancel();
          _hold = Timer(widget.hold, () {
            _hold = null;
            widget.onMenu?.call();
          });
        }
      } else if (event is KeyUpEvent && _hold != null) {
        _hold!.cancel();
        _hold = null;
        widget.onSelect?.call();
      }
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.contextMenu &&
        widget.onMenu != null &&
        widget.hold == Tv.hold) {
      if (event is KeyDownEvent) widget.onMenu!();
      return KeyEventResult.handled;
    }
    final direction = arrowOf(key);
    if (direction != null && (widget.onMove?.call(direction) ?? false)) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    final reduced = BreezeTokens.isReducedMotion(context);
    final duration = BreezeTokens.motion(context, Tv.move);
    final radius = BorderRadius.circular(widget.round ? 999 : widget.radius);
    return Focus(
      focusNode: _node,
      onFocusChange: (_) => _onFocus(_node.hasFocus),
      onKeyEvent: _onKey,
      child: Semantics(
        button: widget.onSelect != null,
        label: widget.label,
        selected: widget.selected,
        focusable: true,
        focused: _focused,
        onTap: widget.onSelect,
        child: RawGestureDetector(
          // Some televisions come with a remote that points like a mouse.
          behavior: HitTestBehavior.opaque,
          gestures: {
            if (widget.onSelect != null)
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (it) => it.onTap = () {
                      _node.requestFocus();
                      widget.onSelect!();
                    },
                  ),
            if (widget.onMenu != null)
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    () => LongPressGestureRecognizer(
                      duration: widget.hold == Tv.hold ? null : widget.hold,
                    ),
                    (it) => it.onLongPress = widget.onMenu,
                  ),
          },
          child: AnimatedScale(
            duration: duration,
            curve: Curves.easeOutCubic,
            scale: _focused && !reduced ? widget.scale : 1,
            child: !widget.ring
                ? widget.builder(context, _focused)
                : AnimatedContainer(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      boxShadow: _focused
                          ? [
                              BoxShadow(
                                color: palette.accent.withValues(alpha: 0.34),
                                blurRadius: 18,
                                // Not under a see-through button.
                                blurStyle: BlurStyle.outer,
                              ),
                            ]
                          : const [],
                    ),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(
                        color: _focused
                            ? widget.filled
                                  ? palette.ink
                                  : palette.accent
                            : palette.accent.withValues(alpha: 0),
                        width: 3,
                      ),
                    ),
                    child: widget.builder(context, _focused),
                  ),
          ),
        ),
      ),
    );
  }
}

/// A column of a page. Left and Right cross from one to the next even when
/// nothing lies at the same height; Up and Down stay inside.
class TvRegion extends StatelessWidget {
  final Widget child;
  const TvRegion({super.key, required this.child});

  @override
  Widget build(BuildContext context) => child;
}

/// Where the remote can go inside [scope]: laid out and not hidden.
List<FocusNode> _stops(FocusScopeNode scope) => [
  for (final n in scope.traversalDescendants)
    if (n is TvNode && n.context != null && !n.rect.isEmpty && n.rect.isFinite)
      n,
];

FocusNode? tvTagged(FocusScopeNode scope, String tag) =>
    _stops(scope).where((n) => (n as TvNode).tag == tag).firstOrNull;

/// Gives [scope] the focus: to where it was before, to the item nearest to
/// [near], to the entry, or to the first item. False if it has none.
bool tvEnter(FocusScopeNode scope, {Rect? near}) {
  final stops = _stops(scope);
  if (stops.isEmpty) return false;
  final before = scope.focusedChild;
  FocusNode? to = before != null && stops.contains(before) ? before : null;
  if (to == null && near != null) {
    to = stops.reduce(
      (a, b) =>
          (a.rect.center - near.center).distance <=
              (b.rect.center - near.center).distance
          ? a
          : b,
    );
  }
  to ??= stops.where((n) => (n as TvNode).tag == tvEntry).firstOrNull;
  to ??= stops.reduce(
    (a, b) =>
        a.rect.top < b.rect.top - 4 ||
            (a.rect.top - b.rect.top).abs() <= 4 && a.rect.left <= b.rect.left
        ? a
        : b,
  );
  to.requestFocus();
  return true;
}

/// After a panel swaps what it shows: to its entry, once that is laid out.
/// Without this the focus would go to whatever now lies where it was.
void tvStartOver(BuildContext context) {
  final scope = FocusScope.of(context);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (scope.context == null) return;
    tvTagged(scope, tvEntry)?.requestFocus();
  });
}

/// Moves the focus one step inside [scope]. False when there is nothing that
/// way, so the shell can go to the rail or stay.
///
/// Flutter's own rules jump to another row at the end of a row, and lose
/// their way between lists that build their items only when they are near.
bool tvMove(FocusScopeNode scope, TraversalDirection direction) {
  final stops = _stops(scope);
  final from = stops.where((n) => n.hasPrimaryFocus).firstOrNull;
  if (from == null) return tvEnter(scope);
  final here = from.rect;
  ScrollableState? list(FocusNode n) =>
      Scrollable.maybeOf(n.context!, axis: Axis.vertical);
  TvRegion? region(FocusNode n) =>
      n.context!.findAncestorWidgetOfExactType<TvRegion>();
  final mine = region(from);
  final others = [
    for (final n in stops)
      if (n != from) n,
  ];
  double gap(double a1, double a2, double b1, double b2) =>
      math.max(0, math.max(a1 - b2, b1 - a2));

  if (direction == TraversalDirection.left ||
      direction == TraversalDirection.right) {
    final left = direction == TraversalDirection.left;
    final beyond = [
      for (final n in others)
        if (left
            ? n.rect.right < here.center.dx && n.rect.center.dx < here.left
            : n.rect.left > here.center.dx && n.rect.center.dx > here.right)
          n,
    ];
    double away(FocusNode n) =>
        left ? here.left - n.rect.right : n.rect.left - here.right;
    int byDistance(FocusNode a, FocusNode b) {
      final d = away(a) - away(b);
      return d.abs() > 4
          ? d.sign.toInt()
          : (a.rect.center.dy - here.center.dy).abs().compareTo(
              (b.rect.center.dy - here.center.dy).abs(),
            );
    }

    bool level(FocusNode n) {
      final shared =
          math.min(n.rect.bottom, here.bottom) - math.max(n.rect.top, here.top);
      return shared > 0.3 * math.min(n.rect.height, here.height);
    }

    var found = [
      for (final n in beyond)
        if (identical(region(n), mine) && level(n)) n,
    ]..sort(byDistance);
    if (found.isEmpty && mine != null) {
      // The next column: what was used there last, or what is nearest.
      found =
          [
            for (final n in beyond)
              if (region(n) case final r? when !identical(r, mine)) n,
          ]..sort(
            (a, b) => gap(
              a.rect.top,
              a.rect.bottom,
              here.top,
              here.bottom,
            ).compareTo(gap(b.rect.top, b.rect.bottom, here.top, here.bottom)),
          );
    }
    if (found.isEmpty) return false;
    found.first.requestFocus();
    return true;
  }

  final up = direction == TraversalDirection.up;
  final beyond = [
    for (final n in others)
      if (identical(region(n), mine) &&
          (up
              ? n.rect.bottom < here.center.dy + 1 &&
                    n.rect.center.dy < here.top
              : n.rect.top > here.center.dy - 1 &&
                    n.rect.center.dy > here.bottom))
        n,
  ];
  final group = list(from);
  var pool = [
    for (final n in beyond)
      if (group == null || list(n) == group) n,
  ];
  if (pool.isEmpty && group != null) {
    // The next row is not built yet, or only words are left to scroll to.
    final p = group.position;
    if (up ? p.extentBefore > 1 : p.extentAfter > 1) {
      final to = p.pixels + (up ? -220 : 220);
      unawaited(
        p.animateTo(
          to.clamp(p.minScrollExtent, p.maxScrollExtent),
          duration: Tv.reveal,
          curve: Curves.easeOutCubic,
        ),
      );
      return true;
    }
    pool = beyond;
  }
  if (pool.isEmpty) return false;
  double away(FocusNode n) =>
      up ? here.top - n.rect.bottom : n.rect.top - here.bottom;
  final near = pool.reduce((a, b) => away(a) <= away(b) ? a : b).rect;
  final row = [
    for (final n in pool)
      if (up ? n.rect.bottom > near.center.dy : n.rect.top < near.center.dy) n,
  ];
  // From something wide, such as a song in a list, to the first of a row of
  // buttons; otherwise, as from a keyboard's space bar, to what is straight
  // above or below.
  double across(FocusNode n) => here.width > math.max(300, 2 * n.rect.width)
      ? (n.rect.left - here.left).abs()
      : (n.rect.center.dx - here.center.dx).abs();
  row.sort((a, b) {
    final d =
        gap(a.rect.left, a.rect.right, here.left, here.right) -
        gap(b.rect.left, b.rect.right, here.left, here.right);
    return d.abs() > 1 ? d.sign.toInt() : across(a).compareTo(across(b));
  });
  row.first.requestFocus();
  return true;
}
