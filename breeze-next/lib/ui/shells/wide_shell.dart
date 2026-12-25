import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../src/models.dart';
import '../components/playlist_menu.dart';
import '../components/glass_tabs.dart';
import '../components/artwork_box.dart';
import '../components/big_player.dart';
import '../components/floating_player_pill.dart';
import '../components/remote_banner.dart';
import '../components/station_widgets.dart';
import '../components/chapter_widgets.dart';
import '../components/profile_avatar.dart';
import '../components/synced_lyrics_view.dart';
import '../components/unified_queue_view.dart';
import '../i18n/i18n.dart';
import '../screens/detail_screen.dart';
import '../screens/home_screen.dart';
import '../screens/library_screen.dart';
import '../screens/podcasts_screen.dart';
import '../screens/radio_screen.dart';
import '../screens/quran_screen.dart';
import '../screens/replay_screen.dart';
import '../screens/search_screen.dart';
import '../screens/settings_screen.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/glass_backdrop.dart';
import '../theme/breeze_brand.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// Desktop wide shell (`>= 840 px`):
/// - Compact left sidebar (`Home`, `Search`, `Library`, `Downloads`, `Playlists`)
///   with `Breeze Together` in header.
/// - Edge-to-edge main canvas with transparent Clear Glass floating bottom pill.
/// - Tabbed right-hand panel (`Player | Queue | Lyrics`) keeping Breeze's
///   player controls always within one click.
/// - Click-cover Full/Immersive Player overlay + keyboard shortcuts.
class BreezeWideShell extends StatefulWidget {
  final bool loadNetworkImage;

  const BreezeWideShell({super.key, this.loadNetworkImage = true});

  @override
  State<BreezeWideShell> createState() => _BreezeWideShellState();
}

class _BreezeWideShellState extends State<BreezeWideShell> {
  final GlassBackdrop _behindPill = GlassBackdrop();
  final FocusNode _searchFocus = FocusNode();

