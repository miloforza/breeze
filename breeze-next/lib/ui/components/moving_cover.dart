import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import '../../src/models.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/tokens.dart';

/// Shows a clip over and over without sound. [onReady] when it has a picture.
/// It follows [playing] by itself: a hidden window builds nothing any more.
/// Set by the host, as each system plays video its own way.
typedef MovingCoverView =
    Widget Function(File file, {
      required ValueListenable<bool> playing,
      required VoidCallback onReady,
    });

/// Lies over a still cover and fades in when the album has a moving one.
/// Nothing is fetched, decoded or drawn while it cannot be seen.
class MovingCover extends StatefulWidget {
  final Track? track;
  const MovingCover({super.key, required this.track});

  @override
  State<MovingCover> createState() => _MovingCoverState();
}

class _MovingCoverState extends State<MovingCover>
    with WidgetsBindingObserver {
  File? _file;
  String _for = '';
  bool _ready = false, _seen = true, _wanted = false;
  final _playing = ValueNotifier(false);
  Timer? _soon;

  /// Songs that are only skipped past ask for nothing.
  static const _wait = Duration(milliseconds: 900);
  static const _waitKept = Duration(milliseconds: 250);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seen = _visible(WidgetsBinding.instance.lifecycleState);
  }

  static bool _visible(AppLifecycleState? s) =>
      s == null ||
      s == AppLifecycleState.resumed ||
      s == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _seen = _visible(state);
    _playing.value = _seen && _wanted;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _soon?.cancel();
    _playing.dispose();
    super.dispose();
  }

  void _look(BreezeUiController ui, Track? track) {
    final id = track?.id ?? '';
    if (id == _for) return;
    final opened = _for.isEmpty;
    _for = id;
    _soon?.cancel();
    final kept = track == null ? null : ui.movingCoverKept?.call(track);
    // The next song of the same album: it simply goes on.
    if (kept != null && kept.path == _file?.path) return;
    _file = null;
    _ready = false;
    final find = ui.onFindMovingCover;
    if (track == null || find == null) return;
    if (kept != null && opened) {
      _file = kept;
      return;
    }
    _soon = Timer(kept == null ? _wait : _waitKept, () async {
      final file = await find(track);
      if (mounted && _for == id && file != null) setState(() => _file = file);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), view = ui.movingCoverView;
    final shown = TickerMode.valuesOf(context).enabled;
    if (!ui.movingCovers ||
        view == null ||
        BreezeTokens.isReducedMotion(context)) {
      _look(ui, null);
      return const SizedBox.shrink();
    }
    if (shown) _look(ui, widget.track);
    final file = _file;
    if (file == null || !shown) {
      _ready = false;
      return const SizedBox.shrink();
    }
    _wanted = ui.isPlaying;
    if (_playing.value != (_seen && _wanted)) {
      // Its listener may not change anything while this builds.
      scheduleMicrotask(() {
        if (mounted) _playing.value = _seen && _wanted;
      });
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          opacity: _ready ? 1 : 0,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOut,
          child: RepaintBoundary(
            key: ValueKey('moving-cover-${file.path}'),
            child: view(
              file,
              playing: _playing,
              onReady: () {
                if (mounted && !_ready) setState(() => _ready = true);
              },
            ),
          ),
        ),
      ),
    );
  }
}
