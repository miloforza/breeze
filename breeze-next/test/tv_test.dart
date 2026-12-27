import 'dart:async';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/qr_code.dart';
import 'package:breeze_next/ui/state/cloud_actions.dart';
import 'package:breeze_next/ui/state/phone_actions.dart';
import 'package:breeze_next/ui/state/phone_updates.dart';
import 'package:breeze_next/ui/state/radio_state.dart';
import 'package:breeze_next/ui/tv/tv_focus.dart';
import 'package:dio/dio.dart' show Dio;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:breeze_next/ui/tv/tv_widgets.dart' show TvField;
import 'support.dart';

class _Phone implements PhoneActions {
  var background = 0;
  @override
  String get version => '0.7.0-beta.3';
  @override
  bool get beta => true;
  @override
  void moveToBack() => background++;
  @override
  final ValueNotifier<UpdateStatus> updateStatus = ValueNotifier(
    const UpdateStatus(),
  );
  AppUpdate? update;
  final log = <String>[];
  @override
  Future<AppUpdate?> checkUpdate() async => update;
  @override
  Future<void> startUpdate(
    AppUpdate u, {
    bool quiet = false,
    UpdateNetwork network = UpdateNetwork.any,
  }) async {
    log.add('update ${u.version}');
    updateStatus.value = UpdateStatus(
      UpdatePhase.downloading,
      u.version,
      0,
      quiet,
    );
  }

