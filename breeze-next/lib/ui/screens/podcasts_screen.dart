import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/json.dart';
import '../../src/podcasts.dart';
import '../../src/models.dart';
import '../components/catalog_widgets.dart';
import '../components/filter_chips.dart';
import '../components/phone_header.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'home_screen.dart' show HorizontalPeekSection;

/// The topics on offer. Each is searched for by its English name.
const podcastTopics = [
  ('science', 'Science'),
  ('history', 'History'),
  ('technology', 'Technology'),
  ('comedy', 'Comedy'),
  ('culture', 'Arts & culture'),
  ('interviews', 'Interviews'),
  ('business', 'Business'),
  ('mindfulness', 'Mindfulness'),
  ('stories', 'Stories'),
  ('education', 'Learning'),
];

CatalogEntity showOfSubscription(Json sub) => CatalogEntity(
  '${sub['id']}',
  '${sub['title'] ?? ''}',
  subtitle: '${sub['author'] ?? ''}',
  thumbnail: '${sub['image'] ?? ''}',
  kind: EntityKind.playlist,
);

/// Podcasts: a search bar, topics, and below them the listener's own shows and
/// what YouTube Music suggests. A search, a topic or a show takes that place.
class BreezePodcastsScreen extends StatefulWidget {
  final bool wide;
  final double bottomInset;
  final bool loadNetworkImage;

  const BreezePodcastsScreen({
    super.key,
    required this.wide,
    required this.bottomInset,
    this.loadNetworkImage = true,
  });

  @override
  State<BreezePodcastsScreen> createState() => _BreezePodcastsScreenState();
}

typedef _Found = ({
  String topic,
  List<CatalogEntity> shows,
  List<Track> episodes,
});