  /// On the Search page the field has the keyboard from the start, so typing
  /// just works, accents included. It stays quiet until something is typed;
  /// until then Space and the arrows still control the music.
  final ValueNotifier<bool> _searchQuiet = ValueNotifier(true);
  bool _onSearch = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context);
    final onSearch =
        ui.route == BreezeRoute.search &&
        ui.activeSheet == null &&
        !ui.bigPlayerOpen;
    if (onSearch == _onSearch) return;
    _onSearch = onSearch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || onSearch != _onSearch) return;
      if (!onSearch) {
        // Or typing elsewhere would land in a hidden field.
        _searchFocus.unfocus();
      } else if (!_typing) {
        _searchQuiet.value = true;
        _searchFocus.requestFocus();
      }
    });
  }

  void _openSearch() {
    BreezeScope.of(context).setRoute(BreezeRoute.search);
    _searchQuiet.value = false;
    _searchFocus.requestFocus();
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _searchQuiet.dispose();
    super.dispose();
  }

  /// True while a text field owns the keyboard (Space / arrows type there).
  bool get _typing {
    if (_searchFocus.hasFocus && _searchQuiet.value) return false;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return false;
    return focused.widget is EditableText ||
        focused.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final width = MediaQuery.sizeOf(context).width;
    final showRightPanel = width >= 980;
    final rightWidth = width >= 1280 ? 316.0 : 276.0;
    final duration = BreezeTokens.motion(context, BreezeTokens.expandDuration);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          ui.handleEscape();
        },
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
          _openSearch();
        },
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () {
          ui.setRoute(BreezeRoute.settings);
        },
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          if (_typing) return KeyEventResult.ignored;
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.space && event is KeyDownEvent) {
            unawaited(ui.togglePlayPause());
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.slash && event is KeyDownEvent) {
            _openSearch();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowLeft) {
            unawaited(ui.seekBy(const Duration(seconds: -5)));
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowRight) {
            unawaited(ui.seekBy(const Duration(seconds: 5)));
            return KeyEventResult.handled;
          }
          // A click may have taken the keyboard away from the search field.
          final typed = event.character;
          final keys = HardwareKeyboard.instance;
          if (_onSearch &&
              !_searchFocus.hasFocus &&
              typed != null &&
              typed.trim().isNotEmpty &&
              typed.codeUnitAt(0) > 0x20 &&
              typed.codeUnitAt(0) != 0x7f &&
              !keys.isControlPressed &&
              !keys.isAltPressed &&
              !keys.isMetaPressed) {
            _searchQuiet.value = false;
            ui.updateSearch(query: ui.searchState.query + typed);
            _searchFocus.requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          key: const ValueKey('breeze-wide-shell'),
          backgroundColor: palette.canvas,
          body: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                children: [
                  // Left Sidebar
                  Container(
                    key: const ValueKey('wide-sidebar'),
                    width: 212,
                    decoration: BoxDecoration(
                      color: palette.sidebar,
                      border: Border(
                        right: BorderSide(color: palette.hairline),
                      ),
                    ),
                    padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: BreezeWordmark(
                                key: const ValueKey('sidebar-wordmark'),
                                palette: palette,
                                fontSize: 20,
                                onTap: () {
                                  ui.registerWordmarkTap();
                                  ui.setRoute(BreezeRoute.home);
                                },
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('sidebar-together-btn'),
                              onPressed: () =>
                                  ui.openSheet(BreezeSheetType.together),
                              icon: Icon(
                                Icons.groups_2_outlined,
                                size: 20,
                                color: ui.togetherActive
                                    ? palette.accent
                                    : palette.ink,
                              ),
                              tooltip: t('Breeze Together'),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _SidebarNav(
                          route: ui.route,
                          showMusic: ui.modeEnabled('music'),
                          showPodcasts: ui.modeEnabled('podcasts'),
                          showQuran: ui.modeEnabled('quran'),
                          showRadio: ui.modeEnabled('radio'),
                          onSelect: (route) {
                            if (route == BreezeRoute.downloads) {
                              ui.setLibrarySubView(LibrarySubView.downloaded);
                            }
                            ui.setRoute(route);
                          },
                        ),
                        const SizedBox(height: 16),
                        Divider(color: palette.hairline, height: 1),
                        const SizedBox(height: 6),
                        Padding(
                          padding: const EdgeInsets.only(left: 10, right: 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  t('Playlists'),
                                  style: TextStyle(
                                    color: palette.inkMuted,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              IconButton(
                                key: const ValueKey('sidebar-new-playlist'),
                                onPressed: () =>
                                    ui.openSheet(BreezeSheetType.newPlaylist),
                                icon: const Icon(Icons.add_rounded, size: 19),
                                color: palette.inkMuted,
                                tooltip: t('New playlist'),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 30,
                                  height: 30,
                                ),
                                style: IconButton.styleFrom(
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Expanded(
                          child: ListView(
                            key: const ValueKey('sidebar-playlists'),
                            // The window buttons' height is not a gap here.
                            padding: EdgeInsets.zero,
                            children: [
                              for (final f in ui.folders.folders) ...[
                                _SidebarPlaylist(
                                  key: ValueKey('sidebar-folder-${f.id}'),
                                  name: f.name,
                                  icon: f.open
                                      ? Icons.expand_more_rounded
                                      : Icons.chevron_right_rounded,
                                  palette: palette,
                                  onTap: () =>
                                      ui.setFolders(ui.folders.toggle(f.id)),
                                  onMenu: (_) =>
                                      ui.openFolderSheet(folder: f.id),
                                ),
                                if (f.open)
                                  for (final p in ui.folders.inside(
                                    f,
                                    ui.library.playlists,
                                  ))
                                    _SidebarPlaylist(
                                      name: p.name,
                                      indent: 22,
                                      palette: palette,
                                      onTap: () => ui.openPlaylist(p.id),
                                      onMenu: (at) => unawaited(
                                    showPlaylistMenu(context, ui, p, at),
                                  ),
                                    ),
                              ],
                              for (final p in ui.folders.loose(
                                ui.library.playlists,
                              ))
                                _SidebarPlaylist(
                                  name: p.name,
                                  palette: palette,
                                  onTap: () => ui.openPlaylist(p.id),
                                  onMenu: (at) => unawaited(
                                    showPlaylistMenu(context, ui, p, at),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Divider(color: palette.hairline, height: 1),
                        const SizedBox(height: 8),
                        _SidebarProfileFooter(
                          palette: palette,
                          loadNetworkImage: widget.loadNetworkImage,
                          onTap: () => ui.openSheet(BreezeSheetType.profile),
                        ),
                      ],
                    ),
                  ),
                  // Main Browse Canvas + Floating Clear Glass Bottom Player Pill
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        GlassSource(
                          backdrop: _behindPill,
                          child: Material(
                            color: palette.canvas,
                            child: Builder(
                              builder: (context) {
                                final activeIndex = switch (ui.route) {
                                  BreezeRoute.home => 0,
                                  BreezeRoute.search => 1,
                                  BreezeRoute.library => 2,
                                  BreezeRoute.downloads => 2,
                                  BreezeRoute.queue => 0,
                                  BreezeRoute.detail => 3,
                                  BreezeRoute.podcasts => 4,
                                  BreezeRoute.settings => 5,
                                  BreezeRoute.quran => 6,
                                  BreezeRoute.replay => 7,
                                  BreezeRoute.releases => 8,
                                  BreezeRoute.radio => 9,
                                };
                                final bottomInset =
                                    100.0 +
                                    MediaQuery.paddingOf(context).bottom +
                                    (ui.remote == null
                                        ? 0
                                        : BreezeRemoteBanner.height + 8);
                                final pages = <Widget>[
                                  BreezeHomeScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezeSearchScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    searchFocusNode: _searchFocus,
                                    quiet: _searchQuiet,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezeLibraryScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezeDetailScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezePodcastsScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezeSettingsScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                  ),
                                  BreezeQuranScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezeReplayScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezeReleasesScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                  BreezeRadioScreen(
                                    wide: true,
                                    bottomInset: bottomInset,
                                    loadNetworkImage: widget.loadNetworkImage,
                                  ),
                                ];
                                final pageDur = BreezeTokens.motion(
                                  context,
                                  const Duration(milliseconds: 220),
                                );
                                final reduced = BreezeTokens.isReducedMotion(
                                  context,
                                );
                                return Padding(
                                  // The window buttons sit over this column when
                                  // the player panel is hidden.
                                  padding: EdgeInsets.only(
                                    top: showRightPanel
                                        ? 0
                                        : MediaQuery.paddingOf(context).top,
                                  ),
                                  child: MediaQuery.removePadding(
                                    context: context,
                                    removeTop: true,
                                    child: IndexedStack(
                                      index: activeIndex,
                                      children: [
                                        for (var i = 0; i < pages.length; i++)
                                          AnimatedOpacity(
                                            duration: pageDur,
                                            curve: Curves.easeOutCubic,
                                            opacity: activeIndex == i
                                                ? 1.0
                                                : 0.0,
                                            child: AnimatedSlide(
                                              duration: pageDur,
                                              curve: Curves.easeOutCubic,
                                              offset:
                                                  (activeIndex == i || reduced)
                                                  ? Offset.zero
                                                  : const Offset(0, 0.015),
                                              child: SleepingPage(
                                                awake: activeIndex == i,
                                                child: pages[i],
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        // Floating Clear Glass bottom player pill
                        Positioned(
                          left: 20,
                          right: 20,
                          bottom: 16 + MediaQuery.paddingOf(context).bottom,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const BreezeRemoteBanner(
                                place: 'mini',
                                margin: EdgeInsets.only(bottom: 8),
                              ),
                              FloatingPlayerPill(
                                wide: true,
                                backdrop: _behindPill,
                                loadNetworkImage: widget.loadNetworkImage,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Tabbed Right-Hand Panel: Player | Queue | Lyrics
                  if (showRightPanel)
                    _DesktopRightPanel(
                      width: rightWidth,
                      loadNetworkImage: widget.loadNetworkImage,
                    ),
                ],
              ),
              // Full / Immersive Player Overlay
              IgnorePointer(
                ignoring: !ui.bigPlayerOpen,
                child: AnimatedOpacity(
                  duration: duration,
                  curve: BreezeTokens.springCurve,
                  opacity: ui.bigPlayerOpen ? 1 : 0,
                  child: AnimatedSlide(
                    duration: duration,
                    curve: BreezeTokens.springCurve,
                    offset:
                        ui.bigPlayerOpen ||
                            BreezeTokens.isReducedMotion(context)
                        ? Offset.zero
                        : const Offset(0, 0.04),
                    child: AnimatedScale(
                      duration: duration,
                      curve: BreezeTokens.springCurve,
                      scale:
                          ui.bigPlayerOpen ||
                              BreezeTokens.isReducedMotion(context)
                          ? 1.0
                          : 0.965,
                      child: ui.bigPlayerOpen
                          ? BreezeBigPlayer(
                              wide: true,
                              onClose: ui.closeBigPlayer,
                              loadNetworkImage: widget.loadNetworkImage,
                            )
                          : const SizedBox.shrink(),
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
}

class _DesktopRightPanel extends StatefulWidget {
  final double width;
  final bool loadNetworkImage;

  const _DesktopRightPanel({
    required this.width,
    required this.loadNetworkImage,
  });

  @override
  State<_DesktopRightPanel> createState() => _DesktopRightPanelState();
}

class _DesktopRightPanelState extends State<_DesktopRightPanel> {
  final GlassBackdrop _behindLyrics = GlassBackdrop();
  int _lastTabIndex = 0;
  int _slideDirection = 1;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final track = ui.currentTrack;
    final art = ui.artwork;
    final liked = track != null && ui.reactionFor(track.id) == Reaction.like;
    final disliked =
        track != null && ui.reactionFor(track.id) == Reaction.dislike;
    final downloaded = track != null && ui.isDownloaded(track.id);
    final tabIdx = ui.rightTab.index;
    if (tabIdx != _lastTabIndex) {
      _slideDirection = tabIdx > _lastTabIndex ? 1 : -1;
      _lastTabIndex = tabIdx;
    }
    final tabDur = BreezeTokens.motion(
      context,
      const Duration(milliseconds: 280),
    );
    final reduced = BreezeTokens.isReducedMotion(context);

    return AnimatedContainer(
      key: const ValueKey('wide-right-panel'),
      duration: BreezeTokens.motion(context, const Duration(milliseconds: 420)),
      curve: Curves.easeOutCubic,
      width: widget.width,
      decoration: art.ambientDecoration(
        themeMode: ui.themeMode,
        oledSubtleGlow: ui.oledAmbientGlow,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.hairline)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            14,
            14 + MediaQuery.paddingOf(context).top,
            14,
            14,
          ),
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: Column(
              children: [
                BreezeGlassTabs(
                  tabs: [
                    (RightPanelTab.player, t('Player'), 'right-tab-player'),
                    (RightPanelTab.queue, t('Queue'), 'right-tab-queue'),
                    (RightPanelTab.lyrics, t('Lyrics'), 'right-tab-lyrics'),
                  ],
                  selected: ui.rightTab,
                  onSelected: ui.setRightTab,
                  still: true,
                ),
                const SizedBox(height: 14),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: tabDur,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      if (reduced) {
                        return FadeTransition(opacity: animation, child: child);
                      }
                      final isIncoming =
                          child.key ==
                          ValueKey('right-pane-${ui.rightTab.name}');
                      final beginOffset = Offset(
                        (isIncoming ? 0.08 : -0.08) * _slideDirection,
                        0,
                      );
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: beginOffset,
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: switch (ui.rightTab) {
                      RightPanelTab.player => SingleChildScrollView(
                        key: const ValueKey('right-pane-player'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            GestureDetector(
                              onTap: () => ui.openBigPlayer(
                                region: BigPlayerRegion.cover,
                              ),
                              child: BreezeArtworkBox(
                                track: track,
                                backdrop: _behindLyrics,
                                borderRadius: 18,
                                loadNetworkImage: widget.loadNetworkImage,
                                overlay: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 10),
                                    child: GestureDetector(
                                      onTap: () =>
                                          ui.setRightTab(RightPanelTab.lyrics),
                                      child: BreezeGlassSurface(
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        backdrop: _behindLyrics,
                                        appearance: ui.glassAppearance,
                                        themeMode: ui.themeMode,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 5,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.lyrics_outlined,
                                              size: 14,
                                              color: palette.ink,
                                            ),
                                            const SizedBox(width: 5),
                                            Text(
                                              t('Lyrics'),
                                              style: TextStyle(
                                                color: palette.ink,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        track?.title ?? t('Nothing playing'),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: palette.ink,
                                          fontSize: 17,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.3,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        track == null ? 'Breeze' : ui.nowArtist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: palette.inkMuted,
                                          fontSize: 13,
                                        ),
                                      ),
                                      const LyricPeek(),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  onPressed: ui.toggleLike,
                                  icon: Icon(
                                    liked
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    size: 20,
                                    color: liked
                                        ? palette.likePink
                                        : palette.ink,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  tooltip: t('Like'),
                                ),
                                IconButton(
                                  onPressed: ui.toggleDislike,
                                  icon: Icon(
                                    disliked
                                        ? Icons.thumb_down_rounded
                                        : Icons.thumb_down_outlined,
                                    size: 19,
                                    color: disliked
                                        ? palette.likePink
                                        : palette.ink,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  tooltip: t('Dislike'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Text(
                                  ui.statusLabel,
                                  style: TextStyle(
                                    color: ui.isPlaying
                                        ? palette.playingGreen
                                        : palette.inkMuted,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    ui.qualityLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: palette.inkMuted,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                InkWell(
                                  onTap: () => ui.openSheet(BreezeSheetType.eq),
                                  borderRadius: BorderRadius.circular(999),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: ui.audioEnhancementActive
                                          ? palette.accent.withValues(
                                              alpha: 0.24,
                                            )
                                          : palette.ink.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: ui.audioEnhancementActive
                                            ? palette.accent.withValues(
                                                alpha: 0.55,
                                              )
                                            : palette.hairline,
                                      ),
                                    ),
                                    child: Text(
                                      t('EQ'),
                                      style: TextStyle(
                                        color: ui.audioEnhancementActive
                                            ? palette.accent
                                            : palette.ink,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            _RightPanelScrubber(palette: palette),
                          ],
                        ),
                      ),
                      RightPanelTab.queue => UnifiedQueueView(
                        key: const ValueKey('right-pane-queue'),
                        loadNetworkImage: widget.loadNetworkImage,
                      ),
                      RightPanelTab.lyrics => const SyncedLyricsView(
                        key: ValueKey('right-pane-lyrics'),
                      ),
                    },
                  ),
                ),
                const SizedBox(height: 10),
                Divider(color: palette.hairline, height: 1),
                const SizedBox(height: 6),
                // Full-width precision volume slider pinned above the quick tools
                Row(
                  children: [
                    IconButton(
                      key: const ValueKey('right-panel-mute'),
                      onPressed: ui.toggleMute,
                      icon: Icon(
                        ui.volume <= 0.001
                            ? Icons.volume_off_rounded
                            : ui.volume < 0.5
                            ? Icons.volume_down_rounded
                            : Icons.volume_up_rounded,
                        size: 18,
                        color: ui.volume <= 0.001
                            ? palette.inkMuted
                            : palette.ink,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      tooltip: ui.volume <= 0.001 ? t('Unmute') : t('Mute'),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3.5,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 11,
                          ),
                          activeTrackColor: palette.ink,
                          inactiveTrackColor: palette.ink.withValues(
                            alpha: 0.22,
                          ),
                          thumbColor: palette.ink,
                        ),
                        child: Slider(
                          key: const ValueKey('right-panel-volume'),
                          value: ui.volume,
                          onChanged: ui.setVolume,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${(ui.volume * 100).round()}%',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: palette.inkMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                // All Breeze quick tools pinned at bottom of right panel
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      onPressed: () => ui.openSheet(BreezeSheetType.playlist),
                      icon: Icon(
                        Icons.add_rounded,
                        color: palette.ink,
                        size: 19,
                      ),
                      tooltip: t('Add to playlist'),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                    ),
                    IconButton(
                      onPressed: () => ui.openSheet(BreezeSheetType.timer),
                      icon: Icon(
                        Icons.timer_outlined,
                        color: ui.sleepTimerLabel != 'Off'
                            ? palette.accent
                            : palette.ink,
                        size: 19,
                      ),
                      tooltip: t('Sleep timer'),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                    ),
                    Flexible(
                      child: InkWell(
                        onTap: () => ui.openSheet(BreezeSheetType.together),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: ui.togetherActive
                                ? palette.accent.withValues(alpha: 0.24)
                                : palette.ink.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.groups_2_outlined,
                                size: 15,
                                color: ui.togetherActive
                                    ? palette.accent
                                    : palette.ink,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  t('Breeze Together'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: ui.togetherActive
                                        ? palette.accent
                                        : palette.ink,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: ui.toggleDownload,
                      icon: Icon(
                        downloaded
                            ? Icons.download_done_rounded
                            : Icons.download_rounded,
                        color: downloaded ? palette.playingGreen : palette.ink,
                        size: 19,
                      ),
                      tooltip: t('Download'),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A playlist or folder in the sidebar. Right-clicking opens its menu.
class _SidebarPlaylist extends StatelessWidget {
  final String name;
  final IconData? icon;
  final double indent;
  final BreezePalette palette;
  final VoidCallback onTap;

  /// Called with the place of the click.
  final ValueChanged<Offset> onMenu;
  const _SidebarPlaylist({
    super.key,
    required this.name,
    required this.palette,
    required this.onTap,
    required this.onMenu,
    this.icon,
    this.indent = 0,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    onLongPress: () {
      final box = context.findRenderObject()! as RenderBox;
      onMenu(box.localToGlobal(box.size.center(Offset.zero)));
    },
    onSecondaryTapUp: (d) => onMenu(d.globalPosition),
    borderRadius: BorderRadius.circular(10),
    child: Padding(
      padding: EdgeInsets.fromLTRB(10 + indent, 8, 10, 8),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 17, color: palette.inkMuted),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.inkMuted,
                fontSize: 13,
                fontWeight: icon == null ? null : FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Sidebar navigation stack with a continuously sliding glass pill indicator
/// and subtle hover / active icon spring animations.
class _SidebarNav extends StatelessWidget {
  final BreezeRoute route;
  final bool showMusic, showPodcasts, showQuran, showRadio;
  final ValueChanged<BreezeRoute> onSelect;

  const _SidebarNav({
    required this.route,
    required this.showMusic,
    required this.showPodcasts,
    required this.showQuran,
    required this.showRadio,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final items = <(BreezeRoute, String, IconData, String)>[
      if (showMusic)
        (BreezeRoute.home, 'nav-home', Icons.home_rounded, t('Home')),
      (BreezeRoute.search, 'nav-search', Icons.search_rounded, t('Search')),
      (
        BreezeRoute.library,
        'nav-library',
        Icons.library_music_rounded,
        t('Library'),
      ),
      (
        BreezeRoute.downloads,
        'nav-downloads',
        Icons.download_done_rounded,
        t('Downloads'),
      ),
      if (showPodcasts)
        (
          BreezeRoute.podcasts,
          'nav-podcasts',
          Icons.podcasts_rounded,
          t('Podcasts'),
        ),
      if (showRadio)
        (BreezeRoute.radio, 'nav-radio', Icons.radio_rounded, t('Radio')),
      if (showQuran)
        (BreezeRoute.quran, 'nav-quran', Icons.nightlight_outlined, t('Quran')),
      (
        BreezeRoute.settings,
        'nav-settings',
        Icons.settings_rounded,
        t('Settings'),
      ),
    ];
    return BreezeGlassTabs.menu(
      tabs: [for (final (route, id, _, label) in items) (route, label, id)],
      icons: [for (final (_, _, icon, _) in items) icon],
      // Replay and Release Radar are pages of the Library.
      selected: route == BreezeRoute.replay || route == BreezeRoute.releases
          ? BreezeRoute.library
          : route,
      onSelected: onSelect,
    );
  }
}

class _RightPanelScrubber extends StatefulWidget {
  final BreezePalette palette;

  const _RightPanelScrubber({required this.palette});

  @override
  State<_RightPanelScrubber> createState() => _RightPanelScrubberState();
}

class _RightPanelScrubberState extends State<_RightPanelScrubber> {
  bool _showRemaining = false;

  static String _fmt(Duration d) {
    final secs = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => BreezeScope.of(context).isLive
      ? const SizedBox(height: 32, child: BreezeLiveBar())
      : PlaybackProgress(builder: _bar);

  Widget _bar(BuildContext context, BreezeUiController ui) {
    final p = widget.palette;
    final total = ui.totalDuration;
    final pos = ui.playback.position;
    final totalMs = total.inMilliseconds;
    final progress = totalMs > 0
        ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;
    final remaining = total > pos ? total - pos : Duration.zero;
    final rightLabel = totalMs <= 0
        ? '--:--'
        : (_showRemaining ? '-${_fmt(remaining)}' : _fmt(total));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 18,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              activeTrackColor: p.accent,
              inactiveTrackColor: p.ink.withValues(alpha: 0.22),
              thumbColor: p.accent,
            ),
            child: ChapterMarks(inset: 10, height: 3, child: Slider(
              value: progress,
              onChanged: totalMs > 0
                  ? (v) => unawaited(
                      ui.seekTo(Duration(milliseconds: (v * totalMs).round())),
                    )
                  : null,
            )),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _fmt(pos),
                style: TextStyle(
                  color: p.inkMuted,
                  fontSize: 11,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              GestureDetector(
                onTap: () => setState(() => _showRemaining = !_showRemaining),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Text(
                    rightLabel,
                    style: TextStyle(
                      color: p.inkMuted,
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SidebarProfileFooter extends StatefulWidget {
  final BreezePalette palette;
  final bool loadNetworkImage;
  final VoidCallback onTap;

  const _SidebarProfileFooter({
    required this.palette,
    required this.loadNetworkImage,
    required this.onTap,
  });

  @override
  State<_SidebarProfileFooter> createState() => _SidebarProfileFooterState();
}

class _SidebarProfileFooterState extends State<_SidebarProfileFooter> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final p = widget.palette;
    final name = ui.displayProfileName;
    final signedIn = ui.cloudUser != null;
    final subtitle = signedIn
        ? t('Breeze Cloud')
        : (name.isNotEmpty || ui.profileAvatarPath != null)
        ? t('Local profile')
        : t('Sign in or customize');
    final dur = BreezeTokens.motion(context, const Duration(milliseconds: 180));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        key: const ValueKey('sidebar-profile-btn'),
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: dur,
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: _hovered
                ? p.ink.withValues(alpha: 0.08)
                : p.ink.withValues(alpha: 0.03),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _hovered ? p.hairline : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              BreezeProfileAvatar(
                avatarPath: ui.profileAvatarPath,
                avatarUrl: ui.cloudAvatarUrl,
                displayName: name,
                size: 34,
                palette: p,
                loadNetworkImage: widget.loadNetworkImage,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name.isEmpty ? t('Profile') : name,
                      key: const ValueKey('sidebar-profile-name'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: signedIn ? p.accent : p.inkMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedOpacity(
                duration: dur,
                opacity: _hovered ? 0.9 : 0.4,
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: p.inkMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
