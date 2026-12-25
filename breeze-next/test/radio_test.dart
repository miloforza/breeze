import 'dart:async';
import 'dart:convert';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/state/radio_state.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

Json row(int i, {String? url, int bitrate = 128, Object hls = 0}) => {
  'stationuuid': 'u$i',
  'name': ' Rádio  $i ',
  'url': 'https://old.example/$i',
  'url_resolved': url ?? 'https://radio.example/$i.mp3',
  'favicon': 'https://radio.example/$i.png',
  'countrycode': 'BR',
  'tags': 'pop,hits,mpb,too many',
  'codec': 'MP3',
  'bitrate': bitrate,
  'hls': hls,
};

RadioBrowser browser(
  FutureOr<(int, Object)> Function(RequestOptions) respond, {
  Map<String, Json>? kept,
  bool secureOnly = false,
}) {
  final store = kept ?? {};
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (o, handler) async {
        try {
          final (code, data) = await respond(o);
          handler.resolve(
            Response(requestOptions: o, statusCode: code, data: data),
          );
        } catch (e) {
          handler.reject(DioException(requestOptions: o, error: e));
        }
      },
    ),
  );
  return RadioBrowser(
    dio,
    load: () async => store['radio'],
    save: (j) async => store['radio'] = j,
    secureOnly: secureOnly,
  );
}

/// An engine that knows what a station says it is playing.
class _LiveEngine extends Engine implements LiveTitles {
  final titles = StreamController<({int generation, String title})>.broadcast(
    sync: true,
  );
  @override
  Stream<({int generation, String title})> get liveTitles => titles.stream;
}

Finder key(String k) => find.byKey(ValueKey(k));
const all = (name: '', country: '', tag: '');