  @override
  Future<void> installUpdate() async => log.add('install');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Cloud implements BreezeCloudActions {
  final BreezeUiController ui;
  var asked = 0;
  var approved = false;
  Object? problem;
  final removed = <String>[];
  _Cloud(this.ui);
  @override
  Future<List<Json>> devices() async => [
    {'id': 'tv-000001', 'deviceName': 'TV', 'current': true},
    {'id': 'phone-001', 'deviceName': 'Phone'},
  ];
  @override
  Future<void> removeDevice(String id) async => removed.add(id);
  @override
  Future<Json> startPairing() async {
    asked++;
    return {'userCode': 'ABC23$asked', 'deviceCode': 'd$asked', 'interval': 2};
  }

  @override
  Future<bool> pollPairing(String deviceCode) async {
    if (problem case final p?) throw p;
    if (approved) ui.setCloudUser({'displayName': 'Mar'});
    return approved;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// The Arabic only, and times for recitations that have them.
class _Quran extends QuranClient {
  _Quran() : super(Dio(), Directory('nowhere'), () async => '');
  @override
  Stream<QuranPage> open(Surah surah, String language, {String? code}) {
    final verses = uthmaniVerses(
      File('assets/quran/quran-uthmani.txt').readAsStringSync(),
      surah.number,
    );
    return Stream.value(
      QuranPage(
        surah,
        verses,
        times: code == null
            ? null
            : RecitationTimes([
                for (final v in verses)
                  if (v.number > 0)
                    (
                      verse: v.number,
                      word: 1,
                      ms: v.number * 1000,
                      endMs: v.number * 1000 + 900,
                    ),
              ]),
        complete: true,
      ),
    );
  }
}

const up = LogicalKeyboardKey.arrowUp, down = LogicalKeyboardKey.arrowDown;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const ok = LogicalKeyboardKey.select;

Finder key(String k) => find.byKey(ValueKey(k));

/// The key of the focused item, or of what is around it.
String? focused() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (FocusManager.instance.primaryFocus is! TvNode) return null;
  String? found;
  context!.visitAncestorElements((e) {
    if (e.widget.key case ValueKey<String>(:final value)) {
      found = value;
      return false;
    }
    return true;
  });
  return found;
}

extension on WidgetTester {
  void healthy() {
    final e = takeException();
    expect(e, isNull, reason: e is FlutterError ? e.toStringDeep() : null);
  }

  /// Lights and soundwaves never rest, so pumpAndSettle would wait forever.
  Future<void> rest([int times = 14]) async {
    for (var i = 0; i < times; i++) {
      await pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> send(LogicalKeyboardKey k, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await sendKeyEvent(k);
      await rest();
      healthy();
      expect(focused(), isNotNull, reason: 'the focus was lost after $k');
    }
  }

  Future<void> back() async {
    await binding.handlePopRoute();
    await rest();
    healthy();
  }

  /// Presses [k] until [id] has the focus.
  Future<void> reach(String id, LogicalKeyboardKey k, {int most = 40}) async {
    for (var i = 0; i < most && focused() != id; i++) {
      await send(k);
    }
    expect(focused(), id);
  }
}

Future<(BreezeUiController, _Phone)> tv(
  WidgetTester tester, {
  bool playing = false,
  void Function(BreezeUiController ui)? before,
}) async {
  tester.view
    ..physicalSize = const Size(1920, 1080)
    ..devicePixelRatio = 2;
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
  final phone = _Phone(), ui = BreezeUiController(container);
  ui
    ..isTv = true
    ..phone = phone
    ..setHome(
      sections: [
        CatalogSection('Fresh', [
          for (var i = 0; i < 12; i++) song(i),
        ], const []),
        CatalogSection('Albums for you', const [], [
          for (var i = 0; i < 9; i++)
            CatalogEntity('MPRE$i', 'Album $i', kind: EntityKind.album),
        ]),
        CatalogSection('More', [
          for (var i = 20; i < 32; i++) song(i),
        ], const []),
      ],
      genres: [
        for (var i = 0; i < 8; i++)
          CatalogEntity('g$i', 'Genre $i', kind: EntityKind.genre),
      ],
    );
  if (playing) {
    container
        .read(queueProvider.notifier)
        .replace(Timeline([for (var i = 0; i < 12; i++) entry(i)], index: 3));
  }
  before?.call(ui);
  await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
  await tester.rest(30);
  expect(tester.takeException(), isNull);
  return (ui, phone);
}

/// Walks everywhere the arrows lead. Every item laid out must be reachable
/// and none may keep the focus to itself.
Future<Set<String>> explore(WidgetTester tester, int presses) async {
  final seen = <String>{};
  const way = [down, right, down, left, down, right, right, up, right, down];
  for (var i = 0; i < presses; i++) {
    await tester.send(way[i % way.length]);
    seen.add(focused()!);
  }
  return seen;
}

void main() {
  testWidgets('a television gets its own shell, others do not', (tester) async {
    final (ui, _) = await tv(tester);
    expect(key('breeze-tv-shell'), findsOneWidget);
    expect(key('breeze-wide-shell'), findsNothing);
    expect(
      find.byType(BackdropFilter),
      findsNothing,
      reason: 'too slow for a TV',
    );
    // Titles and buttons stay in the part every television shows.
    final title = tester.getRect(find.text('Home').last);
    expect(title.left, greaterThanOrEqualTo(48));
    expect(title.top, greaterThanOrEqualTo(27));
    ui.isTv = false;
    ui.setThemeMode(BreezeThemeMode.dark);
    await tester.rest();
    expect(key('breeze-tv-shell'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a newer Breeze is offered in a panel, once', (tester) async {
    Json? said = {'automatic': false};
    late PhoneUpdates updates;
    final (ui, phone) = await tv(
      tester,
      before: (ui) => updates = ui.phoneUpdates = PhoneUpdates(
        phone: ui.phone!,
        remembered: () => said,
        remember: (v) => said = v,
      ),
    );
    final before = focused();
    expect(key('tv-choice'), findsNothing);
    phone.update = const AppUpdate(version: '0.9.0', url: 'u', sha256: 's');
    // Not over what is being watched.
    ui.openBigPlayer();
    await tester.rest();
    await updates.look();
    await tester.rest();
    expect(key('tv-choice'), findsNothing);
    ui.closeBigPlayer();
    await tester.rest();
    expect(find.text('Breeze Beta 0.9.0 is available.'), findsOneWidget);
    expect(focused(), 'tv-option-update');
    await tester.send(ok);
    expect(phone.log, ['update 0.9.0']);
    expect(key('tv-choice'), findsNothing);
    expect(focused(), before);

    // Android's installer was closed: Breeze asks once more, Back is "Later".
    phone.updateStatus.value = const UpdateStatus(UpdatePhase.ready, '0.9.0');
    await tester.rest();
    expect(find.text('Breeze Beta 0.9.0 is ready to install.'), findsOneWidget);
    await tester.back();
    expect(key('tv-choice'), findsNothing);
    expect(said?['version'], '0.9.0');
    ui.showToast('Something else');
    await tester.rest();
    expect(key('tv-choice'), findsNothing);
    expect(phone.background, 0);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('an automatic update only asks to install', (tester) async {
    Json? said;
    late PhoneUpdates updates;
    final (ui, phone) = await tv(
      tester,
      before: (ui) => updates = ui.phoneUpdates = PhoneUpdates(
        phone: ui.phone!,
        remembered: () => said,
        remember: (v) => said = v,
      ),
    );
    ui
      ..setRoute(BreezeRoute.settings)
      ..openSettings.add('help');
    await tester.rest();
    await tester.reach('tv-settings-automatic-updates', down, most: 40);
    expect(updates.wifi, isTrue);
    await tester.send(ok);
    expect(updates.wifi, isFalse);
    await tester.send(ok);
    expect((updates.wifi, updates.mobile), (true, false));
    ui.setRoute(BreezeRoute.home);
    await tester.rest();

    phone.update = const AppUpdate(version: '0.9.0', url: 'u', sha256: 's');
    updates.dispose();
    updates = ui.phoneUpdates = PhoneUpdates(
      phone: phone,
      remembered: () => said,
      remember: (v) => said = v,
    );
    ui.showToast('Rebuilds the shell');
    await tester.rest();
    await updates.look();
    await tester.rest();
    expect(phone.log, ['update 0.9.0']);
    expect(key('tv-choice'), findsNothing);
    phone.updateStatus.value = const UpdateStatus(
      UpdatePhase.ready,
      '0.9.0',
      1,
      true,
    );
    await tester.rest();
    expect(find.text('Breeze Beta 0.9.0 is ready to install.'), findsOneWidget);
    await tester.send(ok);
    expect(phone.log.last, 'install');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('an artist is followed with the remote', (tester) async {
    final (ui, _) = await tv(tester);
    const artist = CatalogEntity('UC1', 'Ana', kind: EntityKind.artist);
    ui
      ..openEntity(artist)
      ..showDetail(
        artist,
        ArtistPage(id: 'UC1', name: 'Ana', topSongs: [song(1), song(2)]),
      );
    await tester.rest(30);
    await tester.reach('tv-detail-follow', right, most: 4);
    await tester.send(ok);
    expect(ui.library.follows('UC1'), isTrue);
    expect(find.text('Following'), findsOneWidget);
    expect(focused(), 'tv-detail-follow');
    await tester.send(ok);
    expect(ui.library.follows('UC1'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Home: rows, the rail and pages with the arrows', (tester) async {
    final (ui, _) = await tv(tester);
    expect(focused(), 'tv-track-${song(0).id}');
    await tester.send(right, 2);
    expect(focused(), 'tv-track-${song(2).id}');
    await tester.send(down);
    expect(focused(), startsWith('tv-entity-MPRE'));
    await tester.send(down);
    expect(focused(), startsWith('tv-track-'));
    // The focused row is near the middle, not at an edge.
    final at = FocusManager.instance.primaryFocus!.rect.center.dy;
    expect(at, inInclusiveRange(150, 400));
    await tester.send(up, 2);
    expect(focused(), 'tv-track-${song(2).id}', reason: 'back to where it was');

    await tester.send(left, 3);
    expect(focused(), 'tv-rail-home');
    await tester.send(down);
    expect(focused(), 'tv-rail-search');
    await tester.send(ok);
    expect(ui.route, BreezeRoute.search);
    expect(focused(), 'tv-key-a');
    await tester.send(left);
    await tester.reach('tv-rail-library', down);
    await tester.send(ok);
    expect(ui.route, BreezeRoute.library);
    expect(focused(), 'tv-library-playlists');
  });

  testWidgets('Radio: rail, stations, LIVE instead of a scrubber', (
    tester,
  ) async {
    BreezeRadio.homeCountry = () => 'BR';
    final rows = [
      for (var i = 0; i < 6; i++)
        {
          'stationuuid': '$i',
          'name': 'Station $i',
          'url_resolved': 'https://radio.example/$i',
          'countrycode': 'BR',
          'bitrate': 128,
        },
    ];
    final (ui, _) = await tv(
      tester,
      before: (ui) => ui.radio = RadioBrowser(
        stub((o) => (200, o.path.contains('servers') ? <Object>[] : rows)),
        load: () async => null,
        save: (_) async {},
        limit: 40,
      ),
    );
    await tester.send(left);
    await tester.reach('tv-rail-radio', down);
    await tester.send(ok);
    expect(ui.route, BreezeRoute.radio);
    expect(focused(), 'tv-radio-country');
    // The country opens a panel of its own, and Back returns to the button.
    await tester.send(ok);
    expect(focused(), 'tv-option-BR');
    await tester.back();
    expect(focused(), 'tv-radio-country');
    await tester.send(down);
    expect(focused(), startsWith('tv-radio-tag-'));
    final first = stationTrack(rows.first)!;
    await tester.reach('tv-station-${first.id}', down);
    await tester.send(ok);
    expect(ui.currentTrack!.id, first.id);
    ui.openBigPlayer();
    await tester.rest();
    expect(focused(), 'tv-play');
    expect(key('live-badge'), findsOneWidget);
    expect(key('tv-scrubber'), findsNothing);
    await tester.reach('tv-song', up);
    await tester.reach('tv-like', right);
    await tester.send(ok);
    expect(ui.isFavoriteStation(first), isTrue);
    await tester.back();
    expect(focused(), isNotNull);
    // Search gets there too, without asking the catalogue.
    ui.setRoute(BreezeRoute.search);
    await tester.rest();
    expect(key('tv-search-radio'), findsOneWidget);
    await ui.player.clear();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Last.fm on a TV: keys by hand, then a code to scan', (
    tester,
  ) async {
    final (ui, _) = await tv(tester);
    var yes = false;
    ui
      ..scrobbler = (Scrobbler(
        stub(
          (o) => (o.data as Map)['method'] == 'auth.getToken'
              ? (200, {'token': 'tok'})
              : yes
              ? (
                  200,
                  {
                    'session': {'name': 'listener', 'key': 'made-up'},
                  },
                )
              : (403, {'error': 14}),
        ),
        vault: Vault(),
        load: () async => null,
        save: (_) async {},
      )..onChanged = ui.scrobbleChanged)
      ..setScrobbling(ScrobbleService.lastfm, true);
    await tester.rest();
    expect(focused(), 'tv-scrobble-first');
    for (final (id, text) in [
      ('tv-scrobble-first', 'a1' * 16),
      ('tv-scrobble-second', 'b2' * 16),
    ]) {
      tester.widget<TvField>(key(id)).controller.text = text;
    }
    await tester.reach('tv-scrobble-connect', down);
    await tester.send(ok);
    expect(find.byType(BreezeQrCode), findsOneWidget);
    expect(focused(), 'tv-scrobble-cancel');
    yes = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.rest();
    expect(ui.activeSheet, isNull);
    expect(ui.scrobbler!.enabled(ScrobbleService.lastfm), isTrue);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Share shows a code; chapters and credits open with OK', (
    tester,
  ) async {
    final (ui, _) = await tv(tester, playing: true);
    ui
      ..onFindCredits = ((_) async => const Credits(writers: ['Ana Lima']))
      ..setChapters(const [
        Chapter(Duration.zero, 'Opening'),
        Chapter(Duration(seconds: 60), 'Middle'),
      ])
      ..openBigPlayer();
    await tester.rest();
    for (final id in ['tv-like', 'tv-chapters', 'tv-eq', 'tv-together']) {
      final r = tester.getRect(key(id));
      expect(r.left, greaterThanOrEqualTo(40), reason: id);
      expect(r.right, lessThanOrEqualTo(920), reason: id);
    }
    await tester.reach('tv-chapters', up);
    await tester.send(ok);
    expect(focused(), 'tv-chapter-0');
    await tester.send(down);
    expect(focused(), 'tv-chapter-1');
    await tester.back();
    await tester.reach('tv-song', up);
    await tester.send(ok);
    await tester.reach('tv-menu-share', down);
    await tester.send(ok);
    expect(focused(), 'tv-share-close');
    expect(find.text(shareUrlFor(song(3))), findsOneWidget);
    expect(find.byType(BreezeQrCode), findsOneWidget);
    await tester.send(ok);
    expect(focused(), 'tv-song');
    ui.openSheet(BreezeSheetType.stats, track: song(3));
    await tester.rest();
    expect(find.text('Ana Lima'), findsOneWidget);
    expect(focused(), 'tv-credits-close');
    await tester.back();
  });

  testWidgets('OK plays, holding OK opens the menu', (tester) async {
    final (ui, _) = await tv(tester);
    await tester.send(right);
    await tester.sendKeyDownEvent(ok);
    await tester.rest();
    await tester.sendKeyUpEvent(ok);
    await tester.rest();
    expect(ui.contextMenuTrack?.id, song(1).id);
    expect(focused(), 'tv-menu-play');
    await tester.send(up, 2);
    expect(focused(), 'tv-menu-play', reason: 'it ends there');
    await tester.send(left);
    expect(focused(), 'tv-menu-play', reason: 'and stays in the panel');
    await tester.reach('tv-menu-add-queue', down);
    await tester.send(ok);
    expect(ui.contextMenuTrack, isNull);
    expect(ui.timeline.entries.map((e) => e.track.id), contains(song(1).id));
    expect(focused(), 'tv-track-${song(1).id}', reason: 'back to the card');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Now Playing: controls, seeking, queue and lyrics', (
    tester,
  ) async {
    final (ui, _) = await tv(tester, playing: true);
    ui.setLyrics(
      Lyrics(
        '[00:01.00]v1: <00:01.00>One <00:01.50>two<00:02.00>\n[00:05.00]Next',
      ),
    );
    await tester.rest();
    expect(focused(), 'tv-home-playing');
    await tester.send(ok);
    expect(ui.bigPlayerOpen, isTrue);
    expect(key('tv-now-playing'), findsOneWidget);
    expect(focused(), 'tv-play');
    for (final id in [
      'tv-player-status',
      'tv-player-quality',
      'tv-song', 'tv-like', 'tv-dislike', //
      'tv-mode', 'tv-previous', 'tv-next', 'tv-eq',
      'tv-timer', 'tv-playon', 'tv-together',
      'tv-tab-queue', 'tv-tab-lyrics', 'tv-full',
    ]) {
      expect(key(id), findsOneWidget, reason: id);
    }
    // As on the phone: one button for shuffle and repeat, and what belongs to
    // the song in its menu.
    for (final id in ['tv-shuffle', 'tv-repeat', 'tv-add', 'tv-share']) {
      expect(key(id), findsNothing, reason: id);
    }
    // Everything lies inside the overscan.
    for (final id in [
      'tv-play', 'tv-like', 'tv-song', 'tv-timer', 'tv-together', 'tv-full', //
    ]) {
      final r = tester.getRect(key(id));
      expect(r.left, greaterThanOrEqualTo(40), reason: id);
      expect(r.right, lessThanOrEqualTo(920), reason: id);
      expect(r.bottom, lessThanOrEqualTo(540 - 24), reason: id);
    }

    await tester.reach('tv-eq', right);
    await tester.send(ok);
    expect(ui.activeSheet, BreezeSheetType.eq);
    await tester.back();
    expect(ui.activeSheet, isNull);
    expect(focused(), 'tv-eq');

    // Each press goes on to the next of the four.
    await tester.reach('tv-mode', left);
    for (final (shuffle, repeat) in [
      (false, BreezeRepeatMode.one),
      (false, BreezeRepeatMode.all),
      (true, BreezeRepeatMode.off),
      (false, BreezeRepeatMode.off),
    ]) {
      await tester.send(ok);
      expect((ui.shuffle, ui.repeatMode), (shuffle, repeat));
    }

    // Like and Dislike beside the title, the rest behind it.
    await tester.reach('tv-song', up);
    await tester.send(right);
    expect(focused(), 'tv-like');
    await tester.send(right);
    expect(focused(), 'tv-dislike');
    await tester.reach('tv-song', left);
    await tester.send(ok);
    expect(ui.contextMenuTrack?.id, song(3).id);
    await tester.reach('tv-menu-add-playlist', down);
    await tester.send(ok);
    expect(ui.activeSheet, BreezeSheetType.playlist);
    await tester.back();
    expect(focused(), 'tv-song');

    // The tools say what they are; then across to the queue and back.
    await tester.reach('tv-timer', down);
    expect(find.text('Sleep timer'), findsOneWidget);
    await tester.reach('tv-together', right);
    expect(find.text('Sleep timer'), findsNothing);
    expect(find.text('Breeze Together'), findsOneWidget);
    await tester.send(right);
    expect(
      focused(),
      anyOf(startsWith('tv-queue-'), startsWith('tv-autoplay')),
    );
    await tester.reach('tv-tab-queue', up);
    await tester.send(right);
    expect(focused(), 'tv-tab-lyrics');
    await tester.send(ok);
    expect(ui.bigPlayerRegion, BigPlayerRegion.lyrics);
    expect(key('synced-lyrics-view'), findsOneWidget);
    await tester.send(right);
    expect(focused(), 'tv-full');
    await tester.send(ok);
    expect(focused(), 'tv-full-view');
    expect(key('tv-play'), findsNothing);
    await tester.back();
    expect(focused(), isNotNull);
    expect(ui.bigPlayerOpen, isTrue);
    await tester.back();
    expect(ui.bigPlayerOpen, isFalse);
    expect(focused(), 'tv-home-playing');
  });

  testWidgets('Quran: recitations first, and a surah to read', (tester) async {
    final video = Track.fromJson({...song(40).toJson(), 'kind': 'quran'});
    final (ui, _) = await tv(tester);
    ui
      ..quran = _Quran()
      ..onBrowseMode = ((_, _) async => [video])
      ..setModeEnabled('quran', true)
      ..setQuranReciter('shatri')
      ..setRoute(BreezeRoute.quran);
    await tester.rest();
    await tester.reach('tv-surah-1', down);
    await tester.send(ok);
    expect(key('tv-recitation-shatri'), findsOneWidget);
    await tester.reach('tv-recitation-shatri', down);
    await tester.send(down);
    expect(focused(), 'tv-recitation-${reciters.first.id}');
    expect(ui.surahOf(video)?.number, 1);

    // Timed: it moves by itself, so Down brings the controls back.
    final timed = recitationOf(surahs[1], reciters.first);
    unawaited(ui.playTrack(timed));
    await tester.rest();
    ui
      ..setBigPlayerRegion(BigPlayerRegion.lyrics)
      ..openBigPlayer();
    await tester.rest();
    expect(find.text('Read'), findsWidgets);
    expect(key('quran-reader'), findsOneWidget);
    await tester.send(down);
    await tester.reach('tv-quran-translation', right);
    await tester.send(ok);
    expect(ui.quranTranslated, isFalse);
    await tester.send(left);
    expect(focused(), 'tv-quran-romanized');
    await tester.send(ok);
    expect(ui.quranRomanized, isFalse);
    await tester.send(up);
    await tester.reach('tv-full', right);
    await tester.send(ok);
    expect(focused(), 'tv-full-view');
    await tester.send(down);
    expect(focused(), isNot('tv-full-view'));

    // Not timed: Down and Up turn the pages until the top is reached.
    ui.setSurahOf([video], surahs[1], picked: true);
    unawaited(ui.playTrack(video));
    await tester.rest();
    await tester.tap(key('tv-full'));
    await tester.rest();
    expect(focused(), 'tv-full-view');
    final first = key('quran-arabic-1');
    expect(first, findsOneWidget);
    final top = tester.getTopLeft(first).dy;
    await tester.send(down);
    expect(focused(), 'tv-full-view');
    expect(
      first.evaluate().isEmpty || tester.getTopLeft(first).dy < top,
      isTrue,
    );
    await tester.send(up);
    expect(tester.getTopLeft(first).dy, closeTo(top, 1));
    await tester.send(up);
    expect(focused(), isNot('tv-full-view'));
    await ui.togglePlayPause();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('Now Playing goes back to Play/Pause when left alone', (
    tester,
  ) async {
    final (ui, _) = await tv(tester, playing: true);
    await tester.rest();
    await tester.send(ok);
    expect(focused(), 'tv-play');
    await tester.reach('tv-eq', right);
    await tester.pump(const Duration(seconds: 25));
    expect(focused(), 'tv-eq');
    // Every key starts the wait again.
    await tester.send(left);
    final next = focused();
    await tester.pump(const Duration(seconds: 25));
    expect(focused(), next);
    await tester.pump(const Duration(seconds: 6));
    await tester.rest();
    expect(focused(), 'tv-play');

    // From the queue too, but never out of an open panel.
    await tester.reach('tv-eq', right);
    await tester.send(right);
    expect(focused(), isNot('tv-eq'));
    await tester.pump(const Duration(seconds: 31));
    await tester.rest();
    expect(focused(), 'tv-play');
    ui.openSheet(BreezeSheetType.eq);
    await tester.rest();
    final inside = focused();
    await tester.pump(const Duration(seconds: 31));
    await tester.rest();
    expect(ui.activeSheet, BreezeSheetType.eq);
    expect(focused(), inside);
  });

  testWidgets('Back: panel, player, page, rail, then twice to leave', (
    tester,
  ) async {
    final (ui, phone) = await tv(tester, playing: true);
    ui
      ..setRoute(BreezeRoute.settings)
      ..openBigPlayer()
      ..openSheet(BreezeSheetType.timer);
    await tester.rest();
    expect(focused(), startsWith('tv-timer-'));
    await tester.back();
    expect((ui.activeSheet, ui.bigPlayerOpen), (null, true));
    await tester.back();
    expect((ui.bigPlayerOpen, ui.route), (false, BreezeRoute.settings));
    for (var i = 0; i < 3 && !(focused() ?? '').startsWith('tv-rail'); i++) {
      await tester.back();
    }
    expect(focused(), startsWith('tv-rail'));
    expect(phone.background, 0);
    for (var i = 0; i < 3 && phone.background == 0; i++) {
      await tester.back();
    }
    expect(phone.background, 1);
    expect(ui.currentTrack, isNotNull, reason: 'the music stays');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Search: the letters, results and suggestions', (tester) async {
    final (ui, _) = await tv(tester);
    final asked = <String>[];
    ui.onCatalogSearch = (q, _) async {
      asked.add(q);
      ui.setSearchResults(tracks: [for (var i = 0; i < 20; i++) song(i)]);
    };
    ui.onSuggest = (q, _) async => const [];
    ui.setRoute(BreezeRoute.search);
    await tester.rest();
    expect(focused(), 'tv-key-a');
    await tester.send(ok);
    await tester.send(right);
    await tester.send(ok);
    await tester.rest(10);
    expect(ui.searchState.query, 'ab');
    expect(asked.last, 'ab');
    await tester.reach('tv-song-${song(0).id}', right, most: 9);
    await tester.send(down, 5);
    expect(focused(), 'tv-song-${song(5).id}');
    await tester.send(ok);
    await tester.rest();
    expect(ui.currentTrack?.id, song(5).id);
    expect(ui.timeline.entries, hasLength(1), reason: 'not every result');
    if (ui.bigPlayerOpen) await tester.back();
    await tester.send(left);
    expect(focused(), startsWith('tv-key-'));
    await tester.send(left, 6);
    expect(focused(), startsWith('tv-rail'));
  });

  testWidgets('Search: ABC or QWERTY, kept once picked', (tester) async {
    final (ui, _) = await tv(tester);
    ui
      ..onCatalogSearch = ((_, _) async {})
      ..onSuggest = (_, _) async => const [];
    ui.setRoute(BreezeRoute.search);
    await tester.rest();
    expect(ui.tvQwerty, isFalse);
    await tester.reach('tv-key-layout', down, most: 12);
    await tester.send(ok);
    expect(ui.tvQwerty, isTrue);
    expect(ui.settingsJson['tvQwerty'], isTrue);
    expect(focused(), 'tv-key-layout', reason: 'the focus stays');
    double row(String c) =>
        tester.getCenter(find.byKey(ValueKey('tv-key-$c'))).dy;
    for (final keys in ['1234567890', 'qwertyuiop', 'asdfghjkl', 'zxcvbnm']) {
      expect({for (final c in keys.split('')) row(c)}, hasLength(1));
    }
    expect([row('delete'), row('clear')], [row('l'), row('m')]);

    // Every key can be reached, row by row, and types what it shows.
    final seen = <String>{focused()!};
    Future<void> walk(LogicalKeyboardKey way, String until) async {
      for (var i = 0; i < 10 && focused() != 'tv-key-$until'; i++) {
        await tester.send(way);
        seen.add(focused()!);
      }
      expect(focused(), 'tv-key-$until');
    }

    await walk(left, 'space');
    await tester.send(up);
    await walk(left, 'z');
    await walk(right, 'clear');
    await walk(up, 'l');
    await walk(right, 'delete');
    await walk(left, 'a');
    await walk(up, 'q');
    await tester.send(ok);
    await walk(right, 'p');
    await walk(up, '0');
    await walk(left, '1');
    await tester.send(ok);
    await tester.rest(10);
    expect(seen, hasLength(36 + 4), reason: '$seen');
    expect(ui.searchState.query, 'q1');

    // Opened again, it starts on Q; and it can go back.
    ui.setRoute(BreezeRoute.home);
    await tester.rest();
    ui.setRoute(BreezeRoute.search);
    await tester.rest();
    expect(find.byKey(const ValueKey('tv-key-q')), findsOneWidget);
    ui.applySettings({'tvQwerty': true});
    expect(ui.tvQwerty, isTrue);
    ui.setTvQwerty(false);
    await tester.rest();
    expect(row('a'), row('f'));
  });

  testWidgets('Together: a large code to scan', (tester) async {
    final (ui, _) = await tv(tester);
    ui.onStartTogether = (_) async {};
    ui.openSheet(BreezeSheetType.together);
    await tester.rest();
    expect(focused(), 'tv-together-start');
    await tester.send(down);
    expect(focused(), 'tv-together-fresh');
    await tester.send(ok);
    expect(ui.togetherFresh, isTrue);
    expect(focused(), 'tv-together-fresh');
    await tester.send(down);
    await tester.send(ok);
    expect(focused(), 'tv-key-a');
    await tester.send(ok, 6);
    expect(find.text('A A A A A A'), findsOneWidget);
    await tester.send(ok);
    expect(find.text('A A A A A A'), findsOneWidget, reason: 'six at most');
    ui.setTogetherState(active: true, code: 'QWE234', host: true);
    await tester.rest();
    final qr = tester.widget<BreezeQrCode>(key('tv-together-qr'));
    expect(qr.data, 'breeze://together/QWE234');
    expect(tester.getSize(key('tv-together-qr')).width, greaterThan(250));
    expect(find.text('QWE-234'), findsOneWidget);
    expect(focused(), isNotNull);
    await tester.back();
    expect(ui.activeSheet, isNull);
    expect(ui.togetherActive, isTrue);
  });

  testWidgets('sign-in: scan, expire, renew and arrive', (tester) async {
    late _Cloud cloud;
    final (ui, _) = await tv(
      tester,
      before: (ui) => ui.cloud = cloud = _Cloud(ui),
    );
    ui.openSheet(BreezeSheetType.signIn);
    await tester.rest();
    expect(
      tester.widget<BreezeQrCode>(key('tv-signin-qr')).data,
      'breeze://tv-auth?code=ABC231',
    );
    expect(find.text('ABC-231'), findsOneWidget);
    cloud.problem = const CloudError(410, 'Expired');
    await tester.pump(const Duration(seconds: 3));
    await tester.rest();
    expect(key('tv-signin-qr'), findsNothing);
    cloud.problem = null;
    expect(focused(), 'tv-signin-new-code');
    await tester.send(ok);
    expect(find.text('ABC-232'), findsOneWidget);
    cloud.approved = true;
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.rest(4);
    expect(key('tv-signed-in'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.rest();
    expect(ui.activeSheet, isNull);
    expect(focused(), isNotNull);
  });

  testWidgets('each part of Breeze has its own recently played', (
    tester,
  ) async {
    final (ui, _) = await tv(tester);
    const feed = 'https://example.com/feed';
    final episode = Track.fromJson({
      'id': 'pod-${mediaHash('$feed\n1')}',
      'title': 'An episode',
      'source': 'podcast',
      'mediaUrl': 'https://example.com/1.mp3',
      'podcast': {
        'feedId': 'feed-${mediaHash(feed)}',
        'feedUrl': feed,
        'feedTitle': 'Show',
        'guid': '1',
        'mimeType': 'audio/mpeg',
      },
    });
    final recited = recitationOf(surahs[1], reciters.first);
    final video = Track.fromJson({
      'id': 'vidSurah--1',
      'title': 'Surah Al Baqarah (سورة البقره) Full',
      'artist': 'Tilawah',
    });
    final song = Track.fromJson({
      'id': 'aSong-----1',
      'title': 'Havana',
      'artist': 'Camila',
    });
    var library = ui.library;
    for (final t in [song, episode, recited, video]) {
      library = library.recordPlay(t);
    }
    ui.replaceLibrary(library);
    expect(ui.recentMusic.map((t) => t.title), contains('Havana'));
    expect(
      ui.recentMusic.where(
        (t) => [episode.id, recited.id, video.id].contains(t.id),
      ),
      isEmpty,
    );
    expect(ui.recentPodcasts.map((t) => t.id), [episode.id]);

    ui.keepQuranStop(recited, const Duration(minutes: 9), verse: 42);
    ui.applySettings(ui.settingsJson);
    expect(ui.quranStop!.at, const Duration(minutes: 9));
    ui.setRoute(BreezeRoute.podcasts);
    await tester.rest();
    if (ui.route == BreezeRoute.podcasts) {
      expect(key('tv-track-${episode.id}'), findsOneWidget);
    }
  });

  testWidgets('another device is signed out from the TV', (tester) async {
    final (ui, _) = await tv(tester);
    final cloud = _Cloud(ui);
    ui
      ..cloud = cloud
      ..setCloudUser({'displayName': 'Mar', 'email': 'mar@example.com'});
    await tester.rest();
    // Who is signed in shows on Home and in Settings.
    expect(key('tv-home-avatar'), findsOneWidget);
    ui.setRoute(BreezeRoute.settings);
    await tester.rest();
    expect(focused(), 'tv-settings-open-account');
    // Opened with OK, and the focus stays on its title.
    expect(key('tv-settings-devices'), findsNothing);
    await tester.send(ok);
    expect(focused(), 'tv-settings-open-account');
    await tester.reach('tv-settings-signout', down);
    // Anyone in the room sees a television: no email, no backup codes.
    expect(find.textContaining('mar@example.com'), findsNothing);
    expect(
      find.textContaining(RegExp('backup', caseSensitive: false)),
      findsNothing,
    );
    await tester.reach('tv-settings-open-account', up);
    await tester.reach('tv-settings-devices', down);
    await tester.send(ok);
    await tester.reach('tv-option-phone-001', down);
    await tester.send(ok);
    expect(cloud.removed, isEmpty);
    await tester.reach('tv-option-yes', down);
    await tester.send(ok);
    expect(cloud.removed, ['phone-001']);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Settings: a choice opens beside it and is kept', (tester) async {
    final (ui, _) = await tv(tester);
    ui.setRoute(BreezeRoute.settings);
    await tester.rest();
    expect(key('tv-settings-theme'), findsNothing);
    await tester.reach('tv-settings-open-appearance', down);
    await tester.send(ok);
    await tester.reach('tv-settings-theme', down);
    await tester.send(ok);
    expect(key('tv-choice'), findsOneWidget);
    await tester.reach('tv-option-OLED', down);
    await tester.send(ok);
    expect(ui.themeMode, BreezeThemeMode.oled);
    expect(focused(), 'tv-settings-theme');
    // Closed again, the next title is one press away.
    await tester.reach('tv-settings-open-appearance', up);
    await tester.send(ok);
    expect(focused(), 'tv-settings-open-appearance');
    expect(key('tv-settings-theme'), findsNothing);
    await tester.send(down);
    expect(focused(), 'tv-settings-open-playback');
    await tester.reach('tv-settings-open-help', down);
    await tester.send(ok);
    await tester.reach('tv-settings-report', down);
  });

  testWidgets('media buttons work everywhere', (tester) async {
    final (ui, _) = await tv(tester, playing: true);
    final at = ui.timeline.index;
    await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
    await tester.rest();
    expect(ui.timeline.index, at + 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.rest();
    expect(ui.contextMenuTrack?.id, ui.currentTrack?.id);
  });

  for (final language in ['en', 'pt-BR']) {
    testWidgets('no page traps or loses the focus in $language', (
      tester,
    ) async {
      final (ui, _) = await tv(
        tester,
        playing: true,
        before: (ui) {
          ui.setLanguage(language);
          for (var i = 0; i < 11; i++) {
            ui.registerWordmarkTap();
          }
        },
      );
      addTearDown(() => ui.setLanguage('en'));
      for (final route in [
        BreezeRoute.home, BreezeRoute.search, BreezeRoute.library, //
        BreezeRoute.replay, BreezeRoute.settings, BreezeRoute.podcasts,
        BreezeRoute.quran, BreezeRoute.radio,
      ]) {
        ui.setRoute(route);
        await tester.rest();
        final seen = await explore(tester, 20);
        expect(seen.length, greaterThan(2), reason: '$route: $seen');
        await tester.reach('tv-rail-home', left, most: 14).catchError((_) {});
        expect(focused(), startsWith('tv-rail'), reason: 'out of $route');
      }
      for (final sheet in [
        BreezeSheetType.eq, BreezeSheetType.timer, BreezeSheetType.playlist, //
        BreezeSheetType.playOn, BreezeSheetType.together,
        BreezeSheetType.newPlaylist, BreezeSheetType.stats,
        BreezeSheetType.station,
      ]) {
        ui.openSheet(sheet);
        await tester.rest();
        await explore(tester, 6);
        await tester.back();
        if (ui.activeSheet != null) await tester.back();
        expect(ui.activeSheet, isNull, reason: '$sheet');
      }
      ui.openBigPlayer();
      await tester.rest();
      await explore(tester, 24);
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
