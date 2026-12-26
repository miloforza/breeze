import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/src/podcasts.dart';
import 'package:breeze_next/ui/screens/podcasts_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

Json _runs(String text, [String? browse]) => {
  'runs': [
    {
      'text': text,
      if (browse != null)
        'navigationEndpoint': {
          'browseEndpoint': {'browseId': browse},
        },
    },
  ],
};

Json _episode(int i, {String? show}) => {
  'musicMultiRowListItemRenderer': {
    'onTap': {
      'watchEndpoint': {
        'videoId': 'ep${'$i'.padLeft(9, '0')}',
        'watchEndpointMusicSupportedConfigs': {
          'watchEndpointMusicConfig': {
            'musicVideoType': 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
          },
        },
      },
    },
    'title': _runs('Episode $i'),
    if (show != null) 'secondTitle': _runs(show, 'MPSPPLshow1'),
    'subtitle': _runs('361K views'),
    'playbackProgress': {
      'musicPlaybackProgressRenderer': {'durationText': _runs(' • 2 hr 33 min')},
    },
  },
};

Json _shelf(String title, List<Json> contents) => {
  'musicCarouselShelfRenderer': {
    'header': {
      'musicCarouselShelfBasicHeaderRenderer': {'title': _runs(title)},
    },
    'contents': contents,
  },
};

Json _showCard(int i) => {
  'musicTwoRowItemRenderer': {
    'title': _runs('Show $i'),
    'subtitle': _runs('Host $i'),
    'navigationEndpoint': {
      'browseEndpoint': {'browseId': 'MPSPPLshow$i'},
    },
  },
};

Json _answer(String id, String? continuation) => switch ((id, continuation)) {
  ('FEmusic_podcasts', _) => {
    'contents': [
      _shelf('Popular shows', [for (var i = 1; i < 6; i++) _showCard(i)]),
      _shelf('Popular episodes', [
        for (var i = 1; i < 6; i++) _episode(i, show: 'Show 1'),
      ]),
      _shelf('Cold cases', [_episode(9, show: 'Show 1')]),
    ],
  },
  ('MPSPPLshow1', _) => {
    'header': {
      'musicResponsiveHeaderRenderer': {
        'title': _runs('Show 1'),
        'straplineTextOne': _runs('Host 1'),
      },
    },
    'contents': [_episode(1), _episode(2)],
    'continuations': [
      {
        'nextContinuationData': {'continuation': 'more'},
      },
    ],
  },
  (_, 'more') => {
    'contents': [_episode(2), _episode(3)],
    // Points at itself, and still ends.
    'nextContinuationData': {'continuation': 'more'},
  },
  _ => <String, dynamic>{},
};

ProviderContainer _container() => ProviderContainer(
  overrides: [
    engineProvider.overrideWithValue(Engine()),
    dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
    clientVersionProvider.overrideWithValue('1'),
    resolverProvider.overrideWithValue(
      StreamResolver((id, token) async => throw StateError('offline')),
    ),
  ],
);

