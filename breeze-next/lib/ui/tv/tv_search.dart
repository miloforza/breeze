import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/models.dart';
import '../../src/search.dart';
import '../components/genre_card.dart';
import '../i18n/genre_names.dart';
import '../i18n/i18n.dart';
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'tv_browse.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// Letters on the left, what they find on the right. The television's own
/// keyboard, and with it voice typing, is one press away.
class TvSearch extends StatefulWidget {
  final bool loadNetworkImage;
  const TvSearch({super.key, required this.loadNetworkImage});

  @override
  State<TvSearch> createState() => _TvSearchState();
}

class _TvSearchState extends State<TvSearch> {
  final _text = TextEditingController();
  Timer? _soon;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final query = BreezeScope.of(context).searchState.query;
    if (_text.text != query && _soon == null) _text.text = query;
  }

  @override
  void dispose() {
    _soon?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _set(String query, {bool now = false}) {
    final ui = BreezeScope.of(context);
    if (_text.text != query) {
      _text.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
    setState(() {});
    _soon?.cancel();
    void send() {
      _soon = null;
      ui.updateSearch(query: query);
    }

    // Letters picked one after another are one search.
    now ? ui.clearSuggestions() : ui.suggestFor(query);
    now ? send() : _soon = Timer(const Duration(milliseconds: 350), send);
  }

  void _remember() {
    final ui = BreezeScope.of(context);
    ui.recordRecentSearch(ui.searchState.query);
  }

  void _toRadio(String name) {
    BreezeScope.of(context).openRadioSearch(name);
    TvShellScope.of(context).toPage();
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), net = widget.loadNetworkImage;
    return Padding(
      padding: const EdgeInsets.only(left: Tv.ring),
      child: Row(
        key: const ValueKey('tv-search'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TvRegion(
            child: Padding(
              padding: const EdgeInsets.only(top: Tv.top + 4),
              child: SizedBox(
                width: TvKeyboard.widthOf(ui),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TvText.title(t('Search')),
                    const SizedBox(height: 12),
                    TvField(
                      key: const ValueKey('tv-search-field'),
                      controller: _text,
                      hint: t('Songs, artists, lyrics…'),
                      icon: Icons.keyboard_voice_rounded,
                      action: TextInputAction.search,
                      onChanged: _set,
                      onSubmitted: (q) {
                        _set(q, now: true);
                        _remember();
                      },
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
                      onClear: () => _set('', now: true),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(child: TvRegion(child: _results(ui, net))),
        ],
      ),
    );
  }

  Widget _results(BreezeUiController ui, bool net) {
    final state = ui.searchState, asked = state.query.trim().isNotEmpty;
    final songs = asked ? ui.filteredSearchResults() : const <Track>[];
    final entities = asked && state.scope == Scope.catalog
        ? ui.searchEntities
        : const [];
    final hints = asked
        ? ui.suggestions
        : mergeSuggestions('', ui.recentSearches, const []);
    // Clearing them is the last one of the row.
    final forget = !asked && hints.length > 1 ? 1 : 0;
    final cards = [
      if (!asked && ui.modeEnabled('radio'))
        TvTopic(
          key: const ValueKey('tv-search-radio'),
          title: t('Live radio'),
          art: 'radio',
          color: TvTopic.colors[2],
          onSelect: () => _toRadio(''),
        ),
      if (!asked)
        TvTopic(
          key: const ValueKey('tv-search-anime'),
          title: animeGenre.title,
          art: 'anime',
          color: Color(0xFF000000 | animeGenre.color),
          onSelect: () => ui.openEntity(animeGenre),
          onMenu: ui.lookReady ? ui.askLook : null,
          hold: GenreTile.hold,
        ),
      for (final (i, genre) in ui.genres.indexed)
        TvTopic(
          key: ValueKey('tv-search-genre-${genre.title}'),
          title: genreName(genre.title),
          art: genreArt(genre.title),
          color: topicColor(genre, i),
          onSelect: () => ui.openEntity(genre),
        ),
    ];
    final rows = <WidgetBuilder>[
      (_) => TvInset(
        bottom: 12,
        child: Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            for (final (scope, label) in const [
              (Scope.catalog, 'Breeze'),
              (Scope.library, 'Your library'),
            ])
              TvButton(
                key: ValueKey('tv-scope-${scope.name}'),
                label: t(label),
                selected: state.scope == scope,
                onSelect: () =>
                    ui.updateSearch(query: state.query, scope: scope),
              ),
            if (asked && ui.modeEnabled('radio'))
              TvButton(
                key: const ValueKey('tv-search-radio'),
                label: t('Live radio'),
                icon: Icons.radio_rounded,
                onSelect: () => _toRadio(state.query.trim()),
              ),
          ],
        ),
      ),
      if (hints.isNotEmpty)
        (_) => TvShelf(
          title: asked ? t('Suggestions') : t('Recently searched'),
          height: 60,
          count: hints.length + forget,
          card: (_, i) {
            if (i == hints.length) {
              return TvButton(
                key: const ValueKey('tv-recent-clear'),
                label: t('Clear recent searches'),
                icon: Icons.delete_outline_rounded,
                onSelect: ui.clearRecentSearches,
              );
            }
            final s = hints[i];
            return TvButton(
              key: ValueKey('tv-suggestion-$i'),
              label: [
                s.text,
                if (s.subtitle.isNotEmpty) s.subtitle,
              ].join(' · '),
              icon: s.recent
                  ? Icons.history_rounded
                  : s.kind == 'artist'
                  ? Icons.person_rounded
                  : s.kind == 'album'
                  ? Icons.album_rounded
                  : Icons.search_rounded,
              onSelect: () => ui.chooseSuggestion(s),
            );
          },
        ),
      if (asked) ...[
        if (entities.isNotEmpty)
          (_) => TvShelf(
            title: t('Artists & albums'),
            count: ui.searchEntities.length,
            card: (_, i) => TvCard.entity(
              ui.searchEntities[i],
              key: ValueKey('tv-found-${ui.searchEntities[i].id}'),
              ui: ui,
              loadNetworkImage: net,
              onSelect: () {
                _remember();
                ui.openEntity(ui.searchEntities[i]);
              },
            ),
          ),
        if (songs.isEmpty && entities.isEmpty)
          (_) => TvStatus(
            loading: ui.searchLoading,
            error: ui.searchError,
            empty: t('No matches'),
            onRetry: () => ui.updateSearch(query: state.query),
          ),
      ] else ...[
        if (cards.isNotEmpty) ...[
          (_) =>
              TvInset(bottom: 12, child: TvText.heading(t('Moods & genres'))),
          for (var i = 0; i < cards.length; i += 2)
            (_) => TvInset(
              bottom: 14,
              child: Row(
                children: [
                  for (final j in [i, i + 1])
                    if (j < cards.length)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 16),
                          child: cards[j],
                        ),
                      )
                    else
                      const Spacer(),
                ],
              ),
            ),
        ],
        if (hints.isEmpty && cards.isEmpty)
          (_) => TvStatus(empty: t('Find songs, artists, albums and lyrics.')),
      ],
    ];
    return TvPageList(
      key: const ValueKey('tv-search-results'),
      id: 'search-${ui.searchVisits}',
      count: rows.length + songs.length,
      builder: (context, i) {
        if (i < rows.length) return rows[i](context);
        // The remote never reaches an end while there is more.
        if (i > rows.length + songs.length - 8 && ui.searchHasMore) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) ui.searchMore();
          });
        }
        return TvInset(
          child: TvSong(
            key: ValueKey('tv-song-${songs[i - rows.length].id}'),
            track: songs[i - rows.length],
            among: songs,
            loadNetworkImage: net,
            onSelect: () {
              _remember();
              unawaited(
                ui.playTrack(songs[i - rows.length], contextTracks: songs),
              );
            },
          ),
        );
      },
    );
  }
}
