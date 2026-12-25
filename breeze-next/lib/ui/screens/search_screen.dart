import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../src/catalog.dart' show CatalogEntity, EntityKind, animeGenre;
import '../../src/models.dart';
import '../../src/search.dart';
import '../../src/youtube_extractor.dart';
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart';
import '../components/genre_card.dart';
import '../components/glass_menu.dart';
import '../components/glass_tabs.dart';
import '../components/search_suggestions.dart';
import '../components/swipe_actions.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/breeze_brand.dart';
import '../theme/glass_surface.dart';
import '../theme/tokens.dart';

/// The Search page. The bar stays at the top; below it are
/// - the genres as cards, until the bar is pressed,
/// - then what was opened and searched for before, and the choice between the
///   catalogue and the listener's own library,
/// - while typing, suggestions that float over the page,
/// - and the results as one list, with filters.
///
/// Words, filter, selection and scroll survive a visit to another page.
class BreezeSearchScreen extends StatefulWidget {
  final bool wide;
  final double bottomInset;
  final FocusNode? searchFocusNode;

  /// True while the field only waits for typing: it has the keyboard, but does
  /// not look like it. Null where there is no keyboard to wait for.
  final ValueNotifier<bool>? quiet;
  final bool loadNetworkImage;

  const BreezeSearchScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.searchFocusNode,
    this.quiet,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezeSearchScreen> createState() => _BreezeSearchScreenState();
}

class _BreezeSearchScreenState extends State<BreezeSearchScreen> {
  late final TextEditingController _textController;
  ScrollController? _scrollController;
  final _focus = FocusNode();
  bool _initialized = false;

  /// Show hidden cards stays out of the way until the page is pulled up past
  /// its end. [_pull] is how far that has been so far.
  bool _reveal = false;
  double _pull = 0;

  /// How tall the bar over the list is; right for one line until measured.
  double _barHeight = 60;

