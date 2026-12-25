import 'package:flutter/material.dart';
import 'ui_controller.dart';

/// Exposes [BreezeUiController] to the widgets below and rebuilds them when it
/// changes. Scopes may be nested: one that is not [awake] keeps its widgets as
/// they are, and brings them up to date once it wakes.
class BreezeScope extends InheritedWidget {
  final BreezeUiController controller;
  final bool awake;

  const BreezeScope({
    super.key,
    required this.controller,
    this.awake = true,
    required super.child,
  });

  static BreezeUiController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BreezeScope>()?.controller;

  static BreezeUiController of(BuildContext context) {
    final ui = maybeOf(context);
    assert(ui != null, 'BreezeScope not found in widget tree');
    return ui!;
  }

  @override
  bool updateShouldNotify(BreezeScope old) => controller != old.controller;

  @override
  InheritedElement createElement() => _BreezeScopeElement(this);
}

class _BreezeScopeElement extends InheritedElement {
  _BreezeScopeElement(BreezeScope super.widget) {
    widget.controller.addListener(_changed);
  }

  @override
  BreezeScope get widget => super.widget as BreezeScope;

  bool _missed = false;
  _BreezeScopeElement? _outer;

  /// Within one that sleeps, all sleep. Waking, it rebuilds those within.
  bool get _awake => widget.awake && (_outer?._awake ?? true);

  void _findOuter() {
    _outer = null;
    visitAncestorElements((e) {
      if (e is _BreezeScopeElement) _outer = e;
      return _outer == null;
    });
  }

  @override
  void mount(Element? parent, Object? newSlot) {
    super.mount(parent, newSlot);
    _findOuter();
  }

  @override
  void activate() {
    super.activate();
    _findOuter();
  }

  void _changed() {
    _missed = true;
    if (_awake) markNeedsBuild();
  }

  @override
  void update(BreezeScope newWidget) {
    if (widget.controller != newWidget.controller) {
      widget.controller.removeListener(_changed);
      newWidget.controller.addListener(_changed);
    }
    super.update(newWidget);
  }

  @override
  Widget build() {
    if (_missed && _awake) {
      _missed = false;
      notifyClients(widget);
    }
    return super.build();
  }

  @override
  void unmount() {
    widget.controller.removeListener(_changed);
    super.unmount();
  }
}

/// A page that stays in the tree with its scroll position and text while
/// another is open. It costs nothing until then: it neither rebuilds nor
/// animates. One that still shows behind something else [moves] on.
class SleepingPage extends StatefulWidget {
  final bool awake, moves;
  final Widget child;
  const SleepingPage({
    super.key,
    required this.awake,
    this.moves = false,
    required this.child,
  });

  @override
  State<SleepingPage> createState() => _SleepingPageState();
}

class _SleepingPageState extends State<SleepingPage> {
  late Widget _page = widget.child;
  ThemeData? _theme;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.awake) _page = widget.child;
    // Colours fade over many pictures; a hidden page skips that too.
    if (widget.awake || _theme == null) _theme = theme;
    return TickerMode(
      enabled: widget.awake || widget.moves,
      child: BreezeScope(
        controller: BreezeScope.of(context),
        awake: widget.awake,
        child: Theme(data: _theme!, child: RepaintBoundary(child: _page)),
      ),
    );
  }
}

/// Rebuilds [builder] when what [select] picks changes, as the song plays on.
/// The rest of the window is not told about every step of the music, because
/// that would rebuild all of it many times a second.
class PlaybackProgress extends StatefulWidget {
  final Object? Function(BreezeUiController ui) select;
  final Widget Function(BuildContext context, BreezeUiController ui) builder;

  const PlaybackProgress({
    super.key,
    this.select = halfSeconds,
    required this.builder,
  });

  /// Often enough for a time and a progress bar.
  static Object? halfSeconds(BreezeUiController ui) =>
      ui.playback.position.inMilliseconds ~/ 500;

  @override
  State<PlaybackProgress> createState() => _PlaybackProgressState();
}

class _PlaybackProgressState extends State<PlaybackProgress> {
  BreezeUiController? _ui;
  Object? _value;
  bool _awake = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context);
    _awake = TickerMode.valuesOf(context).enabled;
    if (ui == _ui) return;
    _ui?.progress.removeListener(_moved);
    _ui = ui..progress.addListener(_moved);
  }

  void _moved() {
    if (_awake && widget.select(_ui!) != _value) setState(() {});
  }

  @override
  void dispose() {
    _ui?.progress.removeListener(_moved);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _value = widget.select(_ui!);
    final child = widget.builder(context, _ui!);
    if (widget.select != PlaybackProgress.halfSeconds) return child;
    // Set apart, so each step paints and describes only this, not the window.
    return RepaintBoundary(
      child: Semantics(container: true, explicitChildNodes: true, child: child),
    );
  }
}