void main() {
  final catalog = Catalog(
    stub((o) {
      final data = object(o.data);
      return (
        200,
        _answer('${data['browseId'] ?? ''}', data['continuation'] as String?),
      );
    }),
    '1.0',
  );

  test('the podcast page of YouTube Music, without its near-empty rows', () async {
    final page = await catalog.podcasts();
    expect(page.map((s) => s.title), ['Popular shows', 'Popular episodes']);
    expect(page.first.entities.first.id, 'MPSPPLshow1');
    final episode = page.last.tracks.first;
    expect(
      (episode.kind, episode.artist, episode.duration),
      ('podcasts', 'Show 1', 2 * 3600 + 33 * 60),
    );
    expect(object(episode.podcast!['show'])['id'], 'MPSPPLshow1');
  });

  test('a show opens by its address, and can be followed everywhere', () async {
    final url = youtubeShowUrl('MPSPPLshow1');
    expect(youtubeShowOf(url), 'MPSPPLshow1');
    expect(youtubeShowOf('https://example.com/feed?list=PLshow1'), isNull);
    expect(youtubeShowOf('https://www.youtube.com/watch?v=abc'), isNull);
    final feed = await youtubeShow(catalog, 'MPSPPLshow1');
    expect(feed.metadata['title'], 'Show 1');
    expect(feed.metadata['author'], 'Host 1');
    expect(feed.episodes.map((t) => t.title), ['Episode 1', 'Episode 2', 'Episode 3']);
    expect(feed.episodes.first.artist, 'Show 1');

    // The library and its sync only keep what every version accepts.
    final library = Library.fromJson({
      'version': 1,
      'playlists': <Json>[],
      'subscriptions': [subscriptionOf(feed)],
    });
    expect(library.subscriptions.single['url'], url);
    expect(() => youtubeShow(catalog, 'MPSPPLgone'), throwsFormatException);
  });

  testWidgets('suggestions, topics side by side, search with Enter, and a show', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = _container();
    final page = (await tester.runAsync(catalog.podcasts))!;
    final asked = <String>[];
    var loads = 0;
    final ui = BreezeUiController(container)
      ..onPodcastPage = (() async {
        if (loads++ == 0) throw StateError('no connection');
        return page;
      })
      ..onBrowseMode = ((q, mode) async {
        asked.add('$mode $q');
        return page.last.tracks;
      })
      ..onFindShows = ((q) async => throw StateError('no shows'))
      ..onFetchFeed = ((url) async {
        asked.add(url);
        return youtubeShow(catalog, youtubeShowOf(url)!);
      });
    ui.setRoute(BreezeRoute.podcasts);
    await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
    Finder key(String k) => find.byKey(ValueKey(k));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Popular shows'), findsOneWidget);
    expect(find.text('Popular episodes'), findsOneWidget);
    // Nothing that belongs in the player, and no button beside the bar.
    expect(find.text('Playback speed'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Search'), findsNothing);

    // Topics slide sideways; the last one is off to the right.
    expect(tester.getTopLeft(key('podcast-topic-education')).dx, greaterThan(390));
    await tester.tap(key('podcast-topic-history'));
    await tester.pumpAndSettle();
    expect(asked, ['podcasts History podcast']);
    expect(find.text('Episode 1'), findsOneWidget);
    expect(find.text('Popular shows'), findsNothing);

    await tester.enterText(key('podcast-search'), 'space');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(asked.last, 'podcasts space');
    await tester.tap(key('podcast-search-clear'));
    await tester.pumpAndSettle();
    expect(find.text('Popular shows'), findsOneWidget);
    expect(loads, 2, reason: 'kept, not asked for again');

    await tester.tap(key('podcast-show-MPSPPLshow1'));
    await tester.pumpAndSettle();
    expect(asked.last, youtubeShowUrl('MPSPPLshow1'));
    expect(find.text('3 episodes'), findsOneWidget);
    await tester.tap(key('podcast-subscribe'));
    await tester.pumpAndSettle();
    expect(ui.podcastSubscriptions.single['title'], 'Show 1');
    await tester.tap(key('podcast-back'));
    await tester.pumpAndSettle();
    expect(find.text('Subscriptions'), findsOneWidget);
  });

  testWidgets('the speed is in the player, only for podcasts', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = _container();
    final episode = (await tester.runAsync(catalog.podcasts))!.last.tracks.first;
    final ui = BreezeUiController(container);
    final queue = container.read(queueProvider.notifier);
    queue.replace(Timeline([QueueEntry(song(1), id: 'a')]));
    await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
    await tester.pump(const Duration(seconds: 3));
    ui.openBigPlayer();
    Finder key(String k) => find.byKey(ValueKey(k));
    Future<void> rest() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await rest();
    expect(key('big-player-speed'), findsNothing);
    queue.replace(Timeline([QueueEntry(episode, id: 'b')]));
    await rest();
    expect(find.text('1×'), findsOneWidget);
    await tester.longPress(key('big-player-play-pause'));
    await rest();
    await tester.tap(key('speed-1.25'));
    await rest();
    expect(ui.playbackRate, 1.25);
    expect(find.text('1.25×'), findsOneWidget);
    await tester.tap(key('big-player-speed'));
    await rest();
    await tester.tap(key('speed-2.0'));
    await rest();
    expect(find.text('2×'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
