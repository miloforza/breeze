import 'dart:async';
import 'package:breeze_next/ui/i18n/genre_names.dart';
import 'package:breeze_next/ui/i18n/i18n.dart';
import 'package:breeze_next/ui/screens/search_screen.dart' show BreezeSearchScreen, entityNote;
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
    expect(found.best, artist);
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

    test('a namesake hardly anyone played loses to the known song', () {
      final list = artists('uma cancao', [
        _song('Uma Canção', 'The Original', 1700000),
        _song('Uma Canção', 'Nobody', 284),
        _song('Another', 'Someone', 9000),
      ]);
      expect(list, [
        'The Original: Uma Canção',
        'Someone: Another',
        'Nobody: Uma Canção',
      ]);
    });

    test('a title in two scripts is found by its Latin name', () {
      final list = artists('fukai mori', [
        _song('深い森 - Fukai Mori', 'Do As Infinity', 64000000),
        _song('My will', 'dream', 11000000),
        _song('Fukai Mori', 'Shiro Von', 6200),
      ]);
      expect(list.first, 'Do As Infinity: 深い森 - Fukai Mori');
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

  test('suggestions: artists, then words, then albums and songs', () {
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
    expect(all.map((s) => s.text), ['Band', 'Band songs', 'Disc', 'Tune']);
    expect(all[1].recent, isTrue);
    // Opened before: at once, with the photo, before the catalogue answers.
    const known = [
      CatalogEntity('UC9', 'Bandits', thumbnail: 'https://x/9'),
      CatalogEntity('UC1', 'Band', thumbnail: 'https://x/1'),
      CatalogEntity('UC2', 'Someone else'),
    ];
    final early = mergeSuggestions('band', const [], const [], known: known);
    expect(early.map((s) => s.text), ['Band', 'Bandits']);
    expect(early.first.thumbnail, 'https://x/1');
    // A name that does not fit the words, as after a typo, comes later.
    expect(mergeSuggestions('bnad', const [], found).first.text, 'band songs');
    expect(mergeSuggestions('', ['a', 'b'], const []).map((s) => s.text), ['a', 'b']);
  });

  group('One list', () {
    CatalogEntity artist(String id, String name) =>
        CatalogEntity(id, name, kind: EntityKind.artist);
    CatalogEntity album(String id, String name, String by) => CatalogEntity(
      id,
      name,
      subtitle: 'Album • $by • 2024',
      kind: EntityKind.album,
    );
    List<String> names(List<Object> items) => [
      for (final o in items) o is Track ? o.title : (o as CatalogEntity).title,
    ];

    test('a song leads, its singer follows, lookalikes stay out', () {
      final songs = [
        _song('Espresso', 'Sabrina Carpenter'),
        for (var i = 0; i < 6; i++) _song('Other $i', 'X'),
      ];
      final items = mixResults('espresso', songs, [
        artist('UC1', 'Espresso Martini Bar'),
        artist('UC2', 'Sabrina Carpenter'),
        album('A3', 'Espresso Romano', 'Cafe'),
        album('A1', 'Espresso', 'Sabrina Carpenter'),
        album('A2', 'Tea', 'Nobody'),
      ], best: 'A1');
      expect(names(items), [
        'Espresso', 'Sabrina Carpenter', 'Other 0', 'Other 1', 'Other 2', //
        'Espresso', 'Espresso Romano', 'Other 3', 'Other 4', 'Other 5',
      ]);
      expect(items.first, songs.first);
      expect(items.whereType<Track>(), songs, reason: 'no song is lost');
    });

    test('an artist leads when their name is searched', () {
      final songs = [for (var i = 0; i < 6; i++) _song('Hit $i', 'Queen')];
      final items = mixResults('queen', songs, [
        artist('UC2', 'Queen Tribute Channel'),
        artist('UC1', 'Queen'),
        album('A1', 'Jazz', 'Queen'),
      ]);
      expect(names(items), [
        'Queen', 'Hit 0', 'Hit 1', 'Hit 2', 'Hit 3', 'Jazz', 'Hit 4', 'Hit 5', //
      ]);
    });
  });

  test('explicit songs and the notes of albums are read', () {
    Json row(String id, {bool explicit = false}) => {
      'musicResponsiveListItemRenderer': {
        'playlistItemData': {'videoId': id},
        'flexColumns': [
          {
            'musicResponsiveListItemFlexColumnRenderer': {
              'text': {
                'runs': [
                  {'text': 'Song'},
                ],
              },
            },
          },
        ],
        if (explicit)
          'badges': [
            {
              'musicInlineBadgeRenderer': {
                'icon': {'iconType': 'MUSIC_EXPLICIT_BADGE'},
              },
            },
          ],
      },
    };
    final page = parseCatalog({
      'contents': [row('a' * 11, explicit: true), row('b' * 11)],
    }, 'songs');
    expect(page.tracks.map(isExplicit), [true, false]);

    String note(EntityKind kind, String subtitle) =>
        entityNote(CatalogEntity('x', 'X', kind: kind, subtitle: subtitle));
    expect(note(EntityKind.album, 'Single • Band • 2024'), 'Single · Band · 2024');
    expect(note(EntityKind.album, ''), 'Album');
    expect(note(EntityKind.artist, 'Artist • 3m monthly audience'), 'Artist');
    expect(note(EntityKind.playlist, 'Playlist • Someone • 1.2m views'), 'Playlist · Someone');
    expect(note(EntityKind.playlist, 'Someone • 50 songs'), 'Playlist · Someone');
  });

  test('genres are named in the language of the app', () {
    addTearDown(() => setLanguage('en'));
    expect(genreName('Feel-good'), 'Feel-good');
    setLanguage('pt-BR');
    expect(genreName('Feel-good'), 'Alto astral');
    expect(genreName('Feel\u2011good'), 'Alto astral');
    expect(genreName('Samba & pagode'), 'Samba e pagode');
    expect(genreName('R&B and soul'), 'R&B e soul');
    expect(genreName('Country'), 'Country', reason: 'music, not a place');
    expect(genreName('Rock'), 'Rock');
    expect(genreName('Something new'), 'Something new');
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
        await tester.enterText(key('search-input'), 'ba');
        await tester.pump(const Duration(milliseconds: 60));
        await tester.enterText(key('search-input'), 'ban');
        await tester.pump();
        expect(find.text('Recently searched'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(asked, ['ban'], reason: 'one question for quick typing');
        expect(find.text('band new'), findsOneWidget);
        // The artist comes first, and all of it floats below the bar.
        expect(
          tester.getRect(find.text('Band')).top,
          lessThan(tester.getRect(find.text('band new')).top),
        );
        expect(
          tester.getRect(key('search-suggestions')).top,
          greaterThan(tester.getRect(key('search-filters')).bottom),
        );
        expect(key('search-scope-catalog'), findsNothing);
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

    testWidgets('nothing opens until the bar is pressed', (tester) async {
      final ui = await open(tester);
      ui
        ..recordRecentSearch('One')
        ..recordRecentSearch('Two')
        ..recordOpened(_song('Tune', 'Band'))
        ..setRoute(BreezeRoute.home);
      await tester.pumpAndSettle();
      ui.setRoute(BreezeRoute.search);
      await tester.pumpAndSettle();
      TextField field() => tester.widget<TextField>(key('search-input'));
      expect(field().focusNode!.hasFocus, isFalse);
      expect(key('search-category-tiles'), findsOneWidget);
      expect(key('search-recent'), findsNothing);
      expect(key('search-scope-library'), findsNothing);
      expect(key('search-close'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(BreezeSearchScreen),
          matching: find.text('Search'),
        ),
        findsNothing,
        reason: 'no title',
      );

      await tester.tap(key('search-input'));
      await tester.pumpAndSettle();
      expect(key('search-category-tiles'), findsOneWidget, reason: 'stays put');
      expect(key('search-scope-library'), findsOneWidget);
      // What was looked at before is under the cards.
      await tester.scrollUntilVisible(
        key('search-forget-0'),
        300,
        scrollable: find
            .descendant(
              of: key('search-scroll'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Tune'), findsOneWidget);
      await tester.tap(key('search-forget-0'));
      await tester.pumpAndSettle();
      expect(ui.recentSearches, ['One']);
      await tester.tap(find.text('One'));
      await tester.pumpAndSettle();
      expect(ui.searchState.query, 'One');
      await tester.tap(key('search-close'));
      await tester.pumpAndSettle();
      expect(ui.searchState.query, '');
      expect(field().focusNode!.hasFocus, isFalse);
      expect(key('search-category-tiles'), findsOneWidget);

      // Back does the same as the round X, and only then leaves the page.
      await tester.tap(key('search-input'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        key('search-clear-recent'),
        300,
        scrollable: find
            .descendant(
              of: key('search-scroll'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(key('search-clear-recent'));
      await tester.pumpAndSettle();
      expect(ui.recentOpened, isEmpty);
      expect(key('search-recent'), findsNothing);
      expect(ui.handleBack(), isTrue);
      expect(ui.route, BreezeRoute.search);
      expect(ui.searchOpen, isFalse);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('one list; a filter asks only when it is chosen', (tester) async {
      final ui = await open(tester);
      final asked = <(String, bool)>[];
      ui
        ..onCatalogSearch = ((_, _) async {})
        ..onSearchFilter = (q, filter, more) async {
          asked.add((filter, more));
          ui.setFilterResults(q, filter, [
            const CatalogEntity('PL1', 'Party', kind: EntityKind.playlist),
          ]);
        };
      final video = _song('Clip', 'Band', 0, 'video');
      final song = _song('Tune', 'Band');
      setExplicit(song);
      await tester.enterText(key('search-input'), 'band');
      ui.setSearchResults(
        tracks: [song, video],
        entities: [
          const CatalogEntity('UC1', 'Band', kind: EntityKind.artist),
          const CatalogEntity('UC2', 'Band Camp Kids', kind: EntityKind.artist),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('Music video · Band'), findsOneWidget);
      expect(key('search-explicit'), findsOneWidget);
      expect(key('search-row-UC2'), findsNothing);
      expect(
        tester.getRect(key('search-row-UC1')).top,
        lessThan(tester.getRect(key('search-row-${song.id}')).top),
      );
      await tester.tap(key('search-filter-songs'));
      await tester.pumpAndSettle();
      expect(key('search-row-${video.id}'), findsNothing);
      expect(asked, isEmpty, reason: 'songs are there already');
      await tester.ensureVisible(key('search-filter-playlists'));
      await tester.pumpAndSettle();
      await tester.tap(key('search-filter-playlists'));
      await tester.pumpAndSettle();
      expect(asked, [('playlists', false)]);
      expect(find.text('Party'), findsOneWidget);
      ui
        ..setSearchFilter('')
        ..setSearchFilter('playlists');
      await tester.pumpAndSettle();
      expect(asked, hasLength(1), reason: 'already known');

      // A visit to the playlist keeps the filter; other words drop it.
      await tester.tap(find.text('Party'));
      await tester.pump(const Duration(milliseconds: 500));
      ui.closeDetail();
      await tester.pumpAndSettle();
      expect(ui.searchFilter, 'playlists');
      expect((ui.recentOpened.first as CatalogEntity).id, 'PL1');
      await tester.enterText(key('search-input'), 'band x');
      await tester.pumpAndSettle();
      expect(ui.searchFilter, '');
      // An answer to the words before comes too late.
      ui.setFilterResults('band', 'videos', [video]);
      expect(ui.filterPage('videos'), isNull);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a song plays by itself, not with the other results', (
      tester,
    ) async {
      final ui = await open(tester);
      ui.onCatalogSearch = (_, _) async {};
      final songs = [for (final n in ['One', 'Two', 'Three']) _song(n, 'Band')];
      await tester.enterText(key('search-input'), 'band');
      ui.setSearchResults(tracks: songs);
      await tester.pumpAndSettle();
      await tester.tap(key('search-row-${songs[1].id}'));
      await tester.pump(const Duration(seconds: 1));
      expect(ui.currentTrack?.id, songs[1].id);
      expect(ui.timeline.entries.map((e) => e.track.id), [songs[1].id]);
    });

    testWidgets('the bar says when only the library is searched', (tester) async {
      final ui = await open(tester);
      ui.onCatalogSearch = (_, _) async {};
      await tester.tap(key('search-input'));
      await tester.pumpAndSettle();
      await tester.tap(key('search-scope-library'));
      await tester.pumpAndSettle();
      await tester.enterText(key('search-input'), 'x');
      await tester.pumpAndSettle();
      expect(key('search-filters'), findsNothing);
      await tester.tap(key('search-in-library'));
      await tester.pumpAndSettle();
      expect(ui.searchState.scope, Scope.catalog);
      expect(ui.searchState.query, 'x');
      expect(key('search-in-library'), findsNothing);
      expect(key('search-filters'), findsOneWidget);
    });

    test('what was opened and known artists are kept', () async {
      final ui = _ui(), id = 'UC${'a' * 22}';
      ui
        ..setRoute(BreezeRoute.search)
        ..openEntity(CatalogEntity(id, 'Band', kind: EntityKind.artist))
        ..recordOpened(_song('Tune', 'Band'));
      final next = _ui()..applySettings(ui.settingsJson);
      expect(next.recentOpened, hasLength(2));
      expect((next.recentOpened.first as Track).title, 'Tune');
      next.suggestFor('ban');
      expect(next.suggestions.single.id, id);
      next.clearData(searches: true);
      next.suggestFor('ban');
      expect(next.suggestions, isEmpty);
      expect(next.recentOpened, isEmpty);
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
      expect(key('search-filters').hitTestable(), findsOneWidget);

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
      expect(field.focusNode!.hasFocus, isFalse);
      expect(field.controller!.text, 'song');
    });
  });
}
