import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'package:breeze_next/ui/components/artwork_box.dart';
import 'package:breeze_next/ui/components/glass_tabs.dart';
import 'package:breeze_next/ui/state/breeze_scope.dart';
import 'package:breeze_next/ui/state/phone_actions.dart';
import 'package:breeze_next/ui/state/window_actions.dart';
import 'support.dart';

class _IPhone implements ApplePhone {
  @override
  bool get beta => false;
  @override
  String get version => '0.7.0';
  @override
  Set<String> get missingPermissions => const {};
  @override
  ({String name, String port}) get output =>
      (name: 'WH-1000XM4', port: 'device');
  @override
  Future<Uint8List?> symbol(List<String> names) async => null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _StubResolver implements SourceResolver {
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async =>
      AudioSource(Uri.parse('https://example.com/${track.id}.webm'), bitrate: 160);
}

class _Harness {
  final Engine engine;
  final BreezeDb db;
  final ProviderContainer container;
  final BreezeUiController controller;
  final List<Track> tracks;

  _Harness._(this.engine, this.db, this.container, this.controller, this.tracks);

  factory _Harness.create() {
    final engine = Engine();
    final db = BreezeDb(NativeDatabase.memory());
    final tracks = [
      Track.fromJson({
        'id': 'dQw4w9WgXcQ',
        'title': 'Essa Tal Liberdade',
        'artist': 'Só Pra Contrariar',
        'duration': 243,
        'source': 'youtube',
        'kind': 'music',
      }),
      Track.fromJson({
        'id': '9bZkp7q19f0',
        'title': 'How You Remind Me',
        'artist': 'Nickelback',
        'duration': 224,
        'source': 'youtube',
        'kind': 'music',
      }),
      Track.fromJson({
        'id': 'kJQP7kiw5Fk',
        'title': 'Clareou',
        'artist': 'Xande de Pilares',
        'duration': 235,
        'source': 'youtube',
        'kind': 'music',
      }),
      Track.fromJson({
        'id': 'JGwWNGJdvx8',
        'title': 'Levitating',
        'artist': 'Dua Lipa',
        'duration': 203,
        'source': 'youtube',
        'kind': 'music',
      }),
      Track.fromJson({
        'id': 'fJ9rUzIMcZQ',
        'title': 'Bohemian Rhapsody',
        'artist': 'Queen',
        'duration': 354,
        'source': 'youtube',
        'kind': 'music',
      }),
      Track.fromJson({
        'id': 'hT_nvWreIhg',
        'title': 'Counting Stars',
        'artist': 'OneRepublic',
        'duration': 257,
        'source': 'youtube',
        'kind': 'music',
      }),
    ];

    final container = ProviderContainer(
      overrides: [
        engineProvider.overrideWithValue(engine),
        dbProvider.overrideWithValue(db),
        clientVersionProvider.overrideWithValue('1.20261201.01.00'),
        resolverProvider.overrideWithValue(_StubResolver()),
      ],
    );

    final library = Library.fromJson({
      'version': 1,
      'playlists': [
        {
          'id': 'pl-fav',
          'name': 'Favorites',
          'tracks': [tracks[0].toJson(), tracks[1].toJson()],
        },
        {
          'id': 'pl-pagode',
          'name': 'Pagode 90s',
          'tracks': [tracks[0].toJson(), tracks[2].toJson()],
        },
      ],
      'knownTracks': [for (final t in tracks) t.toJson()],
      'history': [tracks[2].toJson()],
    });

    final controller = BreezeUiController(
      container,
      initialLibrary: library,
      initialCatalog: tracks,
      initialRecentSearches: const ['Nickelback', 'Só Pra Contrariar'],
      initialLyrics: Lyrics(
        '[00:00.00]O que é que eu vou fazer com essa tal liberdade\n'
        '[00:08.50]Se estou na solidão pensando em você\n'
        '[00:16.00]Eu nunca imaginei sentir tanta saudade\n',
      ),
    );

    container.read(queueProvider.notifier).replace(
      Timeline([
        QueueEntry(tracks[2]),
        QueueEntry(tracks[0]),
        QueueEntry(tracks[1], origin: Origin.autoplay),
        QueueEntry(tracks[3], origin: Origin.autoplay),
      ], index: 1),
    );

    return _Harness._(engine, db, container, controller, tracks);
  }

  Future<void> dispose() async {
    controller.dispose();
    container.dispose();
    await db.close();
  }
}

Future<void> _pumpAnim(WidgetTester tester, [int ms = 480]) async {
  await tester.pump();
  await tester.pump(Duration(milliseconds: ms));
}

Future<void> _setSurface(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _captureBoundary(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String path,
) async {
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
  });
}