  void _pulled(double by) {
    if (_reveal || BreezeScope.of(context).hiddenCards.isEmpty) return;
    _pull += by;
    if (_pull < 60) return;
    setState(() => _reveal = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController!.hasClients) return;
      final end = _scrollController!.position.maxScrollExtent;
      _scrollController!.animateTo(
        end,
        duration: BreezeTokens.motion(
          context,
          const Duration(milliseconds: 220),
        ),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// What the list shows. Something else starts at its top.
  Object? _shown;

  static const _categories = <(String, Color)>[
    ('Pop', Color(0xFFDB2777)),
    ('Rock', Color(0xFFDC2626)),
    ('MPB & Pagode', Color(0xFFD97706)),
    ('Hip-Hop', Color(0xFF7C3AED)),
    ('Electronic', Color(0xFF0284C7)),
    ('Focus', Color(0xFF059669)),
    ('Acoustic', Color(0xFFEA580C)),
    ('Workout', Color(0xFF2563EB)),
  ];

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ui = BreezeScope.of(context);
    if (!_initialized) {
      _initialized = true;
      _textController.text = ui.searchState.query;
      _scrollController = ScrollController(
        initialScrollOffset: ui.searchState.scroll,
      );
    } else if (_textController.text != ui.searchState.query) {
      _textController.value = TextEditingValue(
        text: ui.searchState.query,
        selection: TextSelection.collapsed(offset: ui.searchState.query.length),
      );
    }
    final state = ui.searchState;
    final shows = (
      ui.searchOpen,
      state.query.trim(),
      state.scope,
      state.filter,
    );
    if (_shown != null && _shown != shows) {
      _reveal = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _toTop());
    }
    _shown = shows;
    if (ui.route == BreezeRoute.search && ui.takeSearchVisit()) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ready());
    }
  }

  void _toTop() {
    if (!mounted) return;
    final scroll = _scrollController!;
    if (scroll.hasClients && scroll.offset != 0) scroll.jumpTo(0);
  }

  /// At the top. On a phone nothing else happens until the bar is pressed; on
  /// a PC the window gives it the keyboard, and typing replaces what is there.
  void _ready() {
    if (!mounted) return;
    _toTop();
    if (widget.searchFocusNode == null) return;
    _textController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _textController.text.length,
    );
  }

  void _close() {
    _focus.unfocus();
    widget.quiet?.value = true;
    _textController.clear();
    BreezeScope.of(context).closeSearchBar();
  }

  void _clear() {
    _textController.clear();
    BreezeScope.of(context)
      ..openSearchBar()
      ..clearSuggestions()
      ..updateSearch(query: '', clearSelection: true);
  }

  @override
  void dispose() {
    _textController.dispose();
    _focus.dispose();
    _scrollController?.dispose();
    super.dispose();
  }

  /// The genres as cards, a row at a time so only those in view are drawn.
  List<Widget> _cards(BreezeUiController ui, bool radio) {
    final known = ui.genres.isNotEmpty, across = widget.wide ? 4 : 2;
    final hidden = ui.hiddenCards;
    void menu(String card, String title, Offset at) async {
      final picked = await showBreezeMenu(
        context,
        at: at,
        label: title,
        options: [(value: true, label: t('Hide card'), id: 'card-menu-hide')],
        icon: (_) => Icons.visibility_off_rounded,
      );
      if (picked != true) return;
      ui.setCardHidden(card, true);
      ui.showToast(
        t('Card hidden.'),
        action: (label: t('Undo'), run: () => ui.setCardHidden(card, false)),
      );
    }

    final cards = <Widget>[
      if (radio && !hidden.contains('radio'))
        GenreTile(
          id: 'search-radio',
          title: t('Live radio'),
          art: 'radio',
          onTap: () => ui.openRadioSearch(''),
          onMenu: (at) => menu('radio', t('Live radio'), at),
        ),
      if (!hidden.contains('anime'))
        GenreTile(
          id: 'search-anime',
          title: animeGenre.title,
          art: 'anime',
          onTap: () => ui.openEntity(animeGenre),
          onHold: ui.lookReady ? ui.askLook : null,
          onMenu: ui.lookReady
              ? null
              : (at) => menu('anime', animeGenre.title, at),
        ),
      if (known)
        for (final (i, genre) in ui.genres.indexed)
          if (!hidden.contains(genre.title))
            GenreTile(
              id: 'genre-tile-${genre.title}',
              title: genreName(genre.title),
              art: genreArt(genre.title),
              color: genre.color != 0
                  ? Color(genre.color | 0xFF000000)
                  : _categories[i % _categories.length].$2,
              onTap: () => ui.openEntity(genre),
              onMenu: (at) => menu(genre.title, genreName(genre.title), at),
            )
          else
            for (final (name, color) in _categories)
              if (!hidden.contains(name))
                GenreTile(
                  id: 'category-tile-$name',
                  title: genreName(name),
                  art: genreArt(name),
                  color: color,
                  onTap: () {
                    _textController.text = name;
                    ui.updateSearch(query: name);
                    ui.recordRecentSearch(name);
                  },
                  onMenu: (at) => menu(name, genreName(name), at),
                ),
    ];
    return [
      Text(
        known ? t('Moods & genres') : t('Browse Categories'),
        key: ValueKey(known ? 'search-genre-tiles' : 'search-category-tiles'),
        style: TextStyle(
          color: ui.palette.ink,
          fontSize: 17,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
      ),
      const SizedBox(height: 12),
      for (var i = 0; i < cards.length; i += across)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              for (var j = i; j < i + across; j++) ...[
                if (j > i) const SizedBox(width: 12),
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1.75,
                    child: j < cards.length ? cards[j] : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      if (hidden.isNotEmpty && _reveal)
        Center(
          child: TextButton.icon(
            key: const ValueKey('search-show-hidden-cards'),
            onPressed: ui.showHiddenCards,
            icon: const Icon(Icons.visibility_rounded, size: 18),
            label: Text(
              t('Show hidden cards ({count})', {'count': hidden.length}),
            ),
          ),
        ),
    ];
  }

  /// What was opened from here, with pictures, and then the words searched for.
  List<Widget> _before(BreezeUiController ui) {
    final palette = ui.palette, opened = ui.recentOpened;
    final titles = {
      for (final o in opened)
        (o is Track ? o.title : (o as CatalogEntity).title).toLowerCase(),
    };
    final words = ui.recentSearches
        .where((w) => !titles.contains(w.toLowerCase()))
        .take(8)
        .toList();
    if (opened.isEmpty && words.isEmpty) return const [];
    Widget forget(String id, VoidCallback onPressed) => IconButton(
      key: ValueKey('search-forget-$id'),
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.close_rounded, size: 18, color: palette.inkMuted),
      tooltip: t('Remove'),
    );
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              t('Recently searched'),
              key: const ValueKey('search-recent'),
              style: TextStyle(
                color: palette.ink,
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('search-clear-recent'),
            onPressed: ui.clearRecentSearches,
            child: Text(
              t('Clear'),
              style: TextStyle(
                color: palette.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      for (final o in opened)
        if (o is Track)
          _SearchResultRow(
            key: ValueKey('search-opened-${o.id}'),
            track: o,
            selected: false,
            isCurrent: ui.currentTrack?.id == o.id,
            isPlaying: ui.isPlaying,
            palette: palette,
            loadNetworkImage: widget.loadNetworkImage,
            onTap: () {
              _focus.unfocus();
              ui.recordOpened(o);
              unawaited(ui.playTrack(o));
            },
            onMore: () => ui.openContextMenu(o),
            trailing: forget(o.id, () => ui.removeOpened(o)),
          )
        else if (o is CatalogEntity)
          _EntityRow(
            key: ValueKey('search-opened-${o.id}'),
            entity: o,
            loadNetworkImage: widget.loadNetworkImage,
            onTap: () {
              _focus.unfocus();
              ui.openEntity(o);
            },
            trailing: forget(o.id, () => ui.removeOpened(o)),
          ),
      for (final (i, word) in words.indexed)
        InkWell(
          key: ValueKey('search-word-$i'),
          onTap: () {
            _focus.unfocus();
            widget.quiet?.value = true;
            ui
              ..updateSearch(query: word, clearSelection: true, scroll: 0)
              ..recordRecentSearch(word);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 46,
                  height: 40,
                  child: Icon(Icons.history_rounded, color: palette.inkMuted),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    word,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.ink, fontSize: 14),
                  ),
                ),
                forget('$i', () => ui.removeRecentSearch(word)),
              ],
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final state = ui.searchState;
    final hasQuery = state.query.trim().isNotEmpty;
    final parsedLink = hasQuery
        ? parseYouTubeUrl(state.query)
        : (video: null, playlist: null);
    final isYouTubeUrl =
        hasQuery &&
        RegExp(
          r'(?:https?://)?(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be)/',
          caseSensitive: false,
        ).hasMatch(state.query.trim()) &&
        (parsedLink.video != null || parsedLink.playlist != null);
    final radio = ui.modeEnabled('radio');
    final own = state.scope == Scope.library;
    final playlists = ui.searchedPlaylists();
    final filter = ui.searchFilter;
    final page = ui.filterPage(filter);
    // Either the bar was pressed, or the listener's own songs are shown.
    final open = ui.searchOpen || own;
    final items = own || hasQuery ? ui.searchItems() : const <Object>[];
    final loading = page?.loading ?? ui.searchLoading;
    final error = page == null ? ui.searchError : page.error;
    final edge = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    );

    // Readable over bright covers too, which grey is not.
    final overGlass = palette.ink.withValues(alpha: 0.8);

    // Stays in place; what is found scrolls on behind it.
    final top = <Widget>[
      Row(
        children: [
          Expanded(
            child: _BarGlass(
              radius: 14,
              child: _QuietField(
                quiet: widget.quiet,
                builder: (quiet) => TextField(
                  key: const ValueKey('search-input'),
                  showCursor: !quiet,
                  selectAllOnFocus: widget.quiet == null,
                  textInputAction: TextInputAction.search,
                  onTap: () {
                    widget.quiet?.value = false;
                    ui.openSearchBar();
                  },
                  onTapOutside: (_) {
                    widget.quiet?.value = true;
                    // Later, so what is being pressed is still there.
                    final asked = _textController.text;
                    Timer(const Duration(milliseconds: 300), () {
                      if (mounted && _textController.text == asked) {
                        ui.clearSuggestions();
                      }
                    });
                  },
                  controller: _textController,
                  focusNode: widget.searchFocusNode ?? _focus,
                  style: TextStyle(color: palette.ink, fontSize: 14),
                  onChanged: (value) {
                    widget.quiet?.value = false;
                    ui
                      ..openSearchBar()
                      ..updateSearch(query: value)
                      ..suggestFor(value);
                  },
                  onSubmitted: (value) {
                    ui.clearSuggestions();
                    final trimmed = value.trim();
                    if (ui.onImportLink != null &&
                        RegExp(
                          r'(?:https?://)?(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be)/',
                          caseSensitive: false,
                        ).hasMatch(trimmed)) {
                      final link = parseYouTubeUrl(trimmed);
                      if (link.video != null || link.playlist != null) {
                        unawaited(ui.importLink(trimmed));
                        return;
                      }
                    }
                    ui.updateSearch(query: value);
                    ui.recordRecentSearch(value);
                  },
                  decoration: InputDecoration(
                    hintText: own
                        ? t('Your Library')
                        : t('Artists, Songs, Links & More'),
                    hintStyle: TextStyle(color: overGlass),
                    prefixIcon: Icon(Icons.search_rounded, color: overGlass),
                    suffixIcon: hasQuery
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (own) _InLibrary(palette: palette),
                              IconButton(
                                key: const ValueKey('search-clear-input'),
                                onPressed: () {
                                  _clear();
                                  (widget.searchFocusNode ?? _focus)
                                      .requestFocus();
                                },
                                icon: Icon(
                                  Icons.cancel_rounded,
                                  size: 19,
                                  color: overGlass,
                                ),
                                tooltip: t('Clear search'),
                              ),
                            ],
                          )
                        : null,
                    // The glass behind it is the field's fill and edge.
                    filled: false,
                    border: edge,
                    enabledBorder: edge,
                    focusedBorder: quiet ? edge : null,
                    isDense: true,
                  ),
                ),
              ),
            ),
          ),
          // The way back to the genres.
          AnimatedSize(
            duration: BreezeTokens.motion(
              context,
              const Duration(milliseconds: 180),
            ),
            curve: Curves.easeOutCubic,
            alignment: Alignment.centerLeft,
            child: open || hasQuery
                ? Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: _BarGlass(
                      radius: 21,
                      child: IconButton(
                        key: const ValueKey('search-close'),
                        onPressed: _close,
                        style: IconButton.styleFrom(
                          fixedSize: const Size.square(42),
                          minimumSize: const Size.square(42),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: EdgeInsets.zero,
                        ),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: palette.ink,
                        ),
                        tooltip: t('Close search'),
                      ),
                    ),
                  )
                : const SizedBox(height: 42),
          ),
        ],
      ),
      if (open && !hasQuery) ...[
        const SizedBox(height: 10),
        BreezeGlassTabs(
          height: 40,
          tabs: [
            (Scope.catalog, t('Catalog'), 'search-scope-catalog'),
            (Scope.library, t('Library'), 'search-scope-library'),
          ],
          selected: state.scope,
          onSelected: (scope) {
            ui
              ..openSearchBar()
              ..updateSearch(scope: scope);
          },
        ),
      ] else if (hasQuery && !own && !isYouTubeUrl) ...[
        const SizedBox(height: 10),
        _Filters(selected: filter, onSelected: ui.setSearchFilter),
      ],
    ];
    final head = <Widget>[
      if (isYouTubeUrl && ui.onImportLink != null) ...[
        InkWell(
          key: const ValueKey('search-import-link'),
          onTap: () => unawaited(ui.importLink(state.query.trim())),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.accent.withValues(alpha: 0.40)),
            ),
            child: Row(
              children: [
                Icon(
                  parsedLink.playlist != null &&
                          !parsedLink.playlist!.startsWith('RD')
                      ? Icons.playlist_add_rounded
                      : Icons.play_circle_outline_rounded,
                  color: palette.accent,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        parsedLink.playlist != null &&
                                !parsedLink.playlist!.startsWith('RD')
                            ? t('Import YouTube playlist')
                            : t('Play YouTube link'),
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        state.query.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.inkMuted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward_rounded, color: palette.accent),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
      for (final p in playlists) ...[
        ListTile(
          key: ValueKey('search-playlist-${p.id}'),
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          leading: Icon(Icons.playlist_play_rounded, color: palette.accent),
          title: Text(
            p.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.ink),
          ),
          subtitle: Text(
            t('{count} tracks', {'count': p.tracks.length}),
            style: TextStyle(color: palette.inkMuted, fontSize: 12),
          ),
          trailing: Icon(Icons.chevron_right_rounded, color: palette.inkMuted),
          onTap: () {
            ui.clearSuggestions();
            ui.openPlaylist(p.id);
          },
        ),
        Divider(color: palette.hairline, height: 1),
      ],
      if (own && !hasQuery) ...[
        if (playlists.isEmpty && items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              t(
                'Like songs, add them to playlists, or download them to build your Library.',
              ),
              key: const ValueKey('search-library-empty'),
              style: TextStyle(color: palette.inkMuted, fontSize: 13.5),
            ),
          ),
      ] else if (!hasQuery) ...[
        ..._cards(ui, radio),
        if (open) ..._before(ui),
      ] else if (!own && items.isEmpty && (loading || error != null)) ...[
        CatalogStatus(
          loading: loading,
          error: error,
          onRetry: () => page == null
              ? ui.updateSearch(query: state.query)
              : ui.setSearchFilter(filter),
        ),
      ] else if (!isYouTubeUrl && items.isEmpty && playlists.isEmpty) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Text(
              t('No matches in {scope} for "{query}".', {
                'scope': own ? t('Library') : t('Catalog'),
                'query': state.query,
              }),
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.inkMuted, fontSize: 13),
            ),
          ),
        ),
      ],
    ];
    final rows = items;
    final songs = [
      for (final o in items)
        if (o is Track) o,
    ];
    final more = page?.hasMore ?? ui.searchHasMore;
    final side = widget.wide ? 28.0 : 16.0;
    // Built as they come into view: there may be hundreds of results.
    final list = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis != Axis.vertical) return false;
        // Scrolling the results means looking at them.
        if (notification is ScrollStartNotification &&
            notification.dragDetails != null) {
          ui.clearSuggestions();
        }
        if (notification is ScrollStartNotification) _pull = 0;
        // Pulled past the end: Android reports it, iPhone scrolls past it.
        if (notification is OverscrollNotification &&
            notification.dragDetails != null &&
            notification.overscroll > 0) {
          _pulled(notification.overscroll);
        } else if (notification is ScrollUpdateNotification &&
            notification.dragDetails != null &&
            (notification.scrollDelta ?? 0) > 0 &&
            notification.metrics.pixels >
                notification.metrics.maxScrollExtent) {
          _pulled(notification.scrollDelta!);
        } else if (_reveal && notification.metrics.extentAfter > 160) {
          setState(() => _reveal = false);
        }
        if (notification is ScrollEndNotification ||
            notification is ScrollUpdateNotification) {
          ui.updateSearch(scroll: notification.metrics.pixels);
          if (notification.metrics.extentAfter < 900) ui.searchMore();
        }
        return false;
      },
      child: Listener(
        // A mouse wheel does not drag, so it is counted here.
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent) return;
          final scroll = _scrollController!;
          if (scroll.hasClients && scroll.position.extentAfter < 1) {
            if (event.scrollDelta.dy > 0) _pulled(event.scrollDelta.dy);
          }
        },
        child: ListView.builder(
          key: const ValueKey('search-scroll'),
          // A page too short to scroll can still be pulled.
          physics: ui.hiddenCards.isEmpty
              ? null
              : const AlwaysScrollableScrollPhysics(),
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          // Starts below the bar and scrolls on behind it.
          padding: EdgeInsets.fromLTRB(
            side,
            _barHeight + 16,
            side,
            widget.bottomInset + 24,
          ),
          itemCount: head.length + rows.length + 1,
          itemBuilder: (context, i) {
            if (i < head.length) return head[i];
            i -= head.length;
            if (i == rows.length) {
              // A page shorter than the window is never scrolled.
              if (!own && rows.isNotEmpty && (more || page?.loading == true)) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) ui.searchMore();
                });
                return Padding(
                  key: const ValueKey('search-more'),
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: palette.accent,
                      ),
                    ),
                  ),
                );
              }
              return const SizedBox.shrink();
            }
            return switch (rows[i]) {
              final Track track => Column(
                key: ValueKey('search-row-${track.id}'),
                children: [
                  _SearchResultRow(
                    track: track,
                    selected: state.selection == track.id,
                    isCurrent: ui.currentTrack?.id == track.id,
                    isPlaying: ui.isPlaying,
                    palette: palette,
                    loadNetworkImage: widget.loadNetworkImage,
                    onTap: () {
                      ui.clearSuggestions();
                      ui.updateSearch(selection: track.id);
                      if (hasQuery) {
                        ui.recordRecentSearch(state.query);
                        ui.recordOpened(track);
                      }
                      unawaited(ui.playTrack(track, contextTracks: songs));
                    },
                    onMore: () => ui.openContextMenu(track),
                  ),
                  Divider(color: palette.hairline, height: 1),
                ],
              ),
              final CatalogEntity entity => Column(
                key: ValueKey('search-row-${entity.id}'),
                children: [
                  _EntityRow(
                    entity: entity,
                    loadNetworkImage: widget.loadNetworkImage,
                    onTap: () {
                      _focus.unfocus();
                      if (hasQuery) ui.recordRecentSearch(state.query);
                      ui.openEntity(entity);
                    },
                  ),
                  Divider(color: palette.hairline, height: 1),
                ],
              ),
              _ => const SizedBox.shrink(),
            };
          },
        ),
      ),
    );
    final keyboard = View.of(context).viewInsets.bottom > 0;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        fit: StackFit.expand,
        children: [
          list,
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: _Measured(
              onHeight: (height) {
                if (mounted && height != _barHeight) {
                  setState(() => _barHeight = height);
                }
              },
              child: Padding(
                key: const ValueKey('search-bar'),
                padding: EdgeInsets.fromLTRB(
                  side,
                  widget.wide ? 20 : 12,
                  side,
                  0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: top,
                ),
              ),
            ),
          ),
          Positioned(
            left: side,
            right: side,
            top: _barHeight + 8,
            child: SearchSuggestions(
              loadNetworkImage: widget.loadNetworkImage,
              onChosen: () => widget.quiet?.value = true,
              // Clear of the keyboard, or of the player.
              maxHeight: math.max(
                96,
                box.maxHeight -
                    _barHeight -
                    16 -
                    (keyboard ? 0 : widget.bottomInset),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The glass of the search bar: what scrolls behind it stays visible.
class _BarGlass extends StatelessWidget {
  const _BarGlass({required this.radius, required this.child});

  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return BreezeGlassSurface(
      borderRadius: BorderRadius.circular(radius),
      appearance: ui.glassAppearance,
      themeMode: ui.themeMode,
      liquid: true,
      // Blurred enough to read the words over covers and text.
      soften: true,
      child: child,
    );
  }
}

/// Tells how tall [child] is, after the first layout and whenever it changes.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) =>
      renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);

  ValueChanged<double> onHeight;
  double _told = -1;

  @override
  void performLayout() {
    super.performLayout();
    if (size.height == _told) return;
    final height = _told = size.height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onHeight(height);
    });
  }
}

