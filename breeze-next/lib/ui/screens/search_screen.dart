import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../src/catalog.dart' show animeGenre;
import '../../src/models.dart';
import '../../src/youtube_extractor.dart';
import '../components/artwork_box.dart';
import '../components/catalog_widgets.dart';
import '../components/genre_card.dart';
import '../components/glass_tabs.dart';
import '../components/search_suggestions.dart';
import '../components/swipe_actions.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import '../theme/breeze_brand.dart';
import '../theme/tokens.dart';

/// Upgraded Apple Music-inspired Search screen:
/// - Colorful genre/category tiles in idle state.
/// - Focused input + segmented `Catalog | Library` scope toggle.
/// - Live suggestions while typing, with what was searched for before.
/// - Zero-loss round-trip preservation of query, scope, selection, and scroll.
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
    if (ui.route == BreezeRoute.search && ui.takeSearchVisit()) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ready());
    }
  }

  /// At the top, with what was typed selected, so typing replaces it.
  void _ready() {
    if (!mounted) return;
    final scroll = _scrollController!;
    if (scroll.hasClients) scroll.jumpTo(0);
    _textController.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _textController.text.length,
    );
    // On a PC the window gives it the keyboard.
    if (widget.searchFocusNode != null) return;
    _focus.requestFocus();
    if (_textController.text.isEmpty) BreezeScope.of(context).suggestFor('');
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
    final cards = <Widget>[
      if (radio)
        GenreTile(
          id: 'search-radio',
          title: t('Live radio'),
          art: 'radio',
          onTap: () => ui.openRadioSearch(''),
        ),
      GenreTile(
        id: 'search-anime',
        title: animeGenre.title,
        art: 'anime',
        onTap: () => ui.openEntity(animeGenre),
        onHold: ui.lookReady ? ui.askLook : null,
      ),
      if (known)
        for (final (i, genre) in ui.genres.indexed)
          GenreTile(
            id: 'genre-tile-${genre.title}',
            title: genre.title,
            art: genreArt(genre.title),
            color: genre.color != 0
                ? Color(genre.color | 0xFF000000)
                : _categories[i % _categories.length].$2,
            onTap: () => ui.openEntity(genre),
          )
      else
        for (final (name, color) in _categories)
          GenreTile(
            id: 'category-tile-$name',
            title: name,
            art: genreArt(name),
            color: color,
            onTap: () {
              _textController.text = name;
              ui.updateSearch(query: name);
              ui.recordRecentSearch(name);
            },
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
    final results = ui.filteredSearchResults();

    final radio = ui.modeEnabled('radio');
    final own = state.scope == Scope.library;
    final playlists = ui.searchedPlaylists();

    // Stays in place; only what is found scrolls.
    final top = <Widget>[
          Text(t('Search'), style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 12),
          // Search input
          _QuietField(quiet: widget.quiet, builder: (quiet) => TextField(
            key: const ValueKey('search-input'),
            showCursor: !quiet,
            selectAllOnFocus: widget.quiet == null,
            onTap: () {
              widget.quiet?.value = false;
              if (_textController.text.isEmpty) ui.suggestFor('');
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
              ui.updateSearch(query: value);
              ui.suggestFor(value);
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
              hintText: state.scope == Scope.library
                  ? t('Your Library')
                  : t('Artists, Songs, Links & More'),
              hintStyle: TextStyle(color: palette.inkMuted),
              prefixIcon: Icon(Icons.search_rounded, color: palette.inkMuted),
              suffixIcon: hasQuery
                  ? IconButton(
                      key: const ValueKey('search-clear-input'),
                      onPressed: () {
                        _textController.clear();
                        ui.updateSearch(query: '', clearSelection: true);
                        ui.suggestFor('');
                      },
                      icon: Icon(Icons.close_rounded, color: palette.inkMuted),
                      tooltip: t('Clear search'),
                    )
                  : null,
              filled: true,
              fillColor: palette.surfaceElevated,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: palette.hairline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: palette.hairline),
              ),
              focusedBorder: quiet
                  ? OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: palette.hairline),
                    )
                  : null,
              isDense: true,
            ),
          )),
          const SizedBox(height: 10),
          BreezeGlassTabs(
            height: 40,
            background: ShapeDecoration(
              color: palette.surfaceElevated,
              shape: StadiumBorder(side: BorderSide(color: palette.hairline)),
            ),
            tabs: [
              (Scope.catalog, t('Catalog'), 'search-scope-catalog'),
              (Scope.library, t('Library'), 'search-scope-library'),
            ],
            selected: state.scope,
            onSelected: (scope) {
              ui.clearSuggestions();
              ui.updateSearch(scope: scope);
            },
          ),
    ];
    final head = <Widget>[
          if (isYouTubeUrl && ui.onImportLink != null) ...[
            InkWell(
              key: const ValueKey('search-import-link'),
              onTap: () => unawaited(ui.importLink(state.query.trim())),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: palette.accent.withValues(alpha: 0.40),
                  ),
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
                            style: TextStyle(
                              color: palette.inkMuted,
                              fontSize: 12,
                            ),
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
          // Only a way there: the radio directory is asked on its own page.
          if (state.scope == Scope.catalog &&
              !isYouTubeUrl &&
              hasQuery &&
              ui.modeEnabled('radio')) ...[
            InkWell(
              key: const ValueKey('search-radio'),
              onTap: () => ui.openRadioSearch(state.query.trim()),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Row(
                  children: [
                    Icon(Icons.radio_rounded, size: 20, color: palette.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t('Search live radio for “{name}”', {
                          'name': state.query.trim(),
                        }),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.ink, fontSize: 13.5),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: palette.inkMuted,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (hasQuery &&
              state.scope == Scope.catalog &&
              ui.searchEntities.isNotEmpty) ...[
            EntityShelf(
              key: const ValueKey('search-entities'),
              title: t('Artists & albums'),
              entities: ui.searchEntities,
              wide: widget.wide,
              loadNetworkImage: widget.loadNetworkImage,
            ),
            const SizedBox(height: 16),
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
              trailing: Icon(
                Icons.chevron_right_rounded,
                color: palette.inkMuted,
              ),
              onTap: () {
                ui.clearSuggestions();
                ui.openPlaylist(p.id);
              },
            ),
            Divider(color: palette.hairline, height: 1),
          ],
          if (own && !hasQuery) ...[
            if (playlists.isEmpty && results.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  t('Like songs, add them to playlists, or download them to build your Library.'),
                  key: const ValueKey('search-library-empty'),
                  style: TextStyle(color: palette.inkMuted, fontSize: 13.5),
                ),
              ),
          ] else if (!hasQuery) ...[
            ..._cards(ui, radio),
          ] else if (state.scope == Scope.catalog &&
              results.isEmpty &&
              (ui.searchLoading || ui.searchError != null)) ...[
            CatalogStatus(
              loading: ui.searchLoading,
              error: ui.searchError,
              onRetry: () => ui.updateSearch(query: state.query),
            ),
          ] else if (results.isEmpty && playlists.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  t('No matches in {scope} for "{query}".', {
                    'scope': state.scope == Scope.library
                        ? t('Library')
                        : t('Catalog'),
                    'query': state.query,
                  }),
                  style: TextStyle(color: palette.inkMuted, fontSize: 13),
                ),
              ),
            ),
          ],
        ];
    final rows =
        own || hasQuery && (!ui.searchLoading || results.isNotEmpty)
        ? results
        : const <Track>[];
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
        if (notification is ScrollEndNotification ||
            notification is ScrollUpdateNotification) {
          ui.updateSearch(scroll: notification.metrics.pixels);
          if (notification.metrics.extentAfter < 900) ui.searchMore();
        }
        return false;
      },
      child: ListView.builder(
        key: const ValueKey('search-scroll'),
        controller: _scrollController,
        padding: EdgeInsets.fromLTRB(
          side,
          16,
          side,
          widget.bottomInset + 24,
        ),
        itemCount: head.length + rows.length + 1,
        itemBuilder: (context, i) {
          if (i < head.length) return head[i];
          i -= head.length;
          if (i == rows.length) {
            // A page shorter than the window is never scrolled.
            if (!own && rows.isNotEmpty && ui.searchHasMore) {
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
          final track = rows[i];
          return Column(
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
                  if (hasQuery) ui.recordRecentSearch(state.query);
                  unawaited(ui.playTrack(track, contextTracks: results));
                },
                onMore: () => ui.openContextMenu(track),
              ),
              Divider(color: palette.hairline, height: 1),
            ],
          );
        },
      ),
    );
    final keyboard = View.of(context).viewInsets.bottom > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, widget.wide ? 20 : 12, side, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: top,
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              fit: StackFit.expand,
              children: [
                list,
                Positioned(
                  left: side,
                  right: side,
                  top: 8,
                  child: SearchSuggestions(
                    loadNetworkImage: widget.loadNetworkImage,
                    onChosen: () => widget.quiet?.value = true,
                    // Clear of the keyboard, or of the player.
                    maxHeight: math.max(
                      96,
                      box.maxHeight - 16 - (keyboard ? 0 : widget.bottomInset),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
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

  const _SearchResultRow({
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
    return SwipeActions(track: track, child: InkWell(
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
            BreezeArtworkBox(
              track: track,
              size: 46,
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
                  Text(
                    t('Song · {artist}', {'artist': track.artist}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.inkMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onMore,
              icon: Icon(Icons.more_horiz_rounded, color: palette.inkMuted),
              tooltip: t('More options'),
            ),
          ],
        ),
      ),
    ));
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