void main() {
  test('the time zone tells the country', () {
    const table =
        '# a note\nBR\t-2332-04637\tAmerica/Sao_Paulo\tBrazil\n'
        'GB\t+513030-0000731\tEurope/London\n';
    expect(BreezeRadio.zoneCountry('America/Sao_Paulo', table), 'BR');
    expect(BreezeRadio.zoneCountry('Europe/London', table), 'GB');
    expect(BreezeRadio.zoneCountry('Etc/UTC', table), isNull);
  });

  tearDown(() => BreezeRadio.homeCountry = () => 'BR');

  group('Stations', () {
    test('a directory row becomes a station, and survives saving', () {
      final s = stationTrack(row(1))!;
      expect(s.live, isTrue);
      expect((s.title, s.artist), ('Rádio 1', 'pop, hits, mpb'));
      expect(s.url, 'https://radio.example/1.mp3');
      expect(s.duration, 0);
      expect(s.radio!['country'], 'BR');
      final again = Track.fromJson(s.toJson());
      expect(again.toJson(), s.toJson());
      expect(again.live, isTrue);
    });

    test('bad and private addresses are refused', () {
      for (final url in [
        'ftp://radio.example/a',
        'https://user:pass@radio.example/a',
        'http://127.0.0.1/a',
        'http://192.168.0.4:8000/a',
        'http://router.local/a',
        'http://[::1]/a',
        'javascript:alert(1)',
      ]) {
        expect(stationTrack(row(1, url: url)), isNull, reason: url);
      }
    });

    test('a stream typed in by hand', () {
      final s = customStation('radio.example/live/stream.m3u8', name: 'Mine');
      expect(s.url, 'https://radio.example/live/stream.m3u8');
      expect((s.title, s.radio!['hls'], s.radio!['custom']), (
        'Mine',
        true,
        true,
      ));
      expect(customStation('http://radio.example:8000/a').title, 'radio.example');
      expect(() => customStation('not an address'), throwsFormatException);
      expect(
        playsHere(customStation('http://a.example/x'), secureOnly: true),
        isFalse,
      );
    });

    test('stations never enter playlists, likes, history or rooms', () {
      final s = stationTrack(row(1))!;
      final library = Library.empty();
      expect(library.recordPlay(s).history, isEmpty);
      expect(library.react(s, Reaction.like).reaction(s.id), isNull);
      expect(
        () => QueueEntry.received(QueueEntry(s, id: 'q').toJson()),
        throwsFormatException,
      );
      final mixed = Timeline([
        QueueEntry(s, id: 'a'),
        entry(1),
        QueueEntry(s, id: 'b'),
        entry(2),
      ], index: 1);
      final clean = mixed.withoutLive();
      expect(clean.entries.map((e) => e.queueId), ['q1', 'q2']);
      expect(clean.current!.queueId, 'q1');
      expect(Timeline([QueueEntry(s, id: 'a')], index: 0).withoutLive().entries,
          isEmpty);
    });
  });

  group('Radio Browser', () {
    test('a server that is down is skipped, and the working one kept', () async {
      final hosts = <String>[];
      final b = browser((o) {
        hosts.add(o.uri.host);
        if (o.uri.host.startsWith('de1')) throw StateError('down');
        return (200, o.path.contains('servers') ? <Object>[] : [row(1)]);
      });
      final page = await b.stations(all);
      expect((page.stations.length, page.saved), (1, false));
      expect(hosts.take(2), [
        'de1.api.radio-browser.info',
        'fi1.api.radio-browser.info',
      ]);
      hosts.clear();
      await b.stations((name: 'x', country: '', tag: ''));
      expect(hosts.first, 'fi1.api.radio-browser.info');
      expect(hosts.any((h) => h.contains('youtube')), isFalse);
    });

    test('asks only for what is wanted, once', () async {
      final asked = <Uri>[];
      final b = browser((o) {
        asked.add(o.uri);
        return (200, o.path.contains('servers') ? <Object>[] : [row(1), row(1)]);
      }, secureOnly: true);
      const q = (name: 'nova', country: 'BR', tag: 'mpb');
      expect((await b.stations(q)).stations, hasLength(1), reason: 'no twins');
      await b.stations(q);
      final searches = asked.where((u) => u.path.contains('search')).toList();
      expect(searches, hasLength(1));
      expect(searches.single.queryParameters, containsPair('name', 'nova'));
      expect(
        searches.single.queryParameters,
        containsPair('countrycode', 'BR'),
      );
      expect(searches.single.queryParameters, containsPair('tag', 'mpb'));
      expect(searches.single.queryParameters, containsPair('is_https', 'true'));
    });

    test('Android leaves out streams it could not open', () async {
      final b = browser(
        (o) => (200, [row(1, url: 'http://radio.example/1'), row(2)]),
        secureOnly: true,
      );
      expect((await b.stations(all)).stations.map((s) => s.title), ['Rádio 2']);
    });

    test('offline, the last list is still there', () async {
      final kept = <String, Json>{};
      var up = true;
      (int, Object) respond(RequestOptions o) =>
          up ? (200, [row(1), row(2)]) : throw StateError('no internet');
      await browser(respond, kept: kept).stations(all);
      up = false;
      final page = await browser(respond, kept: kept).stations(all);
      expect((page.stations.length, page.saved), (2, true));
      await expectLater(
        browser(respond, kept: kept).stations(
          (name: 'other', country: '', tag: ''),
        ),
        throwsA(anything),
      );
    });
  });

  group('Playing', () {
    late _LiveEngine engine;
    late ProviderContainer container;
    late BreezeUiController ui;

    setUp(() {
      BreezeRadio.homeCountry = () => 'BR';
      engine = _LiveEngine();
      container = ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(engine),
          dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
          clientVersionProvider.overrideWithValue('1'),
          resolverProvider.overrideWithValue(
            StreamResolver((id, token) async => throw StateError('offline')),
          ),
        ],
      );
      ui = BreezeUiController(container);
    });

    Future<Track> play([int i = 1]) async {
      final s = stationTrack(row(i))!;
      await ui.playTrack(s, contextTracks: [for (var n = 1; n < 4; n++) stationTrack(row(n))!]);
      await Future<void>.delayed(Duration.zero);
      engine.signals.add(AudioEvent(engine.generation, Signal.ready));
      return s;
    }

    test('what the station says shows under its name', () async {
      final s = await play();
      expect(ui.isLive, isTrue);
      expect(ui.nowArtist, s.artist);
      engine.titles.add((generation: engine.generation, title: ' - Elis - Águas - '));
      expect(ui.nowArtist, 'Elis - Águas');
      engine.titles.add((generation: engine.generation - 1, title: 'Old song'));
      expect(ui.nowArtist, 'Elis - Águas', reason: 'from the station before');
      expect(ui.qualityLabel, contains('128 kbps'));
    });

    test('nothing to seek, no end of track, previous is the station before',
        () async {
      await play(2);
      engine.log.clear();
      await ui.seekTo(const Duration(seconds: 30));
      await ui.seekBy(const Duration(seconds: 10));
      expect(engine.log.where((l) => l.startsWith('seek')), isEmpty);
      ui.setSleepTimer(endOfTrack: true);
      expect(ui.sleepTimerLabel, 'Off');
      await ui.previousTrack();
      expect(ui.currentTrack!.title, 'Rádio 1');
    });

    test('like keeps the station; the library stays as it was', () async {
      final s = await play();
      ui.toggleLike();
      expect(ui.isFavoriteStation(s), isTrue);
      expect(ui.reactionFor(s.id), Reaction.like);
      expect(ui.library.toJson()['liked'] ?? const [], isEmpty);
      ui
        ..toggleDislike()
        ..toggleDownload();
      expect(ui.toast, isNotNull);
      expect(ui.isDownloaded(s.id), isFalse);
      expect(ui.library.history, isEmpty);
      final again = BreezeUiController(container)
        ..applySettings(ui.settingsJson);
      expect(again.favoriteStations.single.id, s.id);
      again.dispose();
    });

    test('a room or another device refuses stations', () async {
      ui.setTogetherState(active: true);
      await ui.playTrack(stationTrack(row(1))!);
      expect(ui.currentTrack, isNull);
      expect(ui.toast, contains('Breeze Together'));
    });

    test('settings from before radio switch it on, once', () {
      final old = ui.settingsJson..remove('radioMode');
      old['modes'] = ['music'];
      ui.applySettings(old);
      expect(ui.modeEnabled('radio'), isTrue);
      ui.setModeEnabled('radio', false);
      final next = ui.settingsJson;
      ui.applySettings(next);
      expect(ui.modeEnabled('radio'), isFalse);
    });

    test('a leftover Quran goes, a chosen one stays', () {
      final old = ui.settingsJson..['modes'] = ['music', 'podcasts', 'quran'];
      ui.applySettings(old);
      expect(ui.modeEnabled('quran'), isFalse);
      expect(ui.modeEnabled('music'), isTrue);
      expect(ui.modeEnabled('podcasts'), isTrue);

      // Switched on by hand: every later start keeps it, and hides the switch.
      for (var i = 0; i < 11; i++) {
        ui.registerWordmarkTap();
      }
      ui.setModeEnabled('quran', true);
      for (var start = 0; start < 3; start++) {
        final next = BreezeUiController(container)
          ..applySettings(
            (jsonDecode(jsonEncode(ui.settingsJson)) as Map).cast(),
          );
        expect(next.modeEnabled('quran'), isTrue);
        expect(next.categoriesUnlocked, isFalse);
        ui.applySettings(next.settingsJson);
        next.dispose();
      }

      // A beta had saved Categories as unlocked: they hide, the choice stays.
      final beta = BreezeUiController(container)
        ..applySettings({...old, 'categoriesUnlocked': true});
      expect(beta.categoriesUnlocked, isFalse);
      expect(beta.modeEnabled('quran'), isTrue);
      beta.dispose();
    });
  });

  for (final wide in [false, true]) {
    testWidgets('The radio page, ${wide ? 'PC' : 'phone'}', (tester) async {
      tester.view
        ..physicalSize = wide ? const Size(1400, 900) : const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      BreezeRadio.homeCountry = () => 'BR';
      final engine = _LiveEngine(), asked = <Uri>[];
      final container = ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(engine),
          dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
          clientVersionProvider.overrideWithValue('1'),
          resolverProvider.overrideWithValue(
            StreamResolver((id, token) async => throw StateError('offline')),
          ),
        ],
      );
      final searches = <String>[];
      final ui = BreezeUiController(container)
        ..onCatalogSearch = ((q, _) async => searches.add(q))
        ..radio = browser((o) {
          asked.add(o.uri);
          return (200, o.path.contains('servers') ? <Object>[] : [row(1), row(2)]);
        });
      await tester.pumpWidget(
        BreezeApp(controller: ui, loadNetworkImage: false),
      );
      Future<void> rest() async {
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await rest();
      expect(asked, isEmpty, reason: 'nothing is asked before it is opened');
      await tester.tap(key(wide ? 'nav-radio' : 'mode-radio'));
      await rest();
      expect(ui.route, BreezeRoute.radio);
      expect(asked.first.queryParameters['countrycode'], 'BR');
      final id = stationTrack(row(1))!.id;
      expect(key('station-$id'), findsOneWidget);
      await tester.tap(key('station-$id'));
      await rest();
      engine.signals.add(AudioEvent(engine.generation, Signal.ready));
      engine.titles.add((generation: engine.generation, title: 'On air now'));
      await rest();
      expect(find.text('On air now'), findsWidgets);
      if (wide) expect(key('live-badge'), findsWidgets);
      ui.openBigPlayer();
      await rest();
      expect(key('live-badge'), findsWidgets);
      expect(key('big-player-scrubber'), findsNothing);
      for (final tool in ['queue', 'playlist', 'timer', 'together', 'download']) {
        expect(key('big-player-tool-$tool'), findsOneWidget);
      }
      ui.closeBigPlayer();
      await rest();
      if (wide) {
        await tester.tap(key('favorite-$id').first);
      } else {
        // The big logos keep their heart in the menu.
        expect(key('favorite-$id'), findsNothing);
        await tester.longPress(key('station-$id'));
        await rest();
        await tester.tap(key('ctx-favorite'));
      }
      await rest();
      expect(key(wide ? 'radio-favorites' : 'radio-yours'), findsOneWidget);

      if (!wide) {
        expect(key('radio-country'), findsNothing);
        expect(key('radio-genre'), findsNothing);
        expect(key('radio-search'), findsNothing);
        expect(ui.handleBack(), isTrue);
        expect(ui.route, ui.homeRoute, reason: 'nothing to step back from');
        ui.setRoute(BreezeRoute.radio);
        await rest();
        // A genre card shows its stations from the top; Back returns.
        final card = key('radio-card-${radioTags.first.$1}');
        final page = find.descendant(
          of: key('radio-scroll'),
          matching: find.byType(Scrollable),
        ).first;
        await tester.scrollUntilVisible(card, 200, scrollable: page);
        await rest();
        await tester.tap(card);
        await rest();
        expect(ui.radioTag, radioTags.first.$1);
        expect(tester.state<ScrollableState>(page).position.pixels, 0);
        expect(card, findsNothing);
        expect(key('favorite-$id'), findsOneWidget);
        expect(ui.handleBack(), isTrue);
        await rest();
        expect(ui.route, BreezeRoute.radio);
        expect(ui.radioTag, '');
        expect(key('radio-yours'), findsOneWidget);
        // The search opens in place, with the filter inside.
        await tester.tap(key('radio-look'));
        await rest();
        expect(key('radio-search'), findsOneWidget);
        expect(key('radio-look'), findsNothing);
        await tester.enterText(key('radio-search'), 'rio');
        await tester.pump(const Duration(milliseconds: 600));
        await rest();
        expect(asked.last.queryParameters['name'], 'rio');
        await tester.tap(key('radio-search-clear'));
        await rest();
        expect(ui.radioName, '');
        expect(key('radio-search'), findsNothing);
        await tester.tap(key('radio-look'));
        await rest();
        await tester.tap(key('radio-filter'));
        await rest();
        expect(ui.activeSheet, BreezeSheetType.stationFilter);
        await tester.tap(key('radio-genre'));
        await rest();
        await tester.tap(key('radio-genre-${radioTags.first.$1}'));
        await rest();
        expect(ui.radioTag, radioTags.first.$1);
        // Asked once, for the card; the second time it is still known.
        final tagged = asked.where(
          (u) => u.queryParameters.values.contains(radioTags.first.$1),
        );
        expect(tagged.single.queryParameters['countrycode'], 'BR');
        await tester.tap(key('radio-custom'));
        await rest();
        expect(ui.activeSheet, BreezeSheetType.station);
        ui.closeSheet();
        await rest();
        await tester.ensureVisible(key('radio-filter-heading'));
        await tester.tap(key('radio-filter-heading'));
        await rest();
        expect(ui.activeSheet, BreezeSheetType.stationFilter);
        ui
          ..closeSheet()
          ..setRadioTag('');
        await rest();
      } else {
        expect(key('radio-filter'), findsNothing);
        expect(key('radio-country'), findsOneWidget);
        expect(key('radio-genre'), findsOneWidget);
      }

      ui.openRadioSearch('nova');
      await rest();
      expect(asked.last.queryParameters['name'], 'nova');
      expect(asked.last.queryParameters.containsKey('countrycode'), isFalse);
      expect(searches, isEmpty, reason: 'never a catalogue search');

      ui.openSheet(BreezeSheetType.station);
      await rest();
      await tester.enterText(key('station-url'), 'nonsense');
      await tester.tap(key('station-add'));
      await rest();
      expect(key('station-problem'), findsOneWidget);
      await tester.enterText(key('station-url'), 'https://my.example/live.ogg');
      await tester.tap(key('station-add'));
      await rest();
      expect(ui.activeSheet, isNull);
      expect(ui.currentTrack!.url, 'https://my.example/live.ogg');
      expect(tester.takeException(), isNull);
      await ui.player.clear();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox());
      ui.dispose();
    });
  }
}
