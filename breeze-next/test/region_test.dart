import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:breeze_next/src/region.dart';
import 'package:breeze_next/ui/components/region_options.dart';
import 'package:breeze_next/ui/i18n/i18n.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

Json _runs(String text) => {
  'runs': [
    {'text': text},
  ],
};

Json _open(String id, String page) => {
  'browseEndpoint': {
    'browseId': id,
    'browseEndpointContextSupportedConfigs': {
      'browseEndpointContextMusicConfig': {'pageType': 'MUSIC_PAGE_TYPE_$page'},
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

Json _list(String title, String id) => {
  'musicTwoRowItemRenderer': {
    'title': _runs(title),
    'navigationEndpoint': _open('VL$id', 'PLAYLIST'),
  },
};

Json _artist(String name, String id) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {'text': _runs(name)},
      },
    ],
    'navigationEndpoint': _open(id, 'ARTIST'),
  },
};

Json _song(String id, String title) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': id},
    'flexColumns': [
      for (final text in [title, 'Somebody'])
        {
          'musicResponsiveListItemFlexColumnRenderer': {'text': _runs(text)},
        },
    ],
  },
};

Json _genre(String name) => {
  'musicNavigationButtonRenderer': {
    'buttonText': _runs(name),
    'clickCommand': {
      'browseEndpoint': {
        'browseId': 'FEmusic_moods_and_genres_category',
        'params': name,
      },
    },
  },
};

/// YouTube Music with charts of its own for every country.
Dio _youtube(List<String> asked, {bool charts = true}) => stub((o) {
  final body = object(o.data);
  final id = '${body['browseId'] ?? ''}';
  if (id == 'FEmusic_charts') {
    final country = '${((body['formData'] as Json)['selectedValues'] as List).single}';
    asked.add(country);
    if (!charts) return (500, <String, Object?>{});
    return (
      200,
      <String, Object?>{
        'x': [
          _shelf('Video charts', [
            _list('Trending 20 $country', 'PLtrending$country'),
            _list('Daily top music videos – $country', 'PLdaily$country'),
            _list('Top 100 Music Videos $country', 'PLweekly$country'),
          ]),
          _shelf('Top artists', [_artist('Star of $country', 'UCstar$country')]),
        ],
      },
    );
  }
  if (id.startsWith('VLPLdaily')) {
    return (
      200,
      <String, Object?>{
        'x': [
          _shelf('', [_song('hitsong00${id.substring(9)}', 'Hit of ${id.substring(9)}')]),
        ],
      },
    );
  }
  if (id == 'FEmusic_home') {
    return (
      200,
      <String, Object?>{
        'x': _shelf('Everyday', [_list('Quiet hours', 'PLquiet')]),
      },
    );
  }
  if (id == 'FEmusic_moods_and_genres') {
    return (
      200,
      <String, Object?>{
        'x': [for (final g in ['Chill', 'J-Pop', 'MPB', 'Sertanejo']) _genre(g)],
      },
    );
  }
  return (404, <String, Object?>{});
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => setLanguage('en'));

  test('Every country has a name, once, in both languages', () {
    expect(musicCountries.length, 68);
    expect({for (final c in musicCountries) c.$1}.length, 68);
    expect(musicRegionOptions().first, (autoRegion, 'Automatic'));
    setLanguage('pt-BR');
    final names = [for (final o in musicRegionOptions()) t(o.$2)];
    expect(names, containsAllInOrder(['Alemanha', 'Brasil', 'Japão']));
    expect(names.indexOf('Áustria'), lessThan(names.indexOf('Brasil')));
    expect(musicRegionOf('JP'), 'JP');
    // The live app's "Off" and anything odd.
    for (final odd in ['off', 'jp', '', null, 7]) {
      expect(musicRegionOf(odd), autoRegion);
    }
  });

  group('Home', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('breeze-region'));
    tearDown(() => dir.deleteSync(recursive: true));
    Future<DesktopBreeze> boot(Dio http) => DesktopBreeze.boot(
      dataDir: dir,
      engine: Engine(),
      executor: NativeDatabase(File('${dir.path}/breeze.db')),
      http: http,
      extract: (id, token) async => [audio(id)],
      mediaControls: false,
    );
    List<String> titles(DesktopBreeze app) => [
      for (final s in app.ui.homeSections) s.title,
    ];
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 300 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ok(), isTrue);
    }

    test('shows what the chosen country plays, and remembers it', () async {
      final asked = <String>[];
      var app = await boot(_youtube(asked));
      await app.ui.refreshHome();
      expect(asked, isEmpty, reason: 'Automatic is left to YouTube Music');
      expect(titles(app), ['Everyday']);
      expect(app.ui.genres.first.title, 'Chill');

      app.ui.setMusicRegion('BR');
      await until(() => titles(app).length == 3);
      expect(titles(app), ['Popular in Brazil', 'Top artists in Brazil', 'Everyday']);
      expect(app.ui.homeSections.first.tracks.single.title, 'Hit of BR');
      expect(app.ui.homeSections[1].entities.single.title, 'Star of BR');
      expect(
        [for (final g in app.ui.genres) g.title],
        ['MPB', 'Sertanejo', 'Chill', 'J-Pop'],
      );

      // Changed again before the first answer came.
      app.ui.setMusicRegion('DE');
      app.ui.setMusicRegion('JP');
      await until(
        () => !app.ui.homeLoading && titles(app).first == 'Popular in Japan',
      );
      expect(app.ui.genres.first.title, 'J-Pop');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await app.dispose();

      app = await boot(_youtube(asked));
      expect(app.ui.musicRegion, 'JP');
      app.ui.setMusicRegion(autoRegion);
      await until(() => !app.ui.homeLoading && titles(app).length == 1);
      await app.dispose();
    });

    test('is whole when the charts do not answer', () async {
      final app = await boot(_youtube([], charts: false));
      app.ui.setMusicRegion('BR');
      await until(() => titles(app).isNotEmpty);
      expect(titles(app), ['Everyday']);
      expect(app.ui.homeError, isNull);
      await app.dispose();
    });
  });

  for (final tv in [false, true]) {
    testWidgets('It is in Settings${tv ? ' on TV' : ''}', (tester) async {
      tester.view
        ..physicalSize = tv ? const Size(1280, 720) : const Size(412, 892)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ui = BreezeUiController(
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
      )..isTv = tv;
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await settle();
      ui
        ..openSettings.add('language')
        ..setRoute(BreezeRoute.settings);
      await settle();
      expect(find.text('Music region'), findsOneWidget);
      final field = find.byKey(
        ValueKey(tv ? 'tv-settings-region' : 'settings-region'),
      );
      expect(field, findsOneWidget);
      if (!tv) {
        await tester.ensureVisible(field);
        await tester.tap(field);
        await settle();
        await tester.tap(find.text('Argentina'));
        await settle();
        expect(ui.musicRegion, 'AR');
        expect(ui.settingsJson['musicRegion'], 'AR');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }
}
