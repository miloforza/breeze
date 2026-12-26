import 'dart:async';
import 'package:flutter/material.dart';
import '../../src/catalog.dart';
import '../../src/models.dart';
import '../../src/podcasts.dart';
import '../../src/quran.dart';
import '../components/catalog_widgets.dart' show formatDuration;
import '../i18n/i18n.dart';
import '../screens/podcasts_screen.dart' show podcastTopics, showOfSubscription, subscriptionOf;
import '../screens/quran_screen.dart' show quranStopNote, quranStopTitle;
import '../shells/tv_shell.dart';
import '../state/breeze_scope.dart';
import '../state/ui_controller.dart';
import 'tv_browse.dart';
import 'tv_focus.dart';
import 'tv_widgets.dart';

/// What a page has asked for and got.
mixin _Finder<T extends StatefulWidget> on State<T> {
  List<Track> found = const [];
  Feed? feed;
  bool loading = false;
  String? error, opened;
  Future<void> Function()? _again;
  int _request = 0;

  Future<void> find(String id, Future<Object> Function() ask) async {
    final request = ++_request;
    _again = () => find(id, ask);
    setState(() {
      opened = id;
      loading = true;
      error = null;
      found = const [];
      feed = null;
    });
    try {
      final got = await ask();
      if (!mounted || request != _request) return;
      setState(() {
        got is Feed ? feed = got : found = got as List<Track>;
      });
    } catch (e) {
      if (mounted && request == _request) setState(() => error = '$e');
    } finally {
      if (mounted && request == _request) setState(() => loading = false);
    }
  }

  void retry() => unawaited(_again?.call());

  bool close() {
    if (opened == null) return false;
    _request++;
    setState(() {
      opened = null;
      loading = false;
      error = null;
      found = const [];
      feed = null;
    });
    return true;
  }
}

Widget _header(BuildContext context, BreezeRoute here, String title) => TvInset(
  bottom: 18,
  child: SizedBox(
    height: 48,
    child: Row(
      children: [
        TvText.title(t(title)),
        const SizedBox(width: 28),
        TvModes(here: here, onSelect: TvShellScope.of(context).setMode),
      ],
    ),
  ),
);

/// Podcasts: subscriptions, topics and episodes that resume.
class TvPodcasts extends StatefulWidget {
  final bool loadNetworkImage;
  const TvPodcasts({super.key, required this.loadNetworkImage});

  @override
  State<TvPodcasts> createState() => _TvPodcastsState();
}

