import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/artwork_box.dart';
import '../components/update_notice.dart'
    show phoneUpdateAction, phoneUpdateText;
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/phone_actions.dart';
import '../state/phone_updates.dart';
import '../state/ui_controller.dart';
import '../theme/breeze_brand.dart';
import '../theme/glass_backdrop.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';
import '../tv/tv_browse.dart';
import '../tv/tv_focus.dart';
import '../tv/tv_library.dart';
import '../tv/tv_modes.dart';
import '../tv/tv_now_playing.dart';
import '../tv/tv_panels.dart';
import '../tv/tv_radio.dart';
import '../tv/tv_search.dart';
import '../tv/tv_settings.dart';
import '../tv/tv_widgets.dart';

/// What pages and panels ask of the shell around them.
class TvShellScope extends InheritedWidget {
  final BreezeTvShellState shell;
  const TvShellScope({super.key, required this.shell, required super.child});

  static BreezeTvShellState of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TvShellScope>()!.shell;

  @override
  bool updateShouldNotify(TvShellScope old) => shell != old.shell;
}

/// One of several things to choose from, in a panel of its own.
class TvChoice {
  final String title;
  final String? subtitle;
  final List<({String id, String label, bool selected, VoidCallback run})>
  options;

  /// Back closed it with nothing chosen.
  final VoidCallback? onBack;
  const TvChoice(this.title, this.options, {this.subtitle, this.onBack});
}

/// Breeze on a television: a rail on the left, pages with large covers, Now
/// Playing over the whole screen and panels above it, all for a remote.
///
/// Each page, panel and the rail is a focus scope of its own that remembers
/// where the focus was. [BreezeTvShellState._guard] makes sure that something
/// on the topmost of them always has it.
class BreezeTvShell extends StatefulWidget {
  final bool loadNetworkImage;
  const BreezeTvShell({super.key, this.loadNetworkImage = true});

  @override
  State<BreezeTvShell> createState() => BreezeTvShellState();
}

class BreezeTvShellState extends State<BreezeTvShell> {
  final _behindRail = GlassBackdrop();
  final _rail = FocusScopeNode(debugLabel: 'tv rail');
  final _player = FocusScopeNode(debugLabel: 'tv player');
  final _sheet = FocusScopeNode(debugLabel: 'tv sheet');
  final _choices = FocusScopeNode(debugLabel: 'tv choice');
  final Map<BreezeRoute, FocusScopeNode> _pages = {};

  /// Lets a page close what it opened, before Back leaves the page.
  final Map<BreezeRoute, bool Function()> pageBack = {};

  late BreezeUiController _ui;
  TvChoice? _choice;
  bool _railOpen = false, _covered = false, _guarding = false;
  bool _touched = false;
  Rect? _last;

  /// Runs while Now Playing is open and the remote rests.
  Timer? _idle;
  static const idleAfter = Duration(seconds: 30);

  /// Now Playing shows only the lyrics or only the cover.
  final ValueNotifier<bool> fullPlayer = ValueNotifier(false);

  static const _routes = {
    BreezeRoute.home,
    BreezeRoute.search,
    BreezeRoute.library,
    BreezeRoute.podcasts,
    BreezeRoute.quran,
    BreezeRoute.radio,
    BreezeRoute.replay,
    BreezeRoute.settings,
    BreezeRoute.detail,
  };

  /// Phone and PC have pages a television shows elsewhere.
  BreezeRoute get _route => switch (_ui.route) {
    BreezeRoute.downloads => BreezeRoute.library,
    BreezeRoute.queue || BreezeRoute.releases => BreezeRoute.home,
    final r => r,
  };

  FocusScopeNode _page(BreezeRoute route) => _pages.putIfAbsent(
    route,
    () => FocusScopeNode(debugLabel: 'tv ${route.name}'),
  );

  bool get _sheetOpen =>
      _ui.activeSheet != null || _ui.contextMenuTrack != null;

