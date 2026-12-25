import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/genre_card.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

Map<String, Object?> _text(String text, [Map<String, Object?>? at]) => {
  'musicResponsiveListItemFlexColumnRenderer': {
    'text': {
      'runs': [
        {'text': text, 'navigationEndpoint': ?at},
      ],
    },
  },
};

Map<String, Object?> _list(String id, String title, String by) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [_text(title), _text(by)],
    'navigationEndpoint': {
      'browseEndpoint': {'browseId': 'VL$id'},
    },
  },
};

Map<String, Object?> _song(String id, String title) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      _text(title, {
        'watchEndpoint': {'videoId': id},
      }),
      _text('Somebody'),
    ],
  },
};

Map<String, Object?> _shelf(List<Object> items) => {
  'musicShelfRenderer': {'contents': items},
};

void main() {
  /// YouTube with lists that fit and lists that do not. [broken] fails it.
  Catalog catalog(List<String> asked, {bool Function(String)? broken}) =>
      Catalog(
        stub((o) {
          final data = o.data as Map;
          final what = '${data['query'] ?? data['browseId']}';
          final own = '${data['params']}'.startsWith('EgeK');
          asked.add(what);
          if (broken?.call(what) ?? false) throw StateError('offline');
          return (
            200,
            switch (what) {
              'anime openings' when !own => _shelf([
                _list('op1', 'Best Anime Openings', 'one • 32m views'),
                _list('op2', 'Sports Anime OP', 'two • 173k views'),
                _list('op3', 'anime openings', 'nobody • 12 views'),
                _list('mix', 'Openings & Endings', 'three • 4.6m views'),
                _list('bad', 'Hentai openings', 'four • 9m views'),
                _list('pop', 'Popular songs', 'five • 9m views'),
              ]),
              'anime classics openings' => _shelf([
                _list('op1', 'Best Anime Openings', 'one • 32m views'),
                _list('90s', "90'S ANIME OPENINGS", 'seven • 3.3m views'),
              ]),
              'underrated anime openings' => _shelf([
                _list('gem', 'underrated anime OPs', 'eight • 68k views'),
                _list('new', 'Underrated anime openings', 'nine • 14 views'),
                _list('op1', 'Best Anime Openings', 'one • 32m views'),
              ]),
              'underrated anime songs' => _shelf([
                _list('gem', 'underrated anime OPs', 'eight • 68k views'),
                _list('gm2', 'Hidden gem anime songs', 'ten • 6.3k views'),
              ]),
              'anime endings' => _shelf([
                _list('mix', 'Openings & Endings', 'three • 4.6m views'),
                _list('ed1', 'Anime Endings', 'six • 2m views'),
                _list('leg', 'Legends', 'six • 2m views'),
              ]),
              'anime' || 'anime openings' => _shelf([
                _list('a24', 'Anime Hits 2024', 'YouTube Music • 50 songs'),
                _list('hip', 'Hip-Hop Classics', 'YouTube Music • 92 songs'),
                _list('big', 'Anime Big Hits', 'YouTube Music • 114 songs'),
                _list('son', 'Anison! -Anime Songs-', 'YouTube Music • 9 songs'),
              ]),
              'VLbig' => _shelf([
                for (var i = 0; i < 14; i++) _song('song-id-1${10 + i}'.substring(0, 11), 'Theme $i'),
              ]),
              _ => throw StateError(what),
            },
          );
        }),
        '1',
      );

  test('the page: only what belongs there, each list once', () async {
    final asked = <String>[], page = await catalog(asked).animePage();
    final ids = {for (final s in page) s.title: s.entities.map((e) => e.id)};
    expect(ids.keys, [
      'Openings', 'Endings', 'Iconic songs', 'Hidden gems', 'Anime playlists',
    ]);
    expect(ids['Openings'], ['VLop1', 'VLop2', 'VL90s']);
    expect(ids['Hidden gems'], ['VLgem', 'VLgm2']);
    expect(ids['Endings'], ['VLed1', 'VLmix']);
    expect(ids['Anime playlists'], ['VLbig', 'VLa24', 'VLson']);
    expect(page[2].tracks, hasLength(14));
    // Seven searches and the one playlist, nothing per result.
    expect(asked, hasLength(8));
  });

  test('a search that fails leaves the rest; all failing says so', () async {
    final page = await catalog([], broken: (q) => q == 'anime endings')
        .animePage();
    expect(page.map((s) => s.title), isNot(contains('Endings')));
    expect(page, hasLength(4));
    await expectLater(
      catalog([], broken: (_) => true).animePage(),
      throwsA(anything),
    );
  });

  for (final (name, size) in const [
    ('phone', Size(390, 844)),
    ('PC', Size(1400, 900)),
    ('TV', Size(960, 540)),
  ]) {
    testWidgets('the card opens the page, $name', (tester) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(Engine()),
          dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
          clientVersionProvider.overrideWithValue('1'),
          resolverProvider.overrideWithValue(
            StreamResolver((id, token) async => throw StateError('offline')),
          ),
        ],
      );
      final tv = name == 'TV', ui = BreezeUiController(container);
      final page = await tester.runAsync(() => catalog([]).animePage());
      ui
        ..isTv = tv
        ..onOpenEntity = (e) async => ui.showDetail(e, page!);
      await tester.pumpWidget(
        BreezeApp(controller: ui, loadNetworkImage: false),
      );
      Future<void> rest() async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await rest();
      ui.setRoute(BreezeRoute.search);
      await rest();
      final card = find.byKey(ValueKey(tv ? 'tv-search-anime' : 'search-anime'));
      // There even when YouTube's own genres are not.
      expect(card, findsOneWidget);
      expect(
        tester
            .widgetList<GenreCard>(find.byType(GenreCard))
            .where((c) => c.title == 'Anime')
            .single
            .art,
        'anime',
      );
      await tester.ensureVisible(card);
      await rest();
      await tester.tap(card, warnIfMissed: false);
      await rest();
      if (tv && ui.route != BreezeRoute.detail) {
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await rest();
      }
      expect(ui.detail?.entity.id, animeGenre.id);
      expect(find.text('Best Anime Openings'), findsWidgets);
      expect(tester.takeException(), isNull);

      // Play starts the iconic songs.
      final play = tv
          ? find.text('Play')
          : find.byKey(const ValueKey('detail-play'));
      expect(play, findsWidgets);
      if (!tv) {
        await tester.tap(play);
        await rest();
        expect(ui.currentTrack?.title, 'Theme 0');
        await ui.player.clear();
      }
      ui.closeDetail();
      await rest();
      expect(ui.route, BreezeRoute.search);
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
