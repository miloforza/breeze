import 'dart:async';
import 'package:breeze_next/ui/theme/glass_surface.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/src/search.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

var _n = 0;
Track _song(String title, String artist, [int plays = 0, String kind = 'audio']) {
  final track = Track.fromJson({
    'id': '${_n++}'.padLeft(11, 's'),
    'title': title,
    'artist': artist,
    'duration': 200,
    'catalog': {
      'provider': 'youtube-music',
      'recordingType': kind,
      'evidence': 'x',
    },
  });
  if (plays > 0) setPlays(track, plays);
  return track;
}

BreezeUiController _ui() => BreezeUiController(
  ProviderContainer(
    overrides: [
      engineProvider.overrideWithValue(Engine()),
      dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
      clientVersionProvider.overrideWithValue('1'),
      resolverProvider.overrideWithValue(
        StreamResolver((id, token) async => throw StateError('offline')),
      ),
    ],
  ),
);

Json _entity(String id, String title, String page) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {'text': title},
            ],
          },
        },
      },
    ],
    'navigationEndpoint': {
      'browseEndpoint': {
        'browseId': id,
        'browseEndpointContextSupportedConfigs': {
          'browseEndpointContextMusicConfig': {'pageType': page},
        },
      },
    },
  },
};

void main() {
  test('one general search gives the top result, artists and albums', () {
    final artist = 'UC${'a' * 22}', other = 'UC${'b' * 22}';
    final found = parseOverview({
      'contents': [
        _entity(other, 'Another', 'MUSIC_PAGE_TYPE_ARTIST'),
        {
          'musicCardShelfRenderer': {
            'title': {
              'runs': [
                {
                  'text': 'Bon Jovi',
                  'navigationEndpoint': {
                    'browseEndpoint': {'browseId': artist},
                  },
                },
              ],
            },
          },
        },
        _entity(artist, 'Bon Jovi', 'MUSIC_PAGE_TYPE_ARTIST'),
        _entity('UC${'c' * 22}', 'A listener', 'MUSIC_PAGE_TYPE_USER_CHANNEL'),
        _entity('MPREb_1', 'Slippery When Wet', 'MUSIC_PAGE_TYPE_ALBUM'),
      ],
    });
    expect(found.top, isNull);
    expect(found.artists.map((e) => e['id']), [artist, other]);
    expect(found.albums.map((e) => e['title']), ['Slippery When Wet']);
  });

  test('play counts are read from the catalogue', () {
    expect(parsePlays('Queen • 5:55 • 2.7bn plays'), 2700000000);
    expect(parsePlays('31m plays'), 31000000);
    expect(parsePlays('6.6k views'), 6600);
    expect(parsePlays('291 plays'), 291);
    expect(parsePlays('Song • Queen'), 0);
  });

  group('Ranking', () {
    List<String> artists(String q, List<Track> songs, {Track? top}) => [
      for (final s in rankSongs(q, songs, top: top)) '${s.artist}: ${s.title}',
    ];

    test('the known recording comes before covers and other songs', () {
      final top = _song('Uma Canção (Ao Vivo)', 'Cover Singer');
      final list = artists('uma cancao', [
        _song('A Canção', 'Someone', 300000),
        _song('Uma Canção', 'Small Band', 5000),
        _song('Uma Canção', 'The Original', 31000000),
        _song('Outra / Uma Canção (Ao Vivo)', 'The Original', 205000000),
      ], top: top);
      expect(list.first, 'The Original: Uma Canção');
      expect(list[1], 'Small Band: Uma Canção');
      expect(list, hasLength(5), reason: 'nothing is lost');
    });

    test('an artist search keeps the order of the catalogue', () {
      final songs = [
        _song('Second Hit', 'Band', 5),
        _song('First Hit', 'Band', 900),
        _song('Third Hit', 'Band', 70),
        _song('Band', 'Other', 9000000),
      ];
      expect(rankSongs('band', songs), songs);
    });

    test('title and artist together find that version', () {
      final list = artists('singer song', [
        _song('Song', 'Famous', 900000000),
        _song('Song', 'Singer', 2000),
      ]);
      expect(list.first, 'Singer: Song');
    });

    test('the song comes before its video, and live only when asked', () {
      final video = _song('Song (Official Video)', 'Singer', 0, 'video');
      final songs = [
        _song('Song', 'Singer', 3000000),
        _song('Song (Live)', 'Singer', 9000000),
      ];
      expect(artists('song', songs, top: video).first, 'Singer: Song');
      expect(artists('song live', songs).first, 'Singer: Song (Live)');
    });

    test('songs come before videos, unless only a video fits', () {
      final cover = _song('Song', 'Cover Girl', 0, 'video');
      // Another singer's video is the catalogue's first pick.
      final songs = [_song('Song', 'Small Band', 900), _song('Other', 'X', 50)];
      expect(artists('song', songs, top: cover).take(2), [
        'Small Band: Song',
        'Cover Girl: Song',
      ]);
      // Found by name, it stays first.
      expect(
        artists('song cover girl', songs, top: cover).first,
        'Cover Girl: Song',
      );
      // Half a title: still the song of that video.
      final video = _song('Long Song Name (Official Video)', 'Duo, Guest', 0, 'video');
      expect(
        artists('long song', [
          _song('Longest Song', 'Y'),
          _song('Long Song Name', 'Duo'),
        ], top: video).first,
        'Duo: Long Song Name',
      );
    });
  });

  test('suggestions: words, artists and songs, earlier searches first', () {
    Json row(String title, {String id = '', String about = ''}) => {
      'musicResponsiveListItemRenderer': {
        'flexColumns': [
          for (final text in [title, about])
            {
              'musicResponsiveListItemFlexColumnRenderer': {
                'text': {
                  'runs': [
                    {'text': text},
                  ],
                },
              },
            },
        ],
        if (id.isNotEmpty)
          'navigationEndpoint': {
            'browseEndpoint': {'browseId': id},
          },
        'thumbnail': {
          'musicThumbnailRenderer': {
            'thumbnail': {
              'thumbnails': [
                {'url': 'https://x/$title'},
              ],
            },
          },
        },
      },
    };
    final found = parseSuggestions({
      'contents': [
        {
          'searchSuggestionRenderer': {
            'suggestion': {
              'runs': [
                {'text': 'band'},
                {'text': ' songs'},
              ],
            },
          },
        },
        row('Band', id: 'UC1', about: 'Artist • 3m'),
        row('Disc', id: 'MPRE1', about: 'Album • Band'),
        row('Show', id: 'MPSP1'),
        row('Tune', about: 'Song • Band • 3m plays'),
      ],
    });
    expect(
      [for (final s in found) (s.text, s.kind, s.subtitle)],
      [
        ('band songs', '', ''),
        ('Band', 'artist', ''),
        ('Disc', 'album', 'Band'),
        ('Tune', '', 'Band'),
      ],
    );
    final all = mergeSuggestions('ban', ['Band songs', 'Other'], found);
    expect(all.first.recent, isTrue);
    expect(all.map((s) => s.text), ['Band songs', 'Band', 'Disc', 'Tune']);
    expect(mergeSuggestions('', ['a', 'b'], const []).map((s) => s.text), ['a', 'b']);
  });

  group('Screen', () {
    Finder key(String k) => find.byKey(ValueKey(k));

    Future<BreezeUiController> open(
      WidgetTester tester, {
      Size size = const Size(412, 915),
    }) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ui = _ui();
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await tester.pumpAndSettle();
      ui.setRoute(BreezeRoute.search);
      await tester.pumpAndSettle();
      return ui;
    }

    for (final size in const [Size(412, 915), Size(1440, 900)]) {
      testWidgets('suggests while typing at $size', (tester) async {
        final ui = await open(tester, size: size);
        final asked = <String>[];
        ui
          ..recordRecentSearch('Band old')
          ..onCatalogSearch = ((_, _) async {})
          ..onSuggest = (q, _) async {
            asked.add(q);
            return const [
              SearchSuggestion('band new'),
              SearchSuggestion('Band', kind: 'artist', id: 'UC1'),
            ];
          };
        final tabs = tester.getRect(key('search-scope-catalog'));
        await tester.enterText(key('search-input'), 'ba');
        await tester.pump(const Duration(milliseconds: 60));
        await tester.enterText(key('search-input'), 'ban');
        await tester.pump();
        expect(find.text('Recently searched'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(asked, ['ban'], reason: 'one question for quick typing');
        expect(find.text('band new'), findsOneWidget);
        // They float below the tabs, which stay where they are.
        expect(tester.getRect(key('search-scope-catalog')), tabs);
        expect(tester.getRect(key('search-suggestions')).top, greaterThan(tabs.bottom));
        expect(
          find.ancestor(
            of: key('search-suggestion-0'),
            matching: find.byType(BreezeGlassSurface),
          ),
          findsOneWidget,
        );

        await tester.tap(find.text('band new'));
        await tester.pumpAndSettle();
        expect(ui.searchState.query, 'band new');
        expect(ui.recentSearches.first, 'band new');
        expect(key('search-suggestions'), findsNothing);
        await tester.pump(const Duration(seconds: 1));
      });
    }

    testWidgets('an empty field shows earlier searches', (tester) async {
      final ui = await open(tester);
      ui
        ..recordRecentSearch('One')
        ..recordRecentSearch('Two');
      ui.setRoute(BreezeRoute.home);
      await tester.pumpAndSettle();
      expect(key('search-suggestions'), findsNothing);
      ui.setRoute(BreezeRoute.search);
      await tester.pumpAndSettle();
      expect(find.text('Recently searched'), findsNWidgets(2));
      await tester.tap(key('search-forget-0'));
      await tester.pumpAndSettle();
      expect(ui.recentSearches, ['One']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('scrolling down loads more; the tab goes back up', (tester) async {
      final ui = await open(tester);
      ui.onCatalogSearch = (_, _) async {};
      var pages = 0;
      ui.onSearchMore = () async {
        pages++;
        ui.addSearchResults([
          for (var i = 0; i < 20; i++) song(100 * pages + i),
          song(1), // Repeated by the catalogue.
        ], hasMore: pages < 3);
      };
      ui
        ..updateSearch(query: 'song')
        ..setSearchResults(tracks: [for (var i = 0; i < 20; i++) song(i)], hasMore: true);
      await tester.pump();
      expect(find.textContaining('Results ('), findsNothing);
      for (var i = 0; i < 12; i++) {
        await tester.drag(key('search-scroll'), const Offset(0, -900));
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.pumpAndSettle();
      expect(pages, 3);
      expect(ui.catalogTracks, hasLength(80));
      expect(key('search-more'), findsNothing);
      expect(ui.searchState.scroll, greaterThan(1000));
      // The field and the tabs do not scroll away.
      expect(key('search-input').hitTestable(), findsOneWidget);
      expect(key('search-scope-library').hitTestable(), findsOneWidget);

      final at = ui.searchState.scroll;
      ui.openEntity(const CatalogEntity('UC1', 'Band', kind: EntityKind.artist));
      // Its loading circle never rests.
      await tester.pump(const Duration(milliseconds: 500));
      ui.closeDetail();
      await tester.pumpAndSettle();
      expect(ui.searchState.scroll, at, reason: 'back from a page: same place');

      ui.setRoute(BreezeRoute.home);
      await tester.pumpAndSettle();
      ui.setRoute(BreezeRoute.search);
      await tester.pumpAndSettle();
      expect(ui.searchState.scroll, 0);
      final field = tester.widget<TextField>(key('search-input'));
      expect(field.focusNode!.hasFocus, isTrue);
      expect(field.controller!.selection.textInside('song'), 'song');
    });
  });
}