void main() {
  testWidgets('Desktop 1440x900 and 1024x700 render WideShell with tabs and Clear Glass pill', (
    tester,
  ) async {
    final h = _Harness.create();
    addTearDown(h.dispose);

    await _setSurface(tester, const Size(1440, 900));
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('breeze-wide-shell')), findsOneWidget);
    expect(find.byKey(const ValueKey('wide-sidebar')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-floating-pill')), findsOneWidget);
    expect(find.byKey(const ValueKey('wide-right-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('right-pane-player')), findsOneWidget);

    // Switch right panel tabs: Player -> Queue -> Lyrics
    await tester.tap(find.byKey(const ValueKey('right-tab-queue')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('right-pane-queue')), findsOneWidget);
    expect(find.byKey(const ValueKey('queue-autoplay-toggle')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('right-tab-lyrics')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('right-pane-lyrics')), findsOneWidget);

    // Resize to 1024x700 without layout errors
    await _setSurface(tester, const Size(1024, 700));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('breeze-wide-shell')), findsOneWidget);
    expect(find.byKey(const ValueKey('desktop-floating-pill')), findsOneWidget);
  });

  testWidgets('an iPhone also shows what the music comes out of', (tester) async {
    for (final size in const [Size(320, 568), Size(375, 667), Size(402, 874)]) {
      final h = _Harness.create();
      h.controller.phone = _IPhone();
      await _setSurface(tester, size);
      await tester.pumpWidget(
        BreezeApp(
          key: ValueKey(size),
          controller: h.controller,
          loadNetworkImage: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const ValueKey('mobile-mini-player')));
      await _pumpAnim(tester);
      final output = find.byKey(const ValueKey('big-player-output'));
      expect(output, findsOneWidget);
      expect(find.text('WH-1000XM4'), findsOneWidget);
      expect(tester.getRect(output).bottom, lessThanOrEqualTo(size.height));
      // In the middle, between Queue and Breeze Together.
      Rect at(String k) => tester.getRect(find.byKey(ValueKey(k)));
      expect(tester.getRect(output).center.dx, moreOrLessEquals(size.width / 2));
      expect(at('big-player-tool-queue').right, lessThan(tester.getRect(output).left));
      expect(at('big-player-tool-together').left, greaterThan(tester.getRect(output).right));
      expect(find.byKey(const ValueKey('big-player-playon')), findsNothing);
      // The timer is at the top, away from the scrubber.
      expect(at('big-player-tool-timer').bottom, lessThan(at('big-player-like').top));
      expect(at('big-player-tool-timer').bottom, lessThan(at('big-player-scrubber').top));
      await tester.pumpWidget(const SizedBox());
      h.dispose();
    }
  });

  testWidgets('Mobile 390x844 Big Player preserves every Breeze control and keeps transport pinned across Queue/Lyrics', (
    tester,
  ) async {
    final h = _Harness.create();
    addTearDown(h.dispose);

    await _setSurface(tester, const Size(390, 844));
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const ValueKey('breeze-compact-shell')), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-mini-player')), findsOneWidget);

    // Tap mini-player to open Big Player
    await tester.tap(find.byKey(const ValueKey('mobile-mini-player')));
    await _pumpAnim(tester);

    // Verify ALL required Breeze Big Player controls exist
    final requiredKeys = [
      'big-player-collapse',
      'big-player-cover-region',
      'big-player-lyrics-pill',
      'big-player-like',
      'big-player-dislike',
      'big-player-status',
      'big-player-quality',
      'big-player-eq',
      'big-player-scrubber',
      'big-player-mode',
      'big-player-prev',
      'big-player-play-pause',
      'big-player-next',
      'big-player-tool-queue',
      'big-player-tool-timer',
      'big-player-tool-together',
      'big-player-playon',
    ];
    for (final k in requiredKeys) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: 'Missing $k');
    }

    // One button goes through every mode.
    await tester.tap(find.byKey(const ValueKey('big-player-like')));
    expect(h.controller.reactionFor(h.tracks[0].id), Reaction.like);
    final modes = <String>[];
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const ValueKey('big-player-mode')));
      await tester.pump(const Duration(milliseconds: 50));
      modes.add(
        h.controller.shuffle ? 'shuffle' : h.controller.repeatMode.name,
      );
    }
    expect(modes, ['one', 'all', 'shuffle', 'off']);

    // Holding the title downloads. Later it asks, and only Remove throws the
    // song away.
    final id = h.tracks[0].id;
    Future<void> hold() async {
      await tester.longPress(
        find.descendant(
          of: find.byKey(const ValueKey('big-player-pinned-controls')),
          matching: find.text(h.tracks[0].title),
        ),
      );
      await _pumpAnim(tester);
      await tester.tap(find.byKey(const ValueKey('ctx-download')));
      await _pumpAnim(tester);
    }

    await hold();
    expect(h.controller.isDownloaded(id), isTrue);
    expect(find.byKey(const ValueKey('big-player-downloaded')), findsOneWidget);
    for (final (answer, kept) in [('Cancel', true), ('Remove', false)]) {
      await hold();
      expect(h.controller.isDownloaded(id), isTrue);
      await tester.tap(find.text(answer).last);
      await _pumpAnim(tester);
      expect(h.controller.isDownloaded(id), kept);
    }

    // Switch upper region to Queue -> controls stay pinned!
    await tester.tap(find.byKey(const ValueKey('big-player-tool-queue')));
    await _pumpAnim(tester);
    expect(find.byKey(const ValueKey('big-player-queue-region')), findsOneWidget);
    expect(find.byKey(const ValueKey('big-player-pinned-controls')), findsOneWidget);
    expect(find.byKey(const ValueKey('big-player-play-pause')), findsOneWidget);

    // Toggle AutoPlay off -> shows honest empty queue message
    await tester.tap(find.byKey(const ValueKey('queue-autoplay-toggle')));
    await _pumpAnim(tester, 100);
    expect(find.textContaining('AutoPlay'), findsWidgets);

    // Switch back to Cover, then tap Lyrics pill -> lyrics render & delay adjusts
    await tester.tap(find.byKey(const ValueKey('big-player-tool-queue')));
    await _pumpAnim(tester);
    await tester.tap(find.byKey(const ValueKey('big-player-lyrics-pill')));
    await _pumpAnim(tester);
    expect(find.byKey(const ValueKey('big-player-lyrics-region')), findsOneWidget);
    expect(find.byKey(const ValueKey('big-player-pinned-controls')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('lyrics-delay-plus')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(h.controller.lyricsDelaySec, 0.5);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('lyrics-delay-readout'))).data,
      '+0.5s',
    );
  });

  testWidgets('the phone player goes between Cover, Queue and Lyrics from its header', (
    tester,
  ) async {
    final h = _Harness.create();
    addTearDown(h.dispose);
    Finder key(String k) => find.byKey(ValueKey(k));
    for (final size in const [Size(320, 568), Size(390, 844)]) {
      await _setSurface(tester, size);
      await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
      h.controller.openBigPlayer(region: BigPlayerRegion.cover);
      await tester.pumpAndSettle();

      // Tapping the open tab leaves it open.
      for (final region in ['lyrics', 'lyrics', 'cover', 'queue', 'cover']) {
        await tester.tap(key('big-player-tab-$region'));
        await tester.pumpAndSettle();
        expect(key('big-player-$region-region'), findsOneWidget);
      }
      Rect at(String k) => tester.getRect(key(k));
      expect(at('big-player-tab-queue').center.dx, moreOrLessEquals(size.width / 2));

      // The three tools line up, are large enough to hit and say what they are.
      const tools = ['big-player-tool-queue', 'big-player-playon', 'big-player-tool-together'];
      for (final (i, tool) in tools.indexed) {
        expect(at(tool).height, greaterThanOrEqualTo(48));
        final name = find.descendant(
          of: key(tool),
          matching: find.text(['Queue', 'Play on', 'Breeze Together'][i]),
        );
        expect(tester.widget<Text>(name).style!.fontSize, 12);
        expect(at(tool).top, at(tools.first).top);
        expect(at(tool).bottom, at(tools.first).bottom);
      }

      // Lyrics buttons: easy to hit, with nothing drawn around them.
      h.controller.setBigPlayerRegion(BigPlayerRegion.lyrics);
      await tester.pumpAndSettle();
      for (final id in ['lyrics-search', 'lyrics-translate']) {
        expect(tester.getSize(key(id)), const Size(44, 44));
      }
      h.controller.closeBigPlayer();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('each control has one place on screen', (tester) async {
    final h = _Harness.create();
    addTearDown(h.dispose);
    Finder key(String k) => find.byKey(ValueKey(k));
    for (final (width, together) in [
      (1440.0, 'right-panel-together'),
      (980.0, 'right-panel-together'),
      (979.0, 'desktop-pill-together'),
      // The test font is about twice as wide as a real one: no less than this.
      (900.0, 'desktop-pill-together'),
    ]) {
      await _setSurface(tester, Size(width, 800));
      await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.groups_2_outlined), findsOneWidget, reason: '$width');
      expect(key(together), findsOneWidget, reason: '$width');
      expect(key('desktop-pill-eq'), findsOneWidget);
      expect(find.text('EQ').evaluate().length, lessThanOrEqualTo(1));
      expect(key('home-glass-style'), findsNothing);
      expect(
        find.descendant(of: key('desktop-floating-pill'), matching: find.text('Só Pra Contrariar')),
        findsOneWidget,
      );
      // The full name goes before the quality where both do not fit.
      expect(find.text('Breeze Together'), findsOneWidget, reason: '$width');
      if (width == 900) {
        expect(key('desktop-pill-quality'), findsNothing);
      } else {
        expect(tester.widget<Text>(key('desktop-pill-quality')).data, '160k');
      }
    }
    await _setSurface(tester, const Size(390, 844));
    await tester.pumpAndSettle();
    expect(key('home-profile-btn'), findsOneWidget);
    expect(find.byIcon(Icons.groups_2_outlined), findsNothing);
  });

  testWidgets('a wide Library shows its categories as cards with counts', (tester) async {
    final h = _Harness.create();
    addTearDown(h.dispose);
    h.controller.setRoute(BreezeRoute.library);
    Finder key(String k) => find.byKey(ValueKey(k));
    for (final width in [1440.0, 980.0, 900.0]) {
      await _setSurface(tester, Size(width, 700));
      await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
      await tester.pumpAndSettle();
      for (final (id, count) in [('playlists', 2), ('liked', 0), ('artists', 3), ('songs', 3)]) {
        expect(tester.widget<Text>(key('library-cat-$id-count')).data, '$count');
      }
      expect(key('library-open-replay'), findsOneWidget);
      final grid = tester.getRect(key('library-recently-added-grid'));
      expect(grid.top, lessThan(400), reason: 'above the fold at $width');
    }
    await tester.tap(key('library-cat-artists'));
    await tester.pumpAndSettle();
    expect(key('library-artists-view'), findsOneWidget);
  });

  testWidgets('Animated glass sheets (Together, EQ, Timer, Playlist, Play On) and grouped Context Menu open & dismiss cleanly', (
    tester,
  ) async {
    final h = _Harness.create();
    addTearDown(h.dispose);

    await _setSurface(tester, const Size(1440, 900));
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    await tester.pump(const Duration(milliseconds: 50));

    // Breeze Together sheet
    await tester.tap(find.byKey(const ValueKey('right-panel-together')));
    await _pumpAnim(tester, 400);
    expect(find.byKey(const ValueKey('glass-sheet-together')), findsOneWidget);
    expect(h.controller.togetherFresh, isFalse);
    await tester.tap(find.byKey(const ValueKey('together-queue-fresh')));
    await _pumpAnim(tester, 300);
    expect(h.controller.togetherFresh, isTrue);
    expect(find.textContaining('Your queue is saved'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('together-start-btn')));
    await _pumpAnim(tester, 100);
    expect(h.controller.togetherActive, isTrue);
    expect(find.byKey(const ValueKey('together-active-code')), findsOneWidget);

    // Dismiss via Escape key
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpAnim(tester, 400);
    expect(h.controller.activeSheet, isNull);

    // EQ sheet (Spatial Sound + Deep Bass + Headset Profile + Equalizer preset)
    await tester.tap(find.byKey(const ValueKey('desktop-pill-eq')));
    await _pumpAnim(tester, 400);
    expect(find.byKey(const ValueKey('glass-sheet-eq')), findsOneWidget);
    expect(find.byKey(const ValueKey('spatial-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('deep-bass-slider')), findsOneWidget);
    expect(find.byKey(const ValueKey('headset-profile-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('eq-preset-menu')), findsOneWidget);
    // Toggle Spatial 3D + Deep Bass
    for (final mode in [...SpatialMode.values.skip(1), SpatialMode.immersive]) {
      await tester.tap(find.byKey(ValueKey('spatial-mode-${mode.name}')));
      await _pumpAnim(tester, 300);
      expect(h.controller.spatialMode, mode);
    }
    h.controller.setBassBoost(6);
    await _pumpAnim(tester, 50);
    expect(find.text('+6 dB'), findsWidgets);
    // Select Bass EQ preset and layer Headset Profile independently
    await tester.ensureVisible(find.byKey(const ValueKey('eq-preset-menu')));
    await tester.tap(find.byKey(const ValueKey('eq-preset-menu')));
    await _pumpAnim(tester, 200);
    await tester.tap(find.text('Bass').last);
    await _pumpAnim(tester, 100);
    expect(h.controller.eqPreset, 'bass');
    // Layering a Headset Profile must NOT overwrite the Bass EQ preset
    h.controller.selectAutoEq('sony-wh-1000xm4');
    await _pumpAnim(tester, 50);
    expect(h.controller.eqPreset, 'bass');
    expect(h.controller.autoEqProfileId, 'sony-wh-1000xm4');
    expect(h.controller.effectiveEqBands.first, 6);
    expect(h.controller.effectiveEqBands[6], 3);
    await tester.tap(find.byKey(const ValueKey('glass-sheet-close')));
    await _pumpAnim(tester, 400);

    // Play On sheet
    await tester.tap(find.byKey(const ValueKey('desktop-pill-playon')));
    await _pumpAnim(tester, 400);
    expect(find.byKey(const ValueKey('glass-sheet-playOn')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('playon-device-Living Room TV')));
    await _pumpAnim(tester, 100);
    expect(h.controller.activeDeviceName, 'Living Room TV');
    h.controller.closeSheet();
    await _pumpAnim(tester, 400);

    // Sleep Timer + Playlist sheets
    h.controller.openSheet(BreezeSheetType.timer);
    await _pumpAnim(tester, 400);
    expect(find.byKey(const ValueKey('glass-sheet-timer')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('timer-opt-30 min')));
    await _pumpAnim(tester, 400);
    expect(h.controller.sleepTimerLabel, '30 min');

    h.controller.openSheet(BreezeSheetType.playlist);
    await _pumpAnim(tester, 400);
    expect(find.byKey(const ValueKey('glass-sheet-playlist')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('playlist-new-input')),
      'Roadtrip',
    );
    await tester.tap(find.byKey(const ValueKey('playlist-create-btn')));
    await _pumpAnim(tester, 400);
    expect(h.controller.library.playlists.any((p) => p.name == 'Roadtrip'), isTrue);

    // Grouped Context Menu
    h.controller.openContextMenu(h.tracks[1]);
    await _pumpAnim(tester, 300);
    expect(find.byKey(const ValueKey('breeze-context-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('ctx-download')), findsOneWidget);
    expect(find.byKey(const ValueKey('ctx-favorite')), findsOneWidget);
    expect(find.byKey(const ValueKey('ctx-share')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ctx-play-next')));
    await _pumpAnim(tester, 300);
    expect(h.controller.contextMenuTrack, isNull);
  });

  testWidgets('Zero-loss Search round trip preserves route, Library scope, query, selection, and scroll across Big Player expand/collapse', (
    tester,
  ) async {
    final h = _Harness.create();
    addTearDown(h.dispose);

    await _setSurface(tester, const Size(390, 844));
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    await tester.pump(const Duration(milliseconds: 50));

    // Navigate to Search
    await tester.tap(find.byKey(const ValueKey('mnav-search')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('search-category-tiles')), findsOneWidget);

    // Switch scope to Library and search
    await tester.tap(find.byKey(const ValueKey('search-input')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-scope-library')));
    await tester.enterText(find.byKey(const ValueKey('search-input')), 'Remind');
    await tester.pump(const Duration(milliseconds: 50));

    final resultFinder = find.byKey(const ValueKey('search-result-9bZkp7q19f0'));
    expect(resultFinder, findsOneWidget);
    await tester.tap(resultFinder);
    await tester.pump(const Duration(milliseconds: 100));

    // Expand Big Player over Search, switch to Queue, then collapse
    await tester.tap(find.byKey(const ValueKey('mobile-mini-player')));
    await _pumpAnim(tester);
    await tester.tap(find.byKey(const ValueKey('big-player-tool-queue')));
    await _pumpAnim(tester);
    await tester.tap(find.byKey(const ValueKey('big-player-collapse')));
    await _pumpAnim(tester);

    // Assert exact restoration
    expect(h.controller.route, BreezeRoute.search);
    expect(h.controller.searchState.scope, Scope.library);
    expect(h.controller.searchState.query, 'Remind');
    expect(h.controller.searchState.selection, '9bZkp7q19f0');
    expect(find.byKey(const ValueKey('search-result-9bZkp7q19f0')), findsOneWidget);
  });

  testWidgets('Library categories, Albums grid, Artists A-Z rail, Appearance fallbacks, and Reduced Motion', (
    tester,
  ) async {
    final h = _Harness.create();
    addTearDown(h.dispose);

    await _setSurface(tester, const Size(390, 844));
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(390, 844),
          disableAnimations: true,
          highContrast: true,
        ),
        child: BreezeApp(controller: h.controller, loadNetworkImage: false),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Open Library -> Artists -> verify A-Z rail
    await tester.tap(find.byKey(const ValueKey('mnav-library')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('library-overview')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('library-cat-artists')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('library-artists-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('artists-az-rail')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('az-N')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Nickelback'), findsOneWidget);

    // Back -> Albums grid
    await tester.tap(find.byKey(const ValueKey('library-sub-back')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('library-cat-albums')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('library-albums-view')), findsOneWidget);

    // Test Light, OLED, Frosted, Solid OLED modes without error
    h.controller.setThemeMode(BreezeThemeMode.light);
    h.controller.setGlassAppearance(GlassAppearance.frosted);
    await tester.pump(const Duration(milliseconds: 50));
    h.controller.setThemeMode(BreezeThemeMode.oled);
    h.controller.setGlassAppearance(GlassAppearance.solidOled);
    await tester.pump(const Duration(milliseconds: 50));
    expect(h.controller.themeMode, BreezeThemeMode.oled);
  });

  testWidgets(
    'Desktop Search allows Space while typing, imports YouTube links, and keeps Volume visible',
    (tester) async {
      final h = _Harness.create();
      addTearDown(h.dispose);
      String? imported;
      h.controller.onImportLink = (url) async {
        imported = url;
      };

      await _setSurface(tester, const Size(1024, 700));
      await tester.pumpWidget(
        BreezeApp(controller: h.controller, loadNetworkImage: false),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Home stays clean (no dedicated Home link bar); precision Volume lives in right sidebar
      expect(find.byKey(const ValueKey('home-import-link')), findsNothing);
      expect(find.byKey(const ValueKey('right-panel-volume')), findsOneWidget);
      expect(find.byKey(const ValueKey('right-panel-mute')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-pill-volume')), findsNothing);
      expect(find.byKey(const ValueKey('desktop-pill-elapsed')), findsOneWidget);
      expect(find.byKey(const ValueKey('desktop-pill-duration')), findsOneWidget);

      // Library excludes disliked and history-only tracks
      final previewOnly = Track.fromJson({
        'id': 'AbCdEfGhIjK',
        'title': 'Random Preview',
        'artist': 'Someone',
        'duration': 180,
        'source': 'youtube',
        'kind': 'music',
      });
      h.controller.replaceLibrary(h.controller.library.recordPlay(previewOnly));
      expect(h.controller.savedTracks.any((t) => t.id == previewOnly.id), isFalse);
      h.controller.toggleDislike(previewOnly);
      expect(h.controller.savedTracks.any((t) => t.id == previewOnly.id), isFalse);
      h.controller.toggleLike(previewOnly);
      expect(h.controller.savedTracks.any((t) => t.id == previewOnly.id), isTrue);

      // Mute toggles to 0 and restores previous volume
      final initialVol = h.controller.volume;
      await tester.tap(find.byKey(const ValueKey('right-panel-mute')));
      await tester.pump(const Duration(milliseconds: 30));
      expect(h.controller.volume, 0);
      await tester.tap(find.byKey(const ValueKey('right-panel-mute')));
      await tester.pump(const Duration(milliseconds: 30));
      expect(h.controller.volume, initialVol);

      // Navigate to Search, focus the input, and send a physical Space key event
      await tester.tap(find.byKey(const ValueKey('nav-search')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const ValueKey('search-input')));
      await tester.pump(const Duration(milliseconds: 30));
      final wasPlaying = h.controller.isPlaying;
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump(const Duration(milliseconds: 30));
      // Space must NOT toggle playback while focused in Search TextField
      expect(h.controller.isPlaying, wasPlaying);

      // Pasting and submitting a YouTube URL inside Search imports it
      const ytUrl = 'https://music.youtube.com/watch?v=ZB0amc1TZ3Y';
      await tester.enterText(find.byKey(const ValueKey('search-input')), ytUrl);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('search-import-link')), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 50));
      expect(imported, ytUrl);

      // Bottom-left Profile footer opens animated Profile sheet & updates display name
      expect(find.byKey(const ValueKey('sidebar-profile-btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar-profile-btn')));
      await _pumpAnim(tester, 400);
      expect(find.byKey(const ValueKey('glass-sheet-profile')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('profile-name-input')), 'Sam');
      await tester.tap(find.byKey(const ValueKey('profile-save-name')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(h.controller.displayProfileName, 'Sam');
      expect(find.text('Sam'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpAnim(tester, 400);
      await tester.pump(const Duration(seconds: 4));

      // Wide Big Player also exposes Volume slider
      await tester.tap(find.byKey(const ValueKey('desktop-pill-open-player')));
      await _pumpAnim(tester);
      expect(find.byKey(const ValueKey('big-player-volume')), findsOneWidget);
    },
  );

  testWidgets('a liked cover gets a heart, and a click on a cover plays it', (
    tester,
  ) async {
    await _setSurface(tester, const Size(1440, 900));
    final h = _Harness.create();
    addTearDown(h.dispose);
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    await tester.pump(const Duration(milliseconds: 420));
    final card = find.byType(EditorialCoverCard).first;
    final track = tester.widget<EditorialCoverCard>(card).track;
    final heart = find.descendant(
      of: card,
      matching: find.byKey(ValueKey('liked-heart-${track.id}')),
    );
    final liked = h.controller.reactionFor(track.id) == Reaction.like;
    expect(heart, liked ? findsOneWidget : findsNothing);
    h.controller.toggleLike(track);
    await tester.pump();
    expect(heart, liked ? findsNothing : findsOneWidget);

    expect(
      find.descendant(of: card, matching: find.byIcon(Icons.play_arrow_rounded)),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.byIcon(Icons.more_horiz_rounded)),
      findsOneWidget,
    );
    // Under a mouse the heart likes and unlikes, and nothing starts playing.
    final before = h.controller.currentTrack?.id;
    final empty = find.descendant(
      of: card,
      matching: find.byKey(ValueKey('empty-heart-${track.id}')),
    );
    if (h.controller.reactionFor(track.id) == Reaction.like) {
      h.controller.toggleLike(track);
      await tester.pump();
    }
    expect(empty, findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(card));
    await tester.pumpAndSettle();
    expect(empty, findsOneWidget);
    for (final on in [true, false]) {
      final at = tester.getCenter(find.byKey(ValueKey('heart-button-${track.id}')));
      await mouse.moveTo(at);
      await mouse.down(at);
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(h.controller.reactionFor(track.id) == Reaction.like, on);
      expect(heart, on ? findsOneWidget : findsNothing);
      expect(h.controller.currentTrack?.id, before);
    }
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(empty, findsNothing);

    // A finger on the same corner plays the song.
    await tester.tapAt(tester.getTopRight(card) + const Offset(-20, 20));
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.controller.currentTrack?.id, track.id);
  });

  testWidgets('Visual verification screenshots at 1440x900, 1024x700, and 390x844', (
    tester,
  ) async {
    final outDir = Platform.environment['BREEZE_SCREENSHOT_DIR'];
    if (outDir == null || outDir.isEmpty) return;

    await tester.runAsync(() async {
      final home = Platform.environment['HOME'] ?? '/home/sam';
      final fontDir = '$home/development/flutter/bin/cache/artifacts/material_fonts';
      Future<void> loadFont(String family, List<String> files) async {
        final loader = FontLoader(family);
        var loaded = 0;
        for (final name in files) {
          final f = File('$fontDir/$name');
          if (f.existsSync()) {
            final bytes = await f.readAsBytes();
            loader.addFont(Future.value(ByteData.sublistView(bytes)));
            loaded++;
          }
        }
        if (loaded > 0) await loader.load();
      }

      await loadFont('Roboto', [
        'Roboto-Regular.ttf',
        'Roboto-Medium.ttf',
        'Roboto-Bold.ttf',
        'Roboto-Black.ttf',
      ]);
      await loadFont('MaterialIcons', ['MaterialIcons-Regular.otf']);
    });

    final h = _Harness.create();
    addTearDown(h.dispose);
    final boundaryKey = GlobalKey();

    Future<void> renderAt(Size size) async {
      await _setSurface(tester, size);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: BreezeApp(controller: h.controller, loadNetworkImage: false),
        ),
      );
      await tester.pump(const Duration(milliseconds: 420));
    }

    // 1. Desktop 1440x900 Home + Clear Glass Pill + Right Player Panel
    await renderAt(const Size(1440, 900));
    await _captureBoundary(tester, boundaryKey, '$outDir/desktop_1440x900.png');

    // 2. Desktop 1024x700 with Right Panel on Queue
    h.controller.setRightTab(RightPanelTab.queue);
    await renderAt(const Size(1024, 700));
    await _captureBoundary(tester, boundaryKey, '$outDir/desktop_1024x700.png');

    // 3. Mobile 390x844 Home with Clear Glass Floating Mini-Player + Nav
    await renderAt(const Size(390, 844));
    await _captureBoundary(tester, boundaryKey, '$outDir/mobile_390x844_home.png');

    // 4. Mobile 390x844 Big Player (Cover + all Breeze controls)
    h.controller.openBigPlayer(region: BigPlayerRegion.cover);
    await _pumpAnim(tester);
    await _captureBoundary(tester, boundaryKey, '$outDir/mobile_390x844_player.png');

    // 5. Mobile 390x844 Animated Glass Breeze Together Sheet over Big Player
    h.controller.openSheet(BreezeSheetType.together);
    await _pumpAnim(tester);
    await _captureBoundary(
      tester,
      boundaryKey,
      '$outDir/mobile_390x844_together_sheet.png',
    );
  });

  testWidgets('glass tabs lift into a lens, follow a drag and ignore a scroll', (
    tester,
  ) async {
    final h = _Harness.create();
    addTearDown(h.dispose);
    final picked = <int>[];
    var selected = 0;
    await tester.pumpWidget(
      BreezeScope(
        controller: h.controller,
        child: MaterialApp(
          home: Material(
            child: StatefulBuilder(
              builder: (context, setState) => ListView(
                children: [
                  BreezeGlassTabs(
                    tabs: const [(0, 'A', 'a'), (1, 'B', 'b'), (2, 'C', 'c')],
                    selected: selected,
                    onSelected: (v) => setState(() => picked.add(selected = v)),
                  ),
                  const SizedBox(height: 2000),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    Offset at(String id) => tester.getCenter(find.byKey(ValueKey(id)));

    final drag = await tester.startGesture(at('a'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(GlassLensRim), findsOneWidget);
    await drag.moveTo(at('b'));
    await drag.moveTo(at('c'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(picked, isEmpty);
    await drag.up();
    await tester.pumpAndSettle();
    expect(picked, [2]);
    expect(find.byType(GlassLensRim), findsNothing);

    await tester.tap(find.byKey(const ValueKey('b')));
    await tester.pumpAndSettle();
    expect(picked, [2, 1]);

    await tester.dragFrom(at('a'), const Offset(0, -90));
    await tester.pumpAndSettle();
    expect(picked, [2, 1]);

    await tester.drag(find.byType(ListView), const Offset(0, 200));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at('b') + const Offset(0, 300));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(at('c'));
    await tester.pumpAndSettle();
    final lens = tester.getCenter(find.byType(GlassLensRim));
    expect((lens - at('c')).distance, lessThan(12));
    await mouse.moveTo(at('b') + const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.byType(GlassLensRim), findsNothing);
    expect(picked, [2, 1]);
  });

  testWidgets('glass follows a mouse that never stops moving', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness.create();
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    for (final (from, to) in [
      ('right-tab-player', 'right-tab-lyrics'),
      ('nav-home', 'nav-settings'),
    ]) {
      final a = tester.getCenter(find.byKey(ValueKey(from)));
      final b = tester.getCenter(find.byKey(ValueKey(to)));
      await mouse.moveTo(a);
      await tester.pumpAndSettle();
      // An event before every frame, as a real mouse sends them.
      for (var i = 1; i <= 20; i++) {
        await mouse.moveTo(Offset.lerp(a, b, i / 20)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      final lens = tester.getCenter(find.byType(GlassLensRim));
      expect((lens - a).distance, greaterThan((b - a).distance * 0.6), reason: to);
      await tester.pumpAndSettle();
      expect((tester.getCenter(find.byType(GlassLensRim)) - b).distance, lessThan(12));
      await mouse.moveTo(const Offset(640, 400));
      await tester.pumpAndSettle();
      expect(find.byType(GlassLensRim), findsNothing);
    }
    expect(h.controller.route, BreezeRoute.home);
    await tester.tap(find.byKey(const ValueKey('nav-library')));
    await tester.pumpAndSettle();
    expect(h.controller.route, BreezeRoute.library);
  });

  testWidgets('a playing song moves the time and leaves the window alone', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness.create();
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    unawaited(h.controller.playTrack(h.tracks.first, contextTracks: h.tracks));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    void at(int ms) => h.engine.signals.add(
      AudioEvent(h.engine.generation, Signal.position, Duration(milliseconds: ms)),
    );
    h.engine.signals.add(AudioEvent(h.engine.generation, Signal.ready));
    at(100);
    await tester.pump(const Duration(milliseconds: 600));
    var told = 0;
    h.controller.addListener(() => told++);
    for (var ms = 120; ms <= 4000; ms += 20) {
      at(ms);
    }
    await tester.pump(const Duration(milliseconds: 20));
    expect(told, 0);
    final elapsed = find.byKey(const ValueKey('desktop-pill-elapsed'));
    expect(tester.widget<Text>(elapsed).data, '0:04');
    // A jump is news: media controls and other devices must hear of it.
    at(90000);
    await tester.pump(const Duration(milliseconds: 20));
    expect(told, 1);
    expect(tester.widget<Text>(elapsed).data, '1:30');
    unawaited(h.controller.togglePlayPause());
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a page nobody sees sleeps, and wakes up to date', (tester) async {
    final h = _Harness.create();
    var builds = 0;
    var awake = true;
    late StateSetter set;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: BreezeScope(
          controller: h.controller,
          child: StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return SleepingPage(
                awake: awake,
                child: Builder(
                  builder: (context) {
                    builds++;
                    return Text(BreezeScope.of(context).themeMode.name);
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    set(() => awake = false);
    await tester.pump();
    builds = 0;
    h.controller.setThemeMode(BreezeThemeMode.oled);
    await tester.pump();
    set(() {});
    await tester.pump();
    expect(builds, 0);
    set(() => awake = true);
    await tester.pump();
    expect(find.text('oled'), findsOneWidget);
    h.controller.setThemeMode(BreezeThemeMode.light);
    await tester.pump();
    expect(find.text('light'), findsOneWidget);
  });

  testWidgets('on Search, typing needs no click and Space plays until then', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness.create();
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    unawaited(h.controller.playTrack(h.tracks.first));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const ValueKey('nav-search')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    TextField field() =>
        tester.widget(find.byKey(const ValueKey('search-input')));
    expect(field().focusNode!.hasFocus, isTrue);
    expect(field().showCursor, isFalse);
    final playing = h.controller.isPlaying;
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.controller.isPlaying, !playing);
    expect(h.controller.searchState.query, '');

    tester.testTextInput.enterText('é');
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.controller.searchState.query, 'é');
    expect(field().showCursor, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 100));
    expect(h.controller.isPlaying, !playing);

    // Nothing typed elsewhere may land in the hidden field.
    await tester.tap(find.byKey(const ValueKey('nav-home')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.testTextInput.hasAnyClients, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('small covers are small pictures, never below their box', (tester) async {
    addTearDown(tester.view.reset);
    Future<(String, int?)> cover(String url, double size, double dpr) async {
      tester.view.devicePixelRatio = dpr;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: BreezeArtworkBox(
              size: size,
              track: Track.fromJson({
                'id': 'dQw4w9WgXcQ',
                'title': 'A',
                'artist': 'B',
                'duration': 1,
                'source': 'youtube',
                'kind': 'music',
                'thumbnail': url,
              }),
            ),
          ),
        ),
      );
      final image = tester.widget<Image>(find.byType(Image)).image;
      return switch (image) {
        ResizeImage(:final imageProvider as NetworkImage, :final height) =>
          (imageProvider.url, height),
        NetworkImage(:final url) => (url, null),
        _ => ('', null),
      };
    }

    const art = 'https://lh3.googleusercontent.com/a=w544-h544-l90-rj';
    const video = 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg';
    for (final (size, dpr) in [(44.0, 1.0), (60.0, 3.0), (180.0, 1.0)]) {
      expect(await cover(art, size, dpr), (
        'https://lh3.googleusercontent.com/a=w180-h180-l90-rj',
        180,
      ));
      expect(await cover(video, size, dpr), (
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
        180,
      ));
    }
    // Large, the picture of a video is sharp too.
    expect(await cover(video, 181, 1), (
      'https://i.ytimg.com/vi/dQw4w9WgXcQ/hq720.jpg',
      544,
    ));
    expect(await cover(art, 181, 1), (art, null));
    expect(await cover(art, 61, 3), (art, null));
  });

  testWidgets('the player asks for a cover as sharp as the screen', (tester) async {
    Future<List<String>> asked(String url, double dpr) async {
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(devicePixelRatio: dpr),
            child: Center(
              child: SizedBox(
                width: 320,
                child: BreezeArtworkBox(
                  key: ValueKey('$url$dpr'),
                  sharp: true,
                  track: Track.fromJson({'id': 'dQw4w9WgXcQ', 'title': 'x', 'artist': 'y', 'source': 'youtube', 'thumbnail': url}),
                ),
              ),
            ),
          ),
        ),
      );
      return [
        for (final image in tester.widgetList<Image>(find.byType(Image)))
          switch (image.image) {
            ResizeImage(:final imageProvider as NetworkImage) => imageProvider.url,
            NetworkImage(:final url) => url,
            _ => '',
          },
      ];
    }

    const art = 'https://lh3.googleusercontent.com/s=w544-h544-l90-rj';
    const big = 'https://lh3.googleusercontent.com/s=w1080-h1080-l90-rj';
    expect(await asked(art, 3), contains(big));
    expect(await asked(art, 1), [art], reason: 'a plain PC screen needs no more');
  });

  testWidgets('no list inherits a gap from the window buttons or status bar', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = _Harness.create();
    h.controller.window = _Window();
    await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
    await tester.pumpAndSettle();
    final list = find.byKey(const ValueKey('sidebar-playlists'));
    expect(tester.widget<ListView>(list).padding, EdgeInsets.zero);
    final first = find.descendant(of: list, matching: find.byType(InkWell)).first;
    expect(tester.getRect(first).top, tester.getRect(list).top);

    // Grids inside a page have no padding of their own on a phone either.
    h.controller.window = null;
    tester.view.physicalSize = const Size(412, 915);
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 48);
    for (final (route, sub) in [
      (BreezeRoute.home, LibrarySubView.overview),
      (BreezeRoute.search, LibrarySubView.overview),
      (BreezeRoute.library, LibrarySubView.albums),
    ]) {
      h.controller
        ..setLibrarySubView(sub)
        ..setRoute(route);
      await tester.pumpAndSettle();
      for (final e in find.byType(GridView, skipOffstage: false).evaluate()) {
        expect((e.widget as GridView).padding, EdgeInsets.zero, reason: '$route');
      }
    }
    expect(find.byType(GridView, skipOffstage: false), findsWidgets);
  });

  testWidgets('the PC window has its own buttons and drags from empty space on top', (tester) async {
    final h = await _Harness.create();
    addTearDown(h.dispose);
    final window = _Window();
    h.controller.window = window;
    for (final width in [1280.0, 900.0, 520.0]) {
      tester.view
        ..physicalSize = Size(width, 820)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(BreezeApp(controller: h.controller, loadNetworkImage: false));
      await _pumpAnim(tester, 400);
      final buttons = tester.getRect(find.byKey(const ValueKey('window-minimize')))
          .expandToInclude(tester.getRect(find.byKey(const ValueKey('window-close'))));
      expect(buttons.right, lessThan(width));
      for (final tab in ['right-tab-lyrics', 'home-profile-btn']) {
        final f = find.byKey(ValueKey(tab));
        if (f.evaluate().isEmpty) continue;
        expect(tester.getRect(f).overlaps(buttons), isFalse, reason: '$tab at $width');
      }
    }
    tester.view.physicalSize = const Size(1280, 820);
    await _pumpAnim(tester, 400);
    await tester.tap(find.byKey(const ValueKey('window-minimize')), kind: PointerDeviceKind.mouse);
    await tester.tap(find.byKey(const ValueKey('window-maximize')), kind: PointerDeviceKind.mouse);
    await tester.tap(find.byKey(const ValueKey('window-close')), kind: PointerDeviceKind.mouse);
    expect(window.log, ['min', 'max', 'close']);
    window.log.clear();

    const empty = Offset(640, 12);
    final drag = await tester.startGesture(empty, kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(40, 10));
    await drag.up();
    expect(window.log, ['drag']);
    window.log.clear();
    await tester.tapAt(empty, kind: PointerDeviceKind.mouse);
    await tester.tapAt(empty, kind: PointerDeviceKind.mouse);
    expect(window.log, ['max']);
    window.log.clear();
    // Below the top edge nothing moves the window.
    final lower = await tester.startGesture(const Offset(640, 400), kind: PointerDeviceKind.mouse);
    await lower.moveBy(const Offset(60, 0));
    await lower.up();
    expect(window.log, isEmpty);
    await _pumpAnim(tester, 400);
  });
}

class _Window extends ChangeNotifier implements WindowActions {
  final log = <String>[];
  @override
  bool get maximized => false;
  @override
  bool get focused => true;
  @override
  bool get roundCorners => true;
  @override
  void minimize() => log.add('min');
  @override
  void toggleMaximize() => log.add('max');
  @override
  void startDrag() => log.add('drag');
  @override
  void showMenu(Offset position) => log.add('menu');
  @override
  Future<void> close() async => log.add('close');
}