class _TvPodcastsState extends State<TvPodcasts> with _Finder {
  BreezeTvShellState? _shell;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shell == null) {
      final ui = BreezeScope.of(context);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(ui.loadPodcasts()),
      );
    }
    _shell = TvShellScope.of(context)..pageBack[BreezeRoute.podcasts] = close;
  }

  @override
  void dispose() {
    _shell?.pageBack.remove(BreezeRoute.podcasts);
    super.dispose();
  }

  Widget _show(
    BreezeUiController ui,
    CatalogEntity show,
    String url, {
    bool entry = false,
  }) => TvCard.entity(
    show,
    key: ValueKey('tv-podcast-${show.id}'),
    tag: entry ? tvEntry : '',
    ui: ui,
    loadNetworkImage: widget.loadNetworkImage,
    onSelect: () {
      final fetch = ui.onFetchFeed;
      if (fetch != null) unawaited(find('feed', () => fetch(url)));
    },
  );

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), net = widget.loadNetworkImage;
    final feed = this.feed;
    final episodes = feed?.episodes ?? found;
    final id = '${feed?.metadata['id']}';
    final subscribed = ui.podcastSubscriptions.any((s) => s['id'] == id);
    final recent = ui.recentPodcasts.take(16).toList();
    final again = recent.isNotEmpty && opened == null;
    final rows = <WidgetBuilder>[
      (context) => _header(context, BreezeRoute.podcasts, 'Podcasts'),
      if (feed != null)
        (_) => TvDetailHeader(
          art: TvEntityArt(
            entity: CatalogEntity(
              id,
              '${feed.metadata['title']}',
              thumbnail: '${feed.metadata['image'] ?? ''}',
              kind: EntityKind.playlist,
            ),
            size: 150,
            loadNetworkImage: net,
          ),
          title: '${feed.metadata['title']}',
          subtitle: [
            '${feed.metadata['author'] ?? ''}',
            countLabel(
              feed.episodes.length,
              '{count} episode',
              '{count} episodes',
            ),
          ].where((s) => s.isNotEmpty).join(' · '),
          more: [
            TvButton(
              key: const ValueKey('tv-podcast-subscribe'),
              label: subscribed ? t('Unsubscribe') : t('Subscribe'),
              onSelect: () => subscribed
                  ? ui.unsubscribePodcast(id)
                  : ui.subscribePodcast(subscriptionOf(feed)),
            ),
          ],
        )
      else ...[
        if (again)
          (_) => tvTracks(ui, t('Recently played'), recent, net, entry: true),
        if (ui.podcastSubscriptions.isNotEmpty)
          (_) => TvShelf(
            title: t('Subscriptions'),
            count: ui.podcastSubscriptions.length,
            card: (_, i) {
              final sub = ui.podcastSubscriptions[i];
              return _show(
                ui,
                showOfSubscription(sub),
                '${sub['url']}',
                entry: i == 0 && !again,
              );
            },
          ),
        (_) => TvShelf(
          title: t('Topics'),
          height: TvTopic.height,
          count: podcastTopics.length,
          card: (_, i) {
            final (topic, label) = podcastTopics[i];
            return TvTopic(
              key: ValueKey('tv-podcast-topic-$topic'),
              tag: i == 0 && !again && ui.podcastSubscriptions.isEmpty
                  ? tvEntry
                  : '',
              title: t(label),
              color: TvTopic.colors[i % TvTopic.colors.length],
              selected: opened == topic,
              onSelect: () {
                final browse = ui.onBrowseMode;
                if (browse != null) {
                  unawaited(
                    find(topic, () => browse('$label podcast', 'podcasts')),
                  );
                }
              },
            );
          },
        ),
        if (opened == null)
          for (final s in ui.podcastPage) ...[
            if (s.entities.where((e) => showAddress(e) != null).toList()
                case final shows when shows.isNotEmpty)
              (_) => TvShelf(
                title: t(s.title),
                count: shows.length,
                card: (_, i) =>
                    _show(ui, shows[i], showAddress(shows[i])!),
              ),
            if (s.tracks.isNotEmpty)
              (_) => tvTracks(ui, t(s.title), s.tracks, net),
          ],
      ],
      if (loading || error != null)
        (_) => TvStatus(loading: loading, error: error, onRetry: retry),
    ];
    return TvPageList(
      key: const ValueKey('tv-podcasts'),
      id: 'podcasts',
      count: rows.length + episodes.length,
      builder: (context, i) {
        if (i < rows.length) return rows[i](context);
        final episode = episodes[i - rows.length];
        final at = ui.startPositionFor?.call(episode) ?? Duration.zero;
        return TvInset(
          child: TvSong(
            key: ValueKey('tv-song-${episode.id}'),
            track: episode,
            among: episodes,
            note: at < const Duration(seconds: 5)
                ? null
                : t('Resume at {time}', {'time': formatDuration(at.inSeconds)}),
            loadNetworkImage: net,
          ),
        );
      },
    );
  }
}

/// The Quran: today's recitation, a reciter and every surah.
class TvQuran extends StatefulWidget {
  final bool loadNetworkImage;
  const TvQuran({super.key, required this.loadNetworkImage});

  @override
  State<TvQuran> createState() => _TvQuranState();
}