class _SearchResultRow extends StatelessWidget {
  final Track track;
  final bool selected;
  final bool isCurrent;
  final bool isPlaying;
  final BreezePalette palette;
  final bool loadNetworkImage;
  final VoidCallback onTap;
  final VoidCallback onMore;

  /// Instead of the three dots.
  final Widget? trailing;

  const _SearchResultRow({
    super.key,
    this.trailing,
    required this.track,
    required this.selected,
    required this.isCurrent,
    required this.isPlaying,
    required this.palette,
    required this.loadNetworkImage,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final video = isMusicVideo(track);
    return SwipeActions(
      track: track,
      child: InkWell(
        key: ValueKey('search-result-${track.id}'),
        onTap: onTap,
        onLongPress: onMore,
        onSecondaryTap: onMore,
        child: Container(
          color: selected
              ? palette.accent.withValues(alpha: 0.12)
              : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: video ? 82 : 46,
                height: 46,
                child: BreezeArtworkBox(
                  track: track,
                  size: video ? null : 46,
                  decodeHeight: 180,
                  borderRadius: 9,
                  loadNetworkImage: loadNetworkImage,
                  overlay: isCurrent
                      ? Center(
                          child: BreezeSoundwaveBadge(
                            playing: isPlaying,
                            size: 24,
                          ),
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Row(
                      children: [
                        if (isExplicit(track)) _Explicit(palette: palette),
                        Flexible(
                          child: Text(
                            t(
                              video
                                  ? 'Music video · {artist}'
                                  : 'Song · {artist}',
                              {'artist': track.artist},
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.inkMuted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              trailing ??
                  IconButton(
                    onPressed: onMore,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      color: palette.inkMuted,
                    ),
                    tooltip: t('More options'),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuietField extends StatelessWidget {
  final ValueNotifier<bool>? quiet;
  final Widget Function(bool quiet) builder;
  const _QuietField({required this.quiet, required this.builder});

  @override
  Widget build(BuildContext context) => quiet == null
      ? builder(false)
      : ValueListenableBuilder(
          valueListenable: quiet!,
          builder: (_, value, _) => builder(value),
        );
}

/// `Album • Artist • 2024` as the catalogue says it, in the app's language.
String entityNote(CatalogEntity entity) {
  final about = [
    for (final part in entity.subtitle.split('•'))
      if (part.trim() case final p
          when p.isNotEmpty && parsePlays(p) == 0 && !_count.hasMatch(p))
        p,
  ];
  final said = about.firstOrNull;
  final typed = const {'Album', 'Single', 'EP', 'Playlist'}.contains(said);
  return switch (entity.kind) {
    EntityKind.artist => t('Artist'),
    EntityKind.album => [
      t(typed ? said! : 'Album'),
      ...about.skip(typed ? 1 : 0),
    ].join(' · '),
    _ => [t('Playlist'), ...about.skip(typed ? 1 : 0)].join(' · '),
  };
}

final _count = RegExp(
  r'^[\d.,]+[kmb]*\+? (?:songs?|tracks?)$',
  caseSensitive: false,
);

/// An artist, album or playlist among the results.
class _EntityRow extends StatelessWidget {
  final CatalogEntity entity;
  final bool loadNetworkImage;
  final VoidCallback onTap;

  /// Instead of the arrow.
  final Widget? trailing;
  const _EntityRow({
    super.key,
    required this.entity,
    required this.loadNetworkImage,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return InkWell(
      key: ValueKey('entity-${entity.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: Row(
          children: [
            EntityArtwork(
              entity: entity,
              size: 46,
              loadNetworkImage: loadNetworkImage,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entity.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    entityNote(entity),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.inkMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            trailing ??
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: palette.inkMuted,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _Explicit extends StatelessWidget {
  final BreezePalette palette;
  const _Explicit({required this.palette});

  @override
  Widget build(BuildContext context) => Semantics(
    label: t('Explicit'),
    child: ExcludeSemantics(
      child: Container(
        key: const ValueKey('search-explicit'),
        width: 14,
        height: 14,
        margin: const EdgeInsets.only(right: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: palette.inkMuted.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          'E',
          style: TextStyle(
            color: palette.ink,
            fontSize: 9,
            height: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );
}

/// Says that only the listener's own songs are searched; pressed, the same
/// words are searched in the catalogue.
class _InLibrary extends StatelessWidget {
  final BreezePalette palette;
  const _InLibrary({required this.palette});

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    return Tooltip(
      message: t('Search the catalog'),
      child: InkWell(
        key: const ValueKey('search-in-library'),
        borderRadius: BorderRadius.circular(99),
        onTap: () =>
            ui.updateSearch(query: ui.searchState.query, scope: Scope.catalog),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: palette.accent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            t('in Library'),
            style: TextStyle(
              color: palette.accent,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// One row, which scrolls sideways where it does not fit.
class _Filters extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onSelected;
  const _Filters({required this.selected, required this.onSelected});

  static const _names = {
    '': 'Top Results',
    'songs': 'Songs',
    'artists': 'Artists',
    'albums': 'Albums',
    'playlists': 'Playlists',
    'videos': 'Videos',
  };

  @override
  Widget build(BuildContext context) {
    final palette = BreezeScope.of(context).palette;
    return SizedBox(
      height: 34,
      child: SingleChildScrollView(
        key: const ValueKey('search-filters'),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final filter in BreezeUiController.searchFilters)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  button: true,
                  selected: filter == selected,
                  child: Builder(
                    builder: (chip) => Material(
                      color: filter == selected
                          ? palette.ink
                          : palette.surfaceElevated,
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: filter == selected
                              ? Colors.transparent
                              : palette.hairline,
                        ),
                      ),
                      child: InkWell(
                        key: ValueKey(
                          'search-filter-${filter.isEmpty ? 'top' : filter}',
                        ),
                        customBorder: const StadiumBorder(),
                        onTap: () {
                          onSelected(filter);
                          // One at the edge comes fully into view.
                          unawaited(
                            Scrollable.ensureVisible(
                              chip,
                              alignment: 0.5,
                              duration: BreezeTokens.motion(
                                chip,
                                const Duration(milliseconds: 220),
                              ),
                              curve: Curves.easeOutCubic,
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Center(
                            child: Text(
                              t(_names[filter]!),
                              style: TextStyle(
                                color: filter == selected
                                    ? palette.canvas
                                    : palette.ink,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
