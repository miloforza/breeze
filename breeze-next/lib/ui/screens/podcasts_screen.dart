import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/json.dart';
import '../../src/podcasts.dart';
import '../../src/models.dart';
import '../components/catalog_widgets.dart';
import '../components/glass_menu.dart';
import '../components/phone_header.dart';
import '../i18n/i18n.dart';
import '../state/breeze_scope.dart';
import 'home_screen.dart' show HorizontalPeekSection;

/// Podcasts: add an RSS feed, subscribe, pick a playback speed and resume
/// episodes where they were left.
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

class _BreezePodcastsScreenState extends State<BreezePodcastsScreen> {
  final _url = TextEditingController();
  Feed? _feed;
  bool _loading = false;
  String? _error;

  List<Track> _found = const [];
  String _topic = '';

  static const _topics = [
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

  /// A link opens that show; anything else searches episodes.
  Future<void> _submit(String text) => text.contains('://')
      ? _open(text)
      : _browse(text.trim(), text.trim());

  Future<void> _browse(String topic, String query) async {
    final browse = BreezeScope.of(context).onBrowseMode;
    if (browse == null || query.isEmpty) return;
    setState(() {
      _topic = topic;
      _loading = true;
      _error = null;
      _feed = null;
      _found = const [];
    });
    try {
      final found = await browse(query, 'podcasts');
      if (mounted && _topic == topic) setState(() => _found = found);
    } catch (_) {
      if (mounted) setState(() => _error = t('Could not load this page.'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static const _speeds = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _open(String url) async {
    final ui = BreezeScope.of(context);
    final fetch = ui.onFetchFeed;
    if (fetch == null || url.trim().isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
      _topic = '';
      _found = const [];
    });
    try {
      final feed = await fetch(url.trim());
      if (mounted) setState(() => _feed = feed);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context);
    final palette = ui.palette;
    final feed = _feed, recent = ui.recentPodcasts.take(12).toList();
    final subscribed =
        feed != null &&
        ui.podcastSubscriptions.any((s) => s['id'] == feed.metadata['id']);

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
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('podcast-url'),
                controller: _url,
                onSubmitted: _submit,
                style: TextStyle(color: palette.ink, fontSize: 14),
                decoration: InputDecoration(
                  hintText: t('Search podcasts or paste an RSS link'),
                  prefixIcon: const Icon(Icons.rss_feed_rounded),
                  isDense: true,
                  filled: true,
                  fillColor: palette.surfaceElevated,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              key: const ValueKey('podcast-add'),
              onPressed: _loading ? null : () => _submit(_url.text),
              child: Text(t('Search')),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                t('Topics'),
                style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
              ),
            ),
            BreezeGlassMenu<String?>(
              key: const ValueKey('podcast-topics'),
              label: t('Topics'),
              placeholder: t('Choose a topic'),
              options: [
                for (final (id, label) in _topics)
                  (value: id, label: t(label), id: 'podcast-topic-$id'),
              ],
              selected: _topic,
              onSelected: (id) => _browse(
                id!,
                '${_topics.firstWhere((topic) => topic.$1 == id).$2} podcast',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                t('Playback speed'),
                style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
              ),
            ),
            BreezeGlassMenu<double>(
              key: const ValueKey('podcast-speed'),
              label: t('Playback speed'),
              options: [
                for (final speed in _speeds)
                  (
                    value: speed,
                    label: '${speed}x',
                    id: 'podcast-speed-$speed',
                  ),
              ],
              selected: ui.playbackRate,
              onSelected: ui.setPlaybackRate,
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (feed == null && _found.isEmpty && !_loading && recent.isNotEmpty) ...[
          HorizontalPeekSection(
            key: const ValueKey('podcasts-recent'),
            rowId: 'podcasts-recent',
            title: t('Recently played'),
            tracks: recent,
            wide: widget.wide,
            loadNetworkImage: widget.loadNetworkImage,
          ),
          const SizedBox(height: 18),
        ],
        if (ui.podcastSubscriptions.isNotEmpty) ...[
          Text(
            t('Subscriptions'),
            style: TextStyle(
              color: palette.ink,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 190,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: ui.podcastSubscriptions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) {
                final sub = ui.podcastSubscriptions[i];
                final entity = CatalogEntity(
                  '${sub['id']}',
                  '${sub['title'] ?? ''}',
                  subtitle: '${sub['author'] ?? ''}',
                  thumbnail: '${sub['image'] ?? ''}',
                  kind: EntityKind.playlist,
                );
                return InkWell(
                  onTap: () => _open('${sub['url']}'),
                  child: SizedBox(
                    width: 140,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        EntityArtwork(
                          entity: entity,
                          size: 140,
                          loadNetworkImage: widget.loadNetworkImage,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          entity.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.ink, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 18),
        ],
        if (_loading || _error != null)
          CatalogStatus(loading: _loading, error: _error),
        for (final episode in _found)
          TrackListRow(
            track: episode,
            contextTracks: _found,
            loadNetworkImage: widget.loadNetworkImage,
            trailingNote: _resumeNote(ui.startPositionFor?.call(episode)),
            onTap: () => unawaited(ui.playTrack(episode, contextTracks: _found)),
          ),
        if (feed != null && !_loading) ...[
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

/// The Library subscription record for a fetched feed.
Json subscriptionOf(Feed feed) => {
  for (final e in feed.metadata.entries)
    if (e.key != 'truncated') e.key: e.value,
};