class _TvQuranState extends State<TvQuran> with _Finder {
  Surah? _surah;
  Reciter? _first;
  BreezeTvShellState? _shell;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shell = TvShellScope.of(context)..pageBack[BreezeRoute.quran] = close;
  }

  @override
  void dispose() {
    _shell?.pageBack.remove(BreezeRoute.quran);
    super.dispose();
  }

  void _open(BreezeUiController ui, Surah surah, Reciter? reciter) {
    final browse = ui.onBrowseMode;
    if (browse == null) return;
    _surah = surah;
    _first = reciter;
    unawaited(
      find('${surah.number}', () async {
        final found = await browse(surahQuery(surah, reciter), 'quran');
        ui.setSurahOf(found, surah);
        return found;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = BreezeScope.of(context), palette = ui.palette;
    final reciter = reciterById(ui.quranReciter);
    final daily = dailyRecitation(DateTime.now(), ui.quranReciter);
    final surah = opened == null ? null : _surah;
    final rows = <WidgetBuilder>[
      (context) => _header(context, BreezeRoute.quran, 'Quran'),
      if (surah != null) ...[
        (_) => TvInset(
          bottom: 14,
          child: TvText(
            '${surah.name} · ${surah.arabic}',
            key: const ValueKey('tv-surah-title'),
            size: 28,
            weight: FontWeight.w800,
          ),
        ),
        (_) => TvInset(
          bottom: 14,
          child: Align(
            alignment: Alignment.centerLeft,
            child: TvButton(
              key: const ValueKey('tv-quran-back'),
              tag: tvEntry,
              label: t('All surahs'),
              icon: Icons.arrow_back_rounded,
              onSelect: close,
            ),
          ),
        ),
        (_) => TvInset(
          bottom: 8,
          child: TvText.small(t('Follow along, word by word'), size: 16),
        ),
        for (final r in [?_first, ...reciters.where((r) => r != _first)])
          (_) => TvInset(
            child: TvSong(
              key: ValueKey('tv-recitation-${r.id}'),
              track: recitationOf(surah, r),
              loadNetworkImage: widget.loadNetworkImage,
              onSelect: () => unawaited(
                ui.playTrack(
                  recitationOf(surah, r),
                  contextTracks: recitationsBy(r),
                ),
              ),
            ),
          ),
        (_) => TvInset(
          bottom: 8,
          child: Padding(
            padding: const EdgeInsets.only(top: 18),
            child: TvText.small(
              t('On YouTube, to read at your own pace'),
              size: 16,
            ),
          ),
        ),
        if (loading || error != null)
          (_) => TvStatus(loading: loading, error: error, onRetry: retry),
      ] else ...[
        if (ui.quranStop case final stop?)
          (_) => TvInset(
            child: TvTile(
              key: const ValueKey('tv-quran-continue'),
              tag: tvEntry,
              icon: Icons.play_circle_outline_rounded,
              title: quranStopTitle(ui, stop.track),
              subtitle:
                  '${t('Continue where you stopped')} · ${quranStopNote(stop)}',
              onSelect: () => unawaited(ui.continueQuran()),
            ),
          ),
        (_) => TvInset(
          child: TvTile(
            key: const ValueKey('tv-quran-daily'),
            tag: ui.quranStop == null ? tvEntry : '',
            icon: Icons.nightlight_outlined,
            title: '${daily.surah.name} · ${daily.surah.arabic}',
            subtitle: daily.reciter.name,
            onSelect: () => _open(ui, daily.surah, daily.reciter),
          ),
        ),
        (context) => TvInset(
          bottom: 16,
          child: TvTile(
            key: const ValueKey('tv-quran-reciter'),
            icon: Icons.record_voice_over_outlined,
            title: t('Reciter'),
            value: reciter?.name ?? t('Any reciter'),
            onSelect: () => TvShellScope.of(context).choose(
              TvChoice(t('Reciter'), [
                (
                  id: 'any',
                  label: t('Any reciter'),
                  selected: reciter == null,
                  run: () => ui.setQuranReciter(''),
                ),
                for (final r in reciters)
                  (
                    id: r.id,
                    label: r.name,
                    selected: r.id == reciter?.id,
                    run: () => ui.setQuranReciter(r.id),
                  ),
              ]),
            ),
          ),
        ),
      ],
    ];
    return TvPageList(
      key: const ValueKey('tv-quran'),
      id: surah == null ? 'quran' : 'surah-${surah.number}',
      count: rows.length + (surah == null ? surahs.length : found.length),
      builder: (context, i) {
        if (i < rows.length) return rows[i](context);
        i -= rows.length;
        if (surah != null) {
          return TvInset(
            child: TvSong(
              key: ValueKey('tv-song-${found[i].id}'),
              track: found[i],
              among: found,
              loadNetworkImage: widget.loadNetworkImage,
            ),
          );
        }
        final s = surahs[i];
        return TvInset(
          child: TvTile(
            key: ValueKey('tv-surah-${s.number}'),
            leading: SizedBox(
              width: 34,
              child: TvText.small('${s.number}', size: 16),
            ),
            title: s.name,
            subtitle: t('{count} verses', {'count': s.verses}),
            value: s.arabic,
            color: palette.ink,
            onSelect: () => _open(ui, s, reciter),
          ),
        );
      },
    );
  }
}