class _BreezePodcastsScreenState extends State<BreezePodcastsScreen> {
  final _text = TextEditingController();
  Feed? _feed;
  _Found? _found;
  Future<void> Function()? _again;
  bool _loading = false, _asked = false;
  String? _error;
  String _topic = '';
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    final ui = BreezeScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(ui.loadPodcasts()),
    );
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// A link opens that show; anything else is searched for.
  void _submit(String text) {
    final words = text.trim();
    if (words.isEmpty) return _home();
    unawaited(words.contains('://') ? _open(words) : _browse('', words));
  }

  /// Back to the suggestions.
  void _home() {
    _request++;
    _text.clear();
    setState(() {
      _topic = '';
      _loading = false;
      _error = null;
      _feed = null;
      _found = null;
    });
  }

  /// From a show back to where it was opened.
  void _back() {
    _request++;
    setState(() {
      _loading = false;
      _error = null;
      _feed = null;
    });
  }

  Future<void> _ask(Future<void> Function() ask) async {
    final request = ++_request;
    _again = () => _ask(ask);
    setState(() {
      _loading = true;
      _error = null;
      _feed = null;
    });
    try {
      await ask();
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = '$e');
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  /// None when that fails: the episodes are worth showing without them.
  Future<List<CatalogEntity>> _findShows(
    BreezeUiController ui,
    String query,
  ) async {
    try {
      return await ui.onFindShows?.call(query) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _browse(String topic, String query) async {
    final ui = BreezeScope.of(context), browse = ui.onBrowseMode;
    if (browse == null) return;
    if (topic.isNotEmpty) _text.clear();
    _topic = topic;
    _found = null;
    await _ask(() async {
      final request = _request;
      final (shows, episodes) = await (
        _findShows(ui, query),
        browse(query, 'podcasts'),
      ).wait;
      if (!mounted || request != _request) return;
      setState(
        () => _found = (topic: topic, shows: shows, episodes: episodes),
      );
    });
  }

  Future<void> _open(String url) async {
    final fetch = BreezeScope.of(context).onFetchFeed;
    if (fetch == null) return;
    await _ask(() async {
      final request = _request;
      final feed = await fetch(url);
      if (mounted && request == _request) setState(() => _feed = feed);
    });
  }

  Widget _shows(String title, List<(CatalogEntity, String url)> shows) {
    final palette = BreezeScope.of(context).palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Heading(title),
          const SizedBox(height: 12),
          SizedBox(
            height: 192,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: shows.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) {
                final (show, url) = shows[i];
                return InkWell(
                  key: ValueKey('podcast-show-${show.id}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => unawaited(_open(url)),
                  child: SizedBox(
                    width: 140,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        EntityArtwork(
                          entity: show,
                          size: 140,
                          loadNetworkImage: widget.loadNetworkImage,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          show.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.ink, fontSize: 13),
                        ),
                        Text(
                          show.subtitle,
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
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _episodes(String id, String title, List<Track> tracks) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: HorizontalPeekSection(
      key: ValueKey(id),
      rowId: id,
      title: title,
      tracks: tracks,
      wide: widget.wide,
      loadNetworkImage: widget.loadNetworkImage,
    ),
  );

  List<(CatalogEntity, String)> _withAddress(List<CatalogEntity> shows) => [
    for (final s in shows)
      if (showAddress(s) case final url?) (s, url),
  ];

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final feed = _feed, found = _found;
    final recent = ui.recentPodcasts.take(12).toList();
    final subscribed =
        feed != null &&
        ui.podcastSubscriptions.any((s) => s['id'] == feed.metadata['id']);
    final atHome =
        feed == null && found == null && !_loading && _error == null;
    final edge = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    );

    return ListView(
      key: const ValueKey('podcasts-scroll'),
      padding: EdgeInsets.fromLTRB(
        widget.wide ? 28 : 16,
        widget.wide ? 20 : 12,
        widget.wide ? 28 : 16,
        widget.bottomInset + 24,
      ),
      children: [
        if (widget.wide) ...[
          Text(
            t('Podcasts'),
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 12),
        ] else
          BreezePhoneHeader(loadNetworkImage: widget.loadNetworkImage),
        ListenableBuilder(
          listenable: _text,
          builder: (context, _) => TextField(
            key: const ValueKey('podcast-search'),
            controller: _text,
            onSubmitted: _submit,
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            textInputAction: TextInputAction.search,
            style: TextStyle(color: palette.ink, fontSize: 14),
            decoration: InputDecoration(
              hintText: t('Search podcasts or paste a link'),
              hintStyle: TextStyle(color: palette.inkMuted),
              prefixIcon: Icon(Icons.search_rounded, color: palette.inkMuted),
              suffixIcon: _text.text.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('podcast-search-clear'),
                      onPressed: _home,
                      icon: Icon(
                        Icons.cancel_rounded,
                        size: 19,
                        color: palette.inkMuted,
                      ),
                      tooltip: t('Clear search'),
                    ),
              isDense: true,
              filled: true,
              fillColor: palette.surfaceElevated,
              border: edge,
              enabledBorder: edge,
            ),
          ),
        ),
        const SizedBox(height: 12),
        BreezeFilterChips(
          key: const ValueKey('podcast-topics'),
          options: [
            (value: '', label: t('For you'), id: 'podcast-topic-all'),
            for (final (id, label) in podcastTopics)
              (value: id, label: t(label), id: 'podcast-topic-$id'),
          ],
          // Neither is right for the words someone typed.
          selected: _topic.isEmpty && found != null ? '-' : _topic,
          onSelected: (id) => id.isEmpty
              ? _home()
              : unawaited(
                  _browse(
                    id,
                    '${podcastTopics.firstWhere((x) => x.$1 == id).$2} podcast',
                  ),
                ),
        ),
        const SizedBox(height: 18),
        if (atHome) ...[
          if (recent.isNotEmpty)
            _episodes('podcasts-recent', t('Recently played'), recent),
          if (ui.podcastSubscriptions.isNotEmpty)
            _shows(t('Subscriptions'), [
              for (final sub in ui.podcastSubscriptions)
                (showOfSubscription(sub), '${sub['url']}'),
            ]),
          for (final s in ui.podcastPage) ...[
            if (_withAddress(s.entities) case final shows when shows.isNotEmpty)
              _shows(t(s.title), shows),
            if (s.tracks.isNotEmpty)
              _episodes('podcasts-${s.title}', t(s.title), s.tracks),
          ],
          if (ui.podcastPage.isEmpty &&
              (ui.podcastsLoading || ui.podcastsError != null))
            CatalogStatus(
              loading: ui.podcastsLoading,
              error: ui.podcastsError,
              onRetry: () => unawaited(ui.loadPodcasts(again: true)),
            ),
        ],
        if (_loading || _error != null)
          CatalogStatus(
            loading: _loading,
            error: _error,
            onRetry: () => unawaited(_again?.call()),
          ),
        if (found != null && feed == null && !_loading) ...[
          if (found.shows.isEmpty && found.episodes.isEmpty)
            CatalogStatus(empty: t('No results')),
          if (_withAddress(found.shows) case final shows when shows.isNotEmpty)
            _shows(t('Shows'), shows),
          if (found.episodes.isNotEmpty) ...[
            _Heading(t('Episodes')),
            const SizedBox(height: 6),
          ],
          for (final episode in found.episodes)
            TrackListRow(
              track: episode,
              contextTracks: found.episodes,
              loadNetworkImage: widget.loadNetworkImage,
              trailingNote: _resumeNote(ui.startPositionFor?.call(episode)),
              onTap: () => unawaited(
                ui.playTrack(episode, contextTracks: found.episodes),
              ),
            ),
        ],
        if (feed != null && !_loading) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('podcast-back'),
              onPressed: _back,
              icon: const Icon(Icons.arrow_back_rounded),
              label: Text(t('Back')),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EntityArtwork(
                entity: CatalogEntity(
                  '${feed.metadata['id']}',
                  '${feed.metadata['title']}',
                  thumbnail: '${feed.metadata['image'] ?? ''}',
                  kind: EntityKind.playlist,
                ),
                size: widget.wide ? 140 : 96,
                loadNetworkImage: widget.loadNetworkImage,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${feed.metadata['title']}',
                      key: const ValueKey('podcast-title'),
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${feed.metadata['author'] ?? ''}',
                      style: TextStyle(color: palette.inkMuted, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      countLabel(
                        feed.episodes.length,
                        '{count} episode',
                        '{count} episodes',
                      ),
                      style: TextStyle(color: palette.inkMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.tonal(
                      key: const ValueKey('podcast-subscribe'),
                      onPressed: () {
                        if (subscribed) {
                          ui.unsubscribePodcast('${feed.metadata['id']}');
                        } else {
                          ui.subscribePodcast(subscriptionOf(feed));
                        }
                      },
                      child: Text(subscribed ? t('Unsubscribe') : t('Subscribe')),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (final episode in feed.episodes)
            TrackListRow(
              track: episode,
              contextTracks: feed.episodes,
              loadNetworkImage: widget.loadNetworkImage,
              trailingNote: _resumeNote(ui.startPositionFor?.call(episode)),
              onTap: () => unawaited(
                ui.playTrack(episode, contextTracks: feed.episodes),
              ),
            ),
        ],
      ],
    );
  }

  String? _resumeNote(Duration? at) {
    if (at == null || at < const Duration(seconds: 5)) return null;
    return t('Resume at {time}', {'time': formatDuration(at.inSeconds)});
  }
}

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: BreezeScope.of(context).palette.ink,
      fontSize: 19,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.4,
    ),
  );
}

/// The Library subscription record for a fetched feed.
Json subscriptionOf(Feed feed) => {
  for (final e in feed.metadata.entries)
    if (e.key != 'truncated') e.key: e.value,
};