  /// Where the focus may be: only in what lies on top.
  List<FocusScopeNode> get _open => _ui.lookScope != null
      ? [_ui.lookScope!]
      : _choice != null
      ? [_choices]
      : _sheetOpen
      ? [_sheet]
      : _ui.bigPlayerOpen
      ? [_player]
      : [_page(_route), _rail];

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_focusMoved);
    HardwareKeyboard.instance.addHandler(_anyKey);
    // A TV box has little memory to spare for covers out of sight.
    PaintingBinding.instance.imageCache.maximumSizeBytes = 56 << 20;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ui = BreezeScope.of(context);
    if (_updates != _ui.phoneUpdates) {
      _updates?.removeListener(_offerUpdate);
      _updates = _ui.phoneUpdates?..addListener(_offerUpdate);
    }
    _offerUpdate();
    if (!_ui.bigPlayerOpen) {
      fullPlayer.value = false;
      _idle?.cancel();
      _idle = null;
    } else if (_idle == null) {
      _rest();
    }
    _guard();
  }

  @override
  void dispose() {
    _updates?.removeListener(_offerUpdate);
    FocusManager.instance.removeListener(_focusMoved);
    HardwareKeyboard.instance.removeHandler(_anyKey);
    _idle?.cancel();
    for (final scope in [_rail, _player, _sheet, _choices, ..._pages.values]) {
      scope.dispose();
    }
    fullPlayer.dispose();
    super.dispose();
  }

  // ---- Focus ----
  /// Sees every key, also those a button keeps for itself.
  bool _anyKey(KeyEvent _) {
    if (_ui.bigPlayerOpen) _rest();
    return false;
  }

  /// Left alone, Now Playing goes back to Play/Pause: one OK then pauses.
  /// Panels stay as they are, and the full view pauses with OK anyway.
  void _rest() {
    _idle?.cancel();
    _idle = Timer(idleAfter, () {
      if (!mounted || !_ui.bigPlayerOpen || fullPlayer.value) return;
      if (_sheetOpen || _choice != null) return;
      tvTagged(_player, tvEntry)?.requestFocus();
    });
  }

  void _focusMoved() {
    final node = FocusManager.instance.primaryFocus;
    if (node is TvNode && node.context != null) _last = node.rect;
    if (mounted && _rail.hasFocus != _railOpen) {
      setState(() => _railOpen = _rail.hasFocus);
    }
    _guard();
  }

  /// After each picture: if the focus is nowhere the remote can use it, takes
  /// it back to where it was, or to the nearest item.
  void _guard() {
    // Until the first key, the focus waits where the page wants it: covers
    // arrive after the page itself.
    if (!_touched) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _touched || !_page(_route).hasFocus) return;
        final entry = tvTagged(_page(_route), tvEntry);
        if (entry != null && !entry.hasFocus) entry.requestFocus();
      });
    }
    if (_guarding) return;
    _guarding = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _guarding = false;
      if (!mounted) return;
      final open = _open, node = FocusManager.instance.primaryFocus;
      if (node != null &&
          node is! FocusScopeNode &&
          open.any(node.ancestors.contains)) {
        return;
      }
      final inside = open.where((s) => s.hasFocus).firstOrNull;
      final scope = inside ?? open.first;
      if (!tvEnter(scope, near: inside == null ? null : _last)) {
        // Nothing to focus yet; keys must still arrive here.
        if (!scope.hasPrimaryFocus) scope.requestFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _toRail() {
    final here = tvTagged(_rail, _railTag);
    here != null ? here.requestFocus() : tvEnter(_rail);
  }

  String get _railTag => switch (_route) {
    BreezeRoute.podcasts || BreezeRoute.quran => 'rail-home',
    BreezeRoute.detail => 'rail-${_ui.detail?.returnRoute.name ?? 'home'}',
    final r => 'rail-${r.name}',
  };

  void toPage() {
    // The page may only appear with the next picture.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_sheetOpen && !_ui.bigPlayerOpen) tvEnter(_page(_route));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _go(BreezeRoute route) {
    if (route == BreezeRoute.home) route = _ui.homeRoute;
    _ui.setRoute(route);
    toPage();
  }

  /// Music, Podcasts or Quran; the focus stays on the switch.
  void setMode(BreezeRoute route) {
    _ui.setRoute(route);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted)
        tvTagged(_page(_route), TvModes.tagOf(route))?.requestFocus();
    });
  }

  // ---- Panels ----
  void choose(TvChoice choice) => setState(() {
    _choice = choice;
    _guard();
  });

  void closeChoice() {
    if (_choice == null) return;
    setState(() => _choice = null);
    _guard();
  }

  // ---- Updates ----
  PhoneUpdates? _updates;

  /// What was asked last, so that nothing is asked twice.
  (UpdatePhase, String)? _asked;

  /// Asks about a newer Breeze, once nothing else is open and nobody types.
  void _offerUpdate() {
    // Whatever comes of a download is news again.
    if (_updates?.running ?? false) _asked = null;
    if (!_mayAsk) return;
    // The shell may be building right now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mayAsk) return;
      final updates = _updates!, action = phoneUpdateAction(updates);
      _asked = (updates.phase, updates.version);
      choose(
        TvChoice(phoneUpdateText(updates), [
          (
            id: 'update',
            label: action.label,
            selected: true,
            run: () {
              final downloads = updates.phase != UpdatePhase.ready;
              action.run();
              if (downloads) {
                _ui.showToast(
                  t('You can leave Breeze. The download continues.'),
                );
              }
            },
          ),
          (id: 'later', label: t('Later'), selected: false, run: updates.later),
        ], onBack: updates.later),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _mayAsk {
    final updates = _updates;
    return updates != null &&
        updates.noticed &&
        !updates.running &&
        _asked != (updates.phase, updates.version) &&
        _choice == null &&
        !_sheetOpen &&
        !_ui.bigPlayerOpen &&
        _ui.opening == null &&
        _ui.lookScope == null &&
        _route != BreezeRoute.search &&
        // There the update has a row of its own.
        _route != BreezeRoute.settings;
  }

  // ---- Keys ----
  static const _step = Duration(seconds: 10);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    _touched = true;
    final key = event.logicalKey;
    // Handled here, a media button works before anything has played. Its
    // release must stay here too, or Android would act on that as well.
    final media = <LogicalKeyboardKey, void Function()>{
      LogicalKeyboardKey.mediaPlayPause: () => unawaited(_ui.togglePlayPause()),
      LogicalKeyboardKey.mediaPlay: () {
        if (!_ui.isPlaying) unawaited(_ui.togglePlayPause());
      },
      LogicalKeyboardKey.mediaPause: () {
        if (_ui.isPlaying) unawaited(_ui.togglePlayPause());
      },
      LogicalKeyboardKey.mediaStop: () {
        if (_ui.isPlaying) unawaited(_ui.togglePlayPause());
      },
      LogicalKeyboardKey.mediaTrackNext: () => unawaited(_ui.nextTrack()),
      LogicalKeyboardKey.mediaTrackPrevious: () =>
          unawaited(_ui.previousTrack()),
      LogicalKeyboardKey.mediaFastForward: () => unawaited(_ui.seekBy(_step)),
      LogicalKeyboardKey.mediaRewind: () => unawaited(_ui.seekBy(-_step)),
    }[key];
    if (media != null) {
      final repeats =
          key == LogicalKeyboardKey.mediaFastForward ||
          key == LogicalKeyboardKey.mediaRewind;
      if (event is KeyDownEvent || event is KeyRepeatEvent && repeats) media();
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.contextMenu) {
      final track = _ui.currentTrack;
      if (event is KeyDownEvent && track != null && !_sheetOpen) {
        _ui.openContextMenu(track);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.gameButtonStart) {
      if (event is KeyDownEvent && !_sheetOpen && _choice == null) {
        if (_ui.bigPlayerOpen) {
          _ui.closeBigPlayer();
        } else if (_ui.currentTrack != null) {
          _ui.openBigPlayer();
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent && !back()) _ui.onLeave?.call();
      return KeyEventResult.handled;
    }
    final direction = arrowOf(key);
    if (direction == null) return KeyEventResult.ignored;
    final open = _open;
    final scope = open.where((s) => s.hasFocus).firstOrNull ?? open.first;
    if (scope == _rail && direction == TraversalDirection.right) {
      tvEnter(_page(_route));
    } else if (!tvMove(scope, direction) &&
        direction == TraversalDirection.left &&
        scope == _page(_route)) {
      _toRail();
    }
    return KeyEventResult.handled;
  }

  /// Back closes what is on top: typing, a choice, a panel, the full lyrics,
  /// Now Playing, then a page. Then it goes to the rail, and there it warns
  /// once before Breeze goes to the background with the music playing on.
  /// False means now is that time.
  bool back() {
    if (_ui.closeLook()) return true;
    if (TvField.leave()) return true;
    if (_choice case final choice?) {
      closeChoice();
      choice.onBack?.call();
      return true;
    }
    if (!_sheetOpen && _ui.bigPlayerOpen && fullPlayer.value) {
      fullPlayer.value = false;
      return true;
    }
    if (!_sheetOpen && !_ui.bigPlayerOpen && !_rail.hasFocus) {
      if (pageBack[_route]?.call() ?? false) return true;
    }
    if (_sheetOpen || _ui.bigPlayerOpen || !_rail.hasFocus) {
      if (_ui.handleEscape()) return true;
      _toRail();
      return true;
    }
    return _ui.backToExit();
  }

  // ---- Pictures ----
  Widget _content(BreezeRoute route) => switch (route) {
    BreezeRoute.search => TvSearch(loadNetworkImage: widget.loadNetworkImage),
    BreezeRoute.library => TvLibrary(loadNetworkImage: widget.loadNetworkImage),
    BreezeRoute.podcasts => TvPodcasts(
      loadNetworkImage: widget.loadNetworkImage,
    ),
    BreezeRoute.quran => TvQuran(loadNetworkImage: widget.loadNetworkImage),
    BreezeRoute.radio => TvRadio(loadNetworkImage: widget.loadNetworkImage),
    BreezeRoute.replay => TvReplay(loadNetworkImage: widget.loadNetworkImage),
    BreezeRoute.settings => const TvSettings(),
    BreezeRoute.detail => TvDetail(loadNetworkImage: widget.loadNetworkImage),
    _ => TvHome(loadNetworkImage: widget.loadNetworkImage),
  };

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final route = _route;
    _page(route);
    final playerOpen = ui.bigPlayerOpen;
    if (!playerOpen) _covered = false;
    return TvShellScope(
      shell: this,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          key: const ValueKey('breeze-tv-shell'),
          backgroundColor: palette.canvas,
          // The television's keyboard must not squeeze the page behind it.
          resizeToAvoidBottomInset: false,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Asleep and not even drawn while Now Playing covers it.
              Offstage(
                offstage: _covered,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GlassSource(
                      backdrop: _behindRail,
                      child: TickerMode(
                        enabled: !playerOpen && !_sheetOpen && _choice == null,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            TvAmbient(strength: 0.5),
                            for (final r in _routes)
                              if (_pages[r] case final scope?)
                                Positioned(
                                  key: ValueKey('tv-page-${r.name}'),
                                  left: Tv.page,
                                  top: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: Offstage(
                                    offstage: r != route,
                                    child: SleepingPage(
                                      awake: r == route && !_covered,
                                      child: FocusScope(
                                        node: scope,
                                        child: _content(r),
                                      ),
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                    _TvRail(
                      scope: _rail,
                      open: _railOpen,
                      here: _railTag,
                      backdrop: _behindRail,
                      loadNetworkImage: widget.loadNetworkImage,
                      onGo: _go,
                    ),
                  ],
                ),
              ),
              TvLayer(
                open: playerOpen,
                onCovered: () => setState(() => _covered = ui.bigPlayerOpen),
                builder: (context) => FocusScope(
                  node: _player,
                  child: TickerMode(
                    enabled: !_sheetOpen && _choice == null,
                    child: TvNowPlaying(
                      full: fullPlayer,
                      loadNetworkImage: widget.loadNetworkImage,
                    ),
                  ),
                ),
              ),
              TvPanelLayer(
                key: const ValueKey('tv-sheet-layer'),
                scope: _sheet,
                panel: _sheetOpen
                    ? TvSheet.of(ui, loadNetworkImage: widget.loadNetworkImage)
                    : null,
              ),
              TvPanelLayer(
                key: const ValueKey('tv-choice-layer'),
                scope: _choices,
                panel: switch (_choice) {
                  final choice? => TvPanel(
                    key: const ValueKey('tv-choice'),
                    title: choice.title,
                    subtitle: choice.subtitle,
                    child: TvOptions(choice: choice, onDone: closeChoice),
                  ),
                  null => null,
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The colours of the cover, washed over the page.
class TvAmbient extends StatelessWidget {
  final double strength;
  const TvAmbient({super.key, this.strength = 1});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return RepaintBoundary(
      child: AnimatedContainer(
        duration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 700),
        ),
        decoration: ui.artwork.ambientDecoration(
          themeMode: ui.themeMode,
          oledSubtleGlow: ui.oledAmbientGlow,
        ),
        foregroundDecoration: BoxDecoration(
          color: ui.palette.canvas.withValues(alpha: 1 - strength),
        ),
      ),
    );
  }
}

/// Something that covers the whole screen and rises softly.
class TvLayer extends StatefulWidget {
  final bool open;
  final VoidCallback onCovered;
  final WidgetBuilder builder;
  const TvLayer({
    super.key,
    required this.open,
    required this.onCovered,
    required this.builder,
  });

  @override
  State<TvLayer> createState() => _TvLayerState();
}

class _TvLayerState extends State<TvLayer> with SingleTickerProviderStateMixin {
  late final _anim =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 300),
        reverseDuration: const Duration(milliseconds: 220),
      )..addStatusListener((status) {
        if (status.isCompleted) widget.onCovered();
        if (status.isDismissed && mounted) setState(() {});
      });
  late final _curve = CurvedAnimation(
    parent: _anim,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  void _run() {
    if (widget.open) {
      BreezeTokens.isReducedMotion(context)
          ? _anim.value = 1
          : unawaited(_anim.forward());
    } else if (!_anim.isDismissed) {
      BreezeTokens.isReducedMotion(context)
          ? _anim.value = 0
          : unawaited(_anim.reverse());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.open && _anim.isDismissed) _later();
  }

  @override
  void didUpdateWidget(TvLayer old) {
    super.didUpdateWidget(old);
    if (old.open != widget.open) _later();
  }

  // Finishing at once would rebuild the shell while it builds.
  void _later() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _run();
  });

  @override
  void dispose() {
    _curve.dispose();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !widget.open && _anim.isDismissed
      ? const SizedBox.shrink()
      : FadeTransition(
          opacity: _curve,
          child: RepaintBoundary(child: widget.builder(context)),
        );
}

/// The menu on the left: only pictures until the remote enters it.
class _TvRail extends StatelessWidget {
  final FocusScopeNode scope;
  final bool open, loadNetworkImage;
  final String here;
  final GlassBackdrop backdrop;
  final ValueChanged<BreezeRoute> onGo;
  const _TvRail({
    required this.scope,
    required this.open,
    required this.here,
    required this.backdrop,
    required this.loadNetworkImage,
    required this.onGo,
  });

  static const _items = [
    (BreezeRoute.home, Icons.home_rounded, 'Home'),
    (BreezeRoute.search, Icons.search_rounded, 'Search'),
    (BreezeRoute.library, Icons.library_music_rounded, 'Library'),
    (BreezeRoute.radio, Icons.radio_rounded, 'Radio'),
    (BreezeRoute.replay, Icons.auto_awesome_rounded, 'Replay'),
  ];

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final track = ui.currentTrack;
    final radius = BorderRadius.circular(26);

    Widget item(
      String id,
      Widget icon,
      String label,
      VoidCallback onSelect, {
      String? note,
    }) {
      final current = id == here;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: TvFocusable(
          key: ValueKey('tv-$id'),
          tag: id,
          scale: 1,
          radius: 18,
          label: note == null ? label : '$label, $note',
          selected: current ? true : null,
          onSelect: onSelect,
          builder: (context, focused) => ExcludeSemantics(
            child: Container(
              height: 46,
              decoration: BoxDecoration(
                color: focused
                    ? palette.ink.withValues(alpha: 0.14)
                    : current
                    ? palette.ink.withValues(alpha: 0.08)
                    : null,
                borderRadius: BorderRadius.circular(18),
              ),
              // Laid out for the open rail, so opening it moves no word.
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: Tv.railOpen - 16,
                  maxWidth: Tv.railOpen - 16,
                  child: Row(
                    children: [
                      SizedBox(
                        width: Tv.railWidth - 16,
                        child: Center(
                          child: IconTheme(
                            data: IconThemeData(
                              size: 24,
                              color: current || focused
                                  ? palette.accent
                                  : palette.ink,
                            ),
                            child: icon,
                          ),
                        ),
                      ),
                      if (open)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 6, right: 12),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TvText(label, size: 16.5),
                                if (note != null)
                                  TvText.small(note, size: 12.5),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return AnimatedPositioned(
      duration: BreezeTokens.motion(context, const Duration(milliseconds: 220)),
      curve: Curves.easeOutCubic,
      left: Tv.railLeft,
      top: Tv.top,
      bottom: Tv.top,
      width: open ? Tv.railOpen : Tv.railWidth,
      child: Stack(
        key: const ValueKey('tv-rail'),
        fit: StackFit.expand,
        children: [
          // Closed, the rail lies beside the page over nothing but colour.
          BreezeGlassSurface(
            borderRadius: radius,
            appearance: ui.glassAppearance,
            themeMode: ui.themeMode,
            liquid: true,
            soften: true,
            still: !open,
            backdrop: open ? backdrop : null,
            child: const SizedBox.expand(),
          ),
          FocusScope(
            node: scope,
            child: Column(
              children: [
                const SizedBox(height: 10),
                TvFocusable(
                  key: const ValueKey('tv-rail-wordmark'),
                  tag: 'rail-wordmark',
                  scale: 1,
                  radius: 14,
                  label: 'Breeze',
                  onSelect: ui.registerWordmarkTap,
                  builder: (context, _) => SizedBox(
                    height: 38,
                    child: Center(
                      child: open
                          // The rail is still narrow while it opens.
                          ? ClipRect(
                              child: OverflowBox(
                                minWidth: 0,
                                maxWidth: Tv.railOpen,
                                child: BreezeWordmark(
                                  palette: palette,
                                  fontSize: 23,
                                  animateOnHover: false,
                                ),
                              ),
                            )
                          : BreezeWind(color: palette.accent, size: 38),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      for (final (route, icon, label) in _items)
                        if (route != BreezeRoute.radio ||
                            ui.modeEnabled('radio'))
                        item(
                          'rail-${route.name}',
                          Icon(icon),
                          t(label),
                          () => onGo(route),
                        ),
                      item(
                        'rail-together',
                        Icon(
                          Icons.groups_2_rounded,
                          color: ui.togetherActive
                              ? palette.playingGreen
                              : null,
                        ),
                        t('Breeze Together'),
                        () => ui.openSheet(BreezeSheetType.together),
                        note: ui.togetherActive
                            ? t('{count} listening', {
                                'count': ui.togetherCount,
                              })
                            : null,
                      ),
                      item(
                        'rail-settings',
                        const Icon(Icons.settings_rounded),
                        t('Settings'),
                        () => onGo(BreezeRoute.settings),
                      ),
                    ],
                  ),
                ),
                if (track != null)
                  item(
                    'rail-playing',
                    BreezeArtworkBox(
                      track: track,
                      size: 36,
                      borderRadius: 9,
                      loadNetworkImage: loadNetworkImage,
                      overlay: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.32),
                        child: Center(
                          child: BreezeSoundwaveBadge(
                            playing: ui.isPlaying,
                            size: 22,
                          ),
                        ),
                      ),
                    ),
                    t('Now Playing'),
                    ui.openBigPlayer,
                    note: track.title,
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
