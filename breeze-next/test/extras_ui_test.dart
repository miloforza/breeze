import 'dart:async';
import 'dart:io' show File;
import 'dart:typed_data';
import 'package:breeze_next/ui/state/cloud_actions.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/share_card.dart';
import 'package:breeze_next/ui/components/swipe_actions.dart';
import 'package:breeze_next/ui/i18n/i18n.dart' as i18n;
import 'package:dio/dio.dart' show CancelToken;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

class _Resolver implements SourceResolver {
  @override
  Future<AudioSource> resolve(Track track, Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async =>
      AudioSource(
        Uri.parse('https://audio.example/${track.id}'),
        mimeType: 'audio/webm; codecs="opus"',
        client: 'VISIONOS',
        bitrate: 160,
        sampleRate: 48000,
        channels: 2,
        itag: 251,
      );
}

const _lrc = '[00:00.00]Alpha line\n[00:08.00]Beta line\n[00:16.00]Gamma line';

typedef _Ui = ({BreezeUiController ui, Engine engine, ProviderContainer box});

Future<_Ui> _start(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  Lyrics? lyrics,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final engine = Engine(), db = BreezeDb(NativeDatabase.memory());
  final box = ProviderContainer(
    overrides: [
      engineProvider.overrideWithValue(engine),
      dbProvider.overrideWithValue(db),
      clientVersionProvider.overrideWithValue('1'),
      resolverProvider.overrideWithValue(_Resolver()),
    ],
  );
  final ui = BreezeUiController(
    box,
    initialLibrary: Library.fromJson({
      'version': 1,
      'playlists': [
        for (final n in ['One', 'Two'])
          {
            'id': 'pl-$n',
            'name': 'List $n',
            'tracks': [song(1).toJson()],
          },
      ],
      'knownTracks': [song(1).toJson(), song(2).toJson()],
    }),
    initialCatalog: [song(1), song(2)],
    initialLyrics: lyrics ?? Lyrics(_lrc),
  );
  box
      .read(queueProvider.notifier)
      .replace(Timeline([QueueEntry(song(1)), QueueEntry(song(2))]));
  addTearDown(() async {
    ui.dispose();
    box.dispose();
    await db.close();
  });
  await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
  await _settle(tester);
  return (ui: ui, engine: engine, box: box);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key).first);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(_key(key).first);
  await _settle(tester);
}

void main() {
  testWidgets('lyrics can be searched, and a hit jumps there', (tester) async {
    final a = await _start(tester);
    a.ui.setRightTab(RightPanelTab.lyrics);
    await _settle(tester);
    await _tap(tester, 'lyrics-search');
    await tester.enterText(_key('lyrics-search-field'), 'GAMMA');
    await _settle(tester);
    expect(_key('lyric-line-0'), findsNothing);
    await _tap(tester, 'lyric-line-2');
    expect(_key('lyrics-search-field'), findsNothing);
    expect(_key('lyric-line-0'), findsOneWidget);
  });

  testWidgets('a second voice sits on the right, with its backing line', (
    tester,
  ) async {
    final lines = parseLrc(
      '[00:00.00]v1: <00:00.00>Left <00:01.00>side<00:02.00>\n'
      '[bg: <00:01.00>behind<00:02.00>]\n'
      '[00:05.00]v2: <00:05.00>Right<00:06.00>',
    );
    final a = await _start(tester, lyrics: Lyrics('', lines: lines));
    a.ui.setRightTab(RightPanelTab.lyrics);
    await _settle(tester);
    expect(_key('lyric-backing-0'), findsOneWidget);
    final left = tester.getRect(find.textContaining('Left', findRichText: true).first);
    final right = tester.getRect(find.text('Right').first);
    expect(right.right, greaterThan(left.right));
  });

  testWidgets('the reading lights up word by word', (tester) async {
    final lines = parseLrc(
      '[00:00.00]<00:00.00>あお<00:05.00>そら<00:09.00>\n'
      '[00:10.00]<00:10.00>青<00:12.00>空<00:14.00>',
    );
    final a = await _start(tester, lyrics: Lyrics('', lines: lines));
    a.ui.onLyricExtras = (lyrics, {required translate, required romanize}) async => (
      translations: const <String>[],
      romanizations: ['ao sora', 'aozora'],
    );
    a.ui.setRomanizeLyrics(true);
    a.ui.setRightTab(RightPanelTab.lyrics);
    await _settle(tester);
    final text = tester.widget<RichText>(
      find
          .descendant(
            of: _key('lyric-reading-0'),
            matching: find.byType(RichText),
          )
          .first,
    );
    final pieces = <TextSpan>[];
    text.text.visitChildren((span) {
      if (span case TextSpan(text: final t?) when t.isNotEmpty) pieces.add(span);
      return true;
    });
    expect(pieces.map((p) => p.text), ['ao ', 'sora']);
    expect(pieces[0].style!.color, isNot(pieces[1].style!.color));
  });

  testWidgets('translation and romanization go under the lines', (tester) async {
    final a = await _start(tester, lyrics: Lyrics('[00:00.00]안녕\n[00:05.00]Hello'));
    a.ui.onLyricExtras = (lyrics, {required translate, required romanize}) async => (
      translations: translate ? ['Hi there', 'Hello'] : const <String>[],
      romanizations: romanize ? ['annyeong', 'Hello'] : const <String>[],
    );
    a.ui.setRightTab(RightPanelTab.lyrics);
    await _settle(tester);
    expect(find.text('Hi there'), findsNothing);
    await _tap(tester, 'lyrics-translate');
    await _tap(tester, 'lyrics-romanize');
    expect(find.text('Hi there'), findsOneWidget);
    expect(find.text('annyeong'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget, reason: 'the same is not repeated');
    a.ui.onLyricExtras = (_, {required translate, required romanize}) async =>
        throw StateError('offline');
    a.ui.setRomanizeLyrics(false);
    await _settle(tester);
    expect(_key('lyrics-extras-status'), findsOneWidget);
    expect(find.text('안녕'), findsOneWidget);
  });

  testWidgets('Now Playing shows the current line, unless switched off', (
    tester,
  ) async {
    final a = await _start(tester, size: const Size(390, 844));
    a.ui.openBigPlayer();
    await _settle(tester);
    expect(_key('lyric-peek'), findsOneWidget);
    expect(find.text('Alpha line'), findsOneWidget);
    a.ui.setLyricPeek(false);
    await _settle(tester);
    expect(_key('lyric-peek'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a lyric card takes one to four lines and becomes a PNG', (
    tester,
  ) async {
    final a = await _start(
      tester,
      size: const Size(390, 844),
      lyrics: Lyrics([for (var i = 0; i < 6; i++) '[00:0$i.00]Line $i'].join('\n')),
    );
    Uint8List? png;
    a.ui.onSaveImage = (name, bytes) async {
      png = bytes;
      return '/pictures/$name';
    };
    a.ui.openSheet(BreezeSheetType.lyricCard);
    await _settle(tester);
    Finder onCard(String text) =>
        find.descendant(of: find.byType(ShareCardFrame), matching: find.text(text));
    expect(onCard('Line 0'), findsOneWidget);
    for (var i = 1; i < 5; i++) {
      await _tap(tester, 'lyric-card-line-$i');
    }
    expect(onCard('Line 3'), findsOneWidget);
    expect(onCard('Line 4'), findsNothing, reason: 'four at most');
    await tester.ensureVisible(_key('card-save'));
    await tester.runAsync(() async {
      await tester.tap(_key('card-save'));
      for (var i = 0; i < 100 && png == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await _settle(tester);
    expect(png!.sublist(1, 4), 'PNG'.codeUnits);
    expect(ByteData.sublistView(png!, 16, 20).getUint32(0), 1080);
    expect(a.ui.toast, contains('/pictures/breeze-lyrics.png'));
  });

  testWidgets('the song menu blocks, and Settings unblocks', (tester) async {
    final a = await _start(tester);
    a.ui.openContextMenu(song(2));
    await _settle(tester);
    await _tap(tester, 'ctx-block-artist');
    expect(a.ui.blocks.artists.single.name, 'Artist 2');
    expect(_key('toast-action'), findsOneWidget);
    a.ui
      ..openSettings.addAll(['playback', 'downloads', 'connections'])
      ..setRoute(BreezeRoute.settings);
    await _settle(tester);
    await tester.scrollUntilVisible(
      _key('settings-blocked'),
      300,
      scrollable: find
          .descendant(of: _key('settings-scroll'), matching: find.byType(Scrollable))
          .first,
    );
    await _tap(tester, 'settings-blocked');
    await _tap(tester, 'unblock-Artist 2');
    expect(a.ui.blocks.isEmpty, isTrue);
  });

  testWidgets('settings are saved and read again', (tester) async {
    final a = await _start(tester);
    a.ui
      ..setBlockAi(true)
      ..setSkipMore(true)
      ..setLyricPeek(false)
      ..setDownloadFolder('/music', older: ['/old'])
      ..setDiscordPresence(true)
      ..createFolder('Gym', playlist: 'pl-One');
    final saved = a.ui.settingsJson;
    a.ui
      ..applySettings(const {})
      ..applySettings(saved);
    expect((a.ui.blockAi, a.ui.skipMore, a.ui.lyricPeek), (true, true, false));
    expect((a.ui.downloadFolder, a.ui.discordPresence), ('/music', true));
    expect(a.ui.folders.of('pl-One')?.name, 'Gym');
    expect(jsonOf(a.ui.library), isNot(contains('Gym')), reason: 'Cloud Sync unchanged');
  });

  testWidgets('desktop-only settings stay off phones', (tester) async {
    final a = await _start(tester, size: const Size(390, 5000));
    a.ui
      ..openSettings.addAll(['playback', 'downloads', 'connections'])
      ..setRoute(BreezeRoute.settings);
    await _settle(tester);
    expect(_key('settings-discord'), findsNothing);
    expect(_key('settings-folder-choose'), findsNothing);
    expect(_key('settings-skip'), findsOneWidget);
    a.ui
      ..onDiscordChanged = (() {})
      ..onChooseDownloadFolder = (() async {})
      ..activeDownloadFolder = '/home/x/Music'
      ..setDiscordPresence(true);
    await _settle(tester);
    expect(find.text('/home/x/Music'), findsOneWidget);
    expect(_key('settings-folder-reset'), findsNothing, reason: 'is the default');
    expect(find.byType(TextFormField), findsNothing, reason: 'Breeze has its own Discord ID');
    // The Options of the Downloads page have it too.
    a.ui
      ..setRoute(BreezeRoute.home)
      ..openSheet(BreezeSheetType.downloadOptions);
    await _settle(tester);
    expect(find.text('/home/x/Music'), findsOneWidget);
    expect(_key('settings-folder-choose'), findsOneWidget);
  });

  group('swipes', () {
    Future<void> swipe(WidgetTester tester, double dx, PointerDeviceKind kind) async {
      final row = find.byType(SwipeActions).first;
      final g = await tester.startGesture(tester.getCenter(row), kind: kind);
      for (var i = 0; i < 10; i++) {
        await g.moveBy(Offset(dx / 10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await _settle(tester);
    }

    testWidgets('right plays next or queues, left likes', (tester) async {
      final a = await _start(tester, size: const Size(390, 844));
      a.ui
        ..setRoute(BreezeRoute.library)
        ..setLibrarySubView(LibrarySubView.songs);
      await _settle(tester);
      int queued() => a.ui.timeline.entries.length;
      final before = queued();
      await swipe(tester, 40, PointerDeviceKind.touch);
      expect(queued(), before, reason: 'too short');
      await swipe(tester, 130, PointerDeviceKind.touch);
      expect(queued(), before + 1);
      expect(a.ui.toast, 'Playing next');
      await swipe(tester, 320, PointerDeviceKind.touch);
      expect(a.ui.toast, 'Added to queue');
      final first = tester.widget<SwipeActions>(find.byType(SwipeActions).first).track;
      await swipe(tester, -130, PointerDeviceKind.touch);
      expect(a.ui.reactionFor(first.id), Reaction.like);
    });

    testWidgets('a mouse does not swipe', (tester) async {
      final a = await _start(tester);
      a.ui
        ..setRoute(BreezeRoute.library)
        ..setLibrarySubView(LibrarySubView.songs);
      await _settle(tester);
      final before = a.ui.timeline.entries.length;
      await swipe(tester, 200, PointerDeviceKind.mouse);
      expect(a.ui.timeline.entries.length, before);
    });
  });

  testWidgets('playlists go into folders in Library and sidebar', (tester) async {
    final a = await _start(tester);
    a.ui
      ..setRoute(BreezeRoute.library)
      ..setLibrarySubView(LibrarySubView.playlists);
    await _settle(tester);
    await _tap(tester, 'playlist-folder-pl-One');
    await tester.enterText(_key('folder-name'), 'Gym');
    await _tap(tester, 'folder-save');
    final id = a.ui.folders.folders.single.id;
    expect(a.ui.folders.of('pl-One')?.id, id);
    expect(_key('sidebar-folder-$id'), findsOneWidget);
    expect(find.text('List One'), findsNWidgets(2));
    await _tap(tester, 'folder-$id');
    expect(find.text('List One'), findsNothing, reason: 'folded in both places');
    await _tap(tester, 'folder-edit-$id');
    await _tap(tester, 'folder-remove');
    expect(find.text('List One'), findsNWidgets(2));
  });

  testWidgets('playlists are made with + and deleted by right-clicking', (
    tester,
  ) async {
    final a = await _start(tester);
    Future<void> rightClick(Finder what) async {
      await tester.tap(what, buttons: kSecondaryButton);
      await _settle(tester);
    }

    await _tap(tester, 'sidebar-new-playlist');
    await tester.enterText(_key('new-playlist-name'), 'Road trip');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _settle(tester);
    final made = a.ui.library.playlists.firstWhere((p) => p.name == 'Road trip');
    expect(made.tracks, isEmpty);

    // Deleting another playlist leaves the open one alone.
    final other = a.ui.library.playlists.firstWhere((p) => p.id != made.id);
    a.ui.openPlaylist(made.id);
    await _settle(tester);
    final sidebar = _key('sidebar-playlists');
    Finder row(String name) =>
        find.descendant(of: sidebar, matching: find.text(name));
    await rightClick(row(other.name));
    await _tap(tester, 'playlist-menu-delete');
    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(row(other.name), findsOneWidget, reason: 'asks first');
    await rightClick(row(other.name));
    await _tap(tester, 'playlist-menu-delete');
    await _tap(tester, 'playlist-confirm-delete');
    expect(row(other.name), findsNothing);
    expect(a.ui.librarySubView, LibrarySubView.playlist);

    // The same menu in Library, which also files playlists.
    a.ui.setLibrarySubView(LibrarySubView.playlists);
    await _settle(tester);
    await rightClick(_key('playlist-row-${made.id}'));
    await _tap(tester, 'playlist-menu-move');
    expect(_key('folder-name'), findsOneWidget);
    a.ui.closeSheet();
    await _settle(tester);
    await rightClick(_key('playlist-row-${made.id}'));
    await _tap(tester, 'playlist-menu-delete');
    await _tap(tester, 'playlist-confirm-delete');
    expect(a.ui.library.playlists.where((p) => p.id == made.id), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stats name the codec, rate, source and other versions', (
    tester,
  ) async {
    final a = await _start(tester);
    a.ui.onAudioStats = () async =>
        const AudioStats(filter: 'equalizer', output: 'pipewire', sampleRate: 48000);
    a.ui.onFindVersions = (_) async => [song(7)];
    await a.ui.playTrack(song(1));
    a.engine.signals.add(AudioEvent(a.engine.generation, Signal.ready));
    a.ui.openContextMenu(song(1));
    await _settle(tester);
    await _tap(tester, 'ctx-stats');
    for (final fact in [
      'Opus · WEBM',
      '160 kbps',
      '48 kHz',
      'Stereo',
      'InnerTube VISIONOS',
      'equalizer',
      'pipewire',
      'Gapless',
    ]) {
      expect(find.text(fact), findsOneWidget, reason: fact);
    }
    await _tap(tester, 'version-${song(7).id}');
    expect(a.ui.localTrack?.id, song(7).id);
    a.ui.player.dispose().ignore();
  });

  for (final size in const [Size(390, 844), Size(1440, 900)]) {
    testWidgets('credits, chapters and links at ${size.width.round()} wide', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add('${(call.arguments as Map)['text']}');
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final a = await _start(tester, size: size);
      var asked = 0;
      a.ui.onFindCredits = (_) async {
        asked++;
        return const Credits(
          writers: ['Ana Lima'],
          producers: ['Bo Berg'],
          label: 'Example Records',
          released: '2021-03-05',
        );
      };
      await a.ui.playTrack(song(1));
      a.engine.signals.add(AudioEvent(a.engine.generation, Signal.ready));
      a.engine.signals.add(
        AudioEvent(
          a.engine.generation,
          Signal.duration,
          const Duration(seconds: 180),
        ),
      );
      a.ui.openBigPlayer();
      await _settle(tester);
      expect(_key('chapter-line'), findsNothing);
      expect(_key('chapter-marks'), findsNothing);
      a.ui.shareTrack();
      await _settle(tester);
      expect(copied, [shareUrlFor(song(1))]);

      a.ui.setChapters(const [
        Chapter(Duration.zero, 'Opening'),
        Chapter(Duration(seconds: 60), 'Middle'),
        Chapter(Duration(seconds: 120), 'Closing'),
      ]);
      await _settle(tester);
      expect(_key('chapter-marks'), findsWidgets);
      expect(find.text('Opening'), findsOneWidget);
      await _tap(tester, 'chapter-line');
      expect(a.ui.activeSheet, BreezeSheetType.chapters);
      await _tap(tester, 'chapter-1');
      expect(a.engine.log, contains('seek 60'));
      a.ui.closeSheet();
      await _settle(tester);
      expect(find.text('Middle'), findsOneWidget, reason: 'it follows');

      expect(asked, 0, reason: 'credits are asked for only when opened');
      a.ui.openSheet(BreezeSheetType.stats, track: song(1));
      await _settle(tester);
      expect(asked, 1);
      for (final text in ['Ana Lima', 'Bo Berg', 'Example Records']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(tester.takeException(), isNull);
      a.ui.closeSheet();
      await tester.pump(const Duration(seconds: 6));
      a.ui.player.dispose().ignore();
    });
  }

  testWidgets('a moving cover fades in, pauses with the song and goes away', (
    tester,
  ) async {
    final a = await _start(tester);
    late ValueListenable<bool> moves;
    var asked = 0;
    late VoidCallback ready;
    a.ui
      ..movingCoverView = (file, {required playing, required onReady}) {
        moves = playing;
        ready = onReady;
        return const SizedBox.expand(key: ValueKey('clip'));
      }
      ..onFindMovingCover = (_) async {
        asked++;
        return File('/nowhere/1.mp4');
      };
    await a.ui.playTrack(song(1));
    a.engine.signals.add(AudioEvent(a.engine.generation, Signal.ready));
    await _settle(tester);
    expect(asked, 0, reason: 'nothing is asked with the big player closed');
    a.ui.openBigPlayer();
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(asked, 1);
    expect(_key('clip'), findsOneWidget);
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find
              .ancestor(of: _key('clip'), matching: find.byType(AnimatedOpacity))
              .first,
        )
        .opacity;
    expect(opacity(), 0, reason: 'the still cover until there is a picture');
    ready();
    await _settle(tester);
    expect(opacity(), 1);
    expect(moves.value, isTrue);
    await a.ui.togglePlayPause();
    await _settle(tester);
    expect(moves.value, isFalse);
    await a.ui.togglePlayPause();
    a.engine.signals.add(AudioEvent(a.engine.generation, Signal.ready));
    await _settle(tester);
    expect(moves.value, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(moves.value, isFalse, reason: 'the window cannot be seen');
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(moves.value, isTrue);
    a.ui.setMovingCovers(false);
    await _settle(tester);
    expect(_key('clip'), findsNothing);
    // One that is here already comes without the wait.
    a.ui.movingCoverKept = (_) => File('/nowhere/1.mp4');
    a.ui.setMovingCovers(true);
    await tester.pump();
    await tester.pump();
    expect(_key('clip'), findsOneWidget);
    expect(asked, 1);
    a.ui.setMovingCovers(false);
    await _settle(tester);
    a.ui.setMovingCovers(true);
    a.ui.isTv = true;
    expect(a.ui.movingCovers, isTrue, reason: 'chosen by hand');
    await a.ui.player.clear();
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the side player has a moving cover only when chosen', (
    tester,
  ) async {
    final a = await _start(tester);
    a.ui
      ..sideCoverPossible = true
      ..movingCoverKept = ((_) => File('/nowhere/1.mp4'))
      ..onFindMovingCover = ((_) async => File('/nowhere/1.mp4'))
      ..movingCoverView = (file, {required playing, required onReady}) =>
          const SizedBox.expand(key: ValueKey('clip'));
    await a.ui.playTrack(song(1));
    a.engine.signals.add(AudioEvent(a.engine.generation, Signal.ready));
    await _settle(tester);
    expect(a.ui.sideCover, isFalse);
    expect(_key('clip'), findsNothing);

    // It has its own switch, whatever the big player does.
    a.ui
      ..setMovingCovers(false)
      ..setSideCover(true);
    await _settle(tester);
    final inPanel = find.descendant(
      of: _key('wide-right-panel'),
      matching: _key('clip'),
    );
    expect(inPanel, findsOneWidget);
    a.ui.openBigPlayer();
    await _settle(tester);
    expect(_key('clip'), findsNothing, reason: 'nothing moves behind it');
    a.ui.closeBigPlayer();
    await _settle(tester);
    expect(inPanel, findsOneWidget);
    a.ui.setRightTab(RightPanelTab.queue);
    await _settle(tester);
    expect(_key('clip'), findsNothing);
    a.ui.setRightTab(RightPanelTab.player);
    a.ui.sideCoverPossible = false;
    a.ui.setMovingCovers(true);
    await _settle(tester);
    expect(_key('clip'), findsNothing, reason: 'only on a computer');
    await a.ui.player.clear();
    await tester.pump(const Duration(seconds: 6));
  });

  test('moving covers wait to be turned on on a TV', () {
    final box = ProviderContainer();
    addTearDown(box.dispose);
    final ui = BreezeUiController(box);
    addTearDown(ui.dispose);
    expect(ui.movingCovers, isTrue);
    ui.isTv = true;
    expect(ui.movingCovers, isFalse);
  });

  testWidgets('ListenBrainz connects from Settings and disconnects', (
    tester,
  ) async {
    final a = await _start(tester);
    final vault = Vault();
    var known = false;
    a.ui.scrobbler = Scrobbler(
      stub((_) => (200, {'valid': known, 'user_name': 'listener'})),
      vault: vault,
      load: () async => null,
      save: (_) async {},
    )..onChanged = a.ui.scrobbleChanged;
    a.ui
      ..openSettings.addAll(['playback', 'downloads', 'connections'])
      ..setRoute(BreezeRoute.settings);
    await _settle(tester);
    await tester.scrollUntilVisible(
      _key('settings-listenbrainz'),
      300,
      scrollable: find
          .descendant(
            of: _key('settings-scroll'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await _tap(tester, 'settings-listenbrainz');
    expect(a.ui.activeSheet, BreezeSheetType.scrobble);
    await tester.enterText(_key('scrobble-first'), 'made-up-token-0000');
    await _tap(tester, 'scrobble-connect');
    expect(_key('scrobble-problem'), findsOneWidget);
    known = true;
    await _tap(tester, 'scrobble-connect');
    expect(a.ui.activeSheet, isNull);
    expect(a.ui.scrobbler!.enabled(ScrobbleService.listenbrainz), isTrue);
    expect(find.text('Connected as listener'), findsOneWidget);
    await _tap(tester, 'settings-listenbrainz-disconnect');
    expect(a.ui.scrobbler!.connected(ScrobbleService.listenbrainz), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Smart Downloads are off, and offer room once on', (
    tester,
  ) async {
    final a = await _start(tester);
    var told = 0;
    a.ui
      ..onSmartChanged = (() => told++)
      ..openSettings.add('downloads')
      ..setRoute(BreezeRoute.settings);
    await _settle(tester);
    await tester.scrollUntilVisible(
      _key('settings-smart'),
      300,
      scrollable: find
          .descendant(
            of: _key('settings-scroll'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(_key('settings-smart-cap'), findsNothing);
    await _tap(tester, 'settings-smart');
    expect(a.ui.smartDownloads, isTrue);
    expect(told, 1);
    await _tap(tester, 'settings-smart-cap');
    await _tap(tester, 'smart-cap-2 GB');
    expect(a.ui.smartCap, 2 << 30);
    expect(a.ui.settingsJson['smartCap'], 2 << 30);
  });

  group('Replay', () {
    for (final size in const [Size(390, 844), Size(1440, 900)]) {
      testWidgets('screen and story at ${size.width.round()} wide', (tester) async {
        final a = await _start(tester, size: size);
        a.ui
          ..setRoute(BreezeRoute.library)
          ..setLibrarySubView(LibrarySubView.overview);
        await _settle(tester);
        await _tap(tester, 'library-open-replay');
        expect(_key('replay-empty'), findsOneWidget);
        for (var i = 1; i < 8; i++) {
          a.ui.replayLog.add(song(i), DateTime.now(), seconds: 900.0 * i, started: true);
        }
        a.ui.saveExtras();
        await _settle(tester);
        expect(
          tester.widget<Text>(_key('replay-total')).data,
          '7 h 0 min',
        );
        await _tap(tester, 'replay-open-story');
        expect(_key('story-time'), findsOneWidget);
        await tester.tapAt(tester.getCenter(find.byType(PageView)) + const Offset(80, 0));
        await _settle(tester);
        expect(_key('story-song'), findsOneWidget);
        expect(tester.takeException(), isNull);
        a.ui.handleBack();
        await _settle(tester);
        expect(_key('replay-scroll'), findsOneWidget, reason: 'back to the numbers');
        a.ui.handleBack();
        await _settle(tester);
        expect(a.ui.route, BreezeRoute.library);
      });
    }

    testWidgets('Release Radar has a page and a Home shelf', (tester) async {
      final a = await _start(tester);
      var forced = 0;
      a.ui.onFindReleases = ({bool force = false}) async {
        if (force) forced++;
        return const [
          CatalogEntity('MPREb_1', 'Brand New', subtitle: 'Ana', kind: EntityKind.album),
        ];
      };
      a.ui.setRoute(BreezeRoute.releases);
      await _settle(tester);
      expect(find.text('Brand New'), findsWidgets);
      await _tap(tester, 'releases-refresh');
      expect(forced, 1);
      a.ui.setRoute(BreezeRoute.home);
      await _settle(tester);
      expect(_key('home-releases'), findsOneWidget);
    });

    for (final size in const [Size(360, 720), Size(1440, 900)]) {
      testWidgets('an artist is followed at ${size.width.round()} wide', (tester) async {
        final a = await _start(tester, size: size);
        a.ui.setLanguage('pt-BR');
        addTearDown(() => i18n.setLanguage('en'));
        final asked = <List<String>>[];
        a.ui.onFindReleases = ({bool force = false}) async {
          asked.add([for (final x in a.ui.library.followedArtists) x.name]);
          return const [];
        };
        void open(String id, {List<Track> songs = const []}) {
          final artist = CatalogEntity(id, 'Ana', kind: EntityKind.artist);
          a.ui
            ..openEntity(artist)
            ..showDetail(artist, ArtistPage(id: id, name: 'Ana', topSongs: songs));
        }

        open('UC1', songs: [song(1)]);
        await _settle(tester);
        expect(find.text('Seguir'), findsOneWidget);
        await _tap(tester, 'detail-follow');
        expect(find.text('Seguindo'), findsOneWidget);
        expect(a.ui.library.follows('UC1'), isTrue);
        await _tap(tester, 'detail-follow');
        expect(find.text('Seguir'), findsOneWidget);
        expect(a.ui.library.follows('UC1'), isFalse);
        expect(asked, [['Ana'], <String>[]], reason: 'the radar looks at once');

        // Nothing to play is no reason not to follow.
        open('UC2');
        await _settle(tester);
        expect(_key('detail-play'), findsNothing);
        expect(_key('detail-follow'), findsOneWidget);
        // Not an artist's own page.
        open('FEmusic_1', songs: [song(1)]);
        await _settle(tester);
        expect(_key('detail-play'), findsOneWidget);
        expect(_key('detail-follow'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('someone followed while the radar looks is not missed', (tester) async {
      final a = await _start(tester);
      final waits = <Completer<List<CatalogEntity>>>[];
      a.ui.onFindReleases = ({bool force = false}) {
        waits.add(Completer());
        return waits.last.future;
      };
      a.ui
        ..refreshReleases().ignore()
        ..toggleFollow('UC1', 'Ana');
      expect(waits, hasLength(1));
      waits[0].complete(const []);
      await _settle(tester);
      expect(waits, hasLength(2));
      waits[1].complete(const []);
      await _settle(tester);
      expect(waits, hasLength(2));
      expect(a.ui.releasesLoading, isFalse);
    });
  });

  testWidgets('a computer saves new backup codes as a file', (tester) async {
    final a = await _start(tester);
    final saved = <String>[];
    a.ui
      ..cloud = _Devices()
      ..setCloudUser({'displayName': 'Mar'})
      ..onSaveImage = ((name, bytes) async {
        saved.add(String.fromCharCodes(bytes));
        return '/home/mar/$name';
      })
      ..openSheet(BreezeSheetType.account);
    await _settle(tester);
    await _tap(tester, 'cloud-backup-codes');
    await tester.enterText(_key('backup-password'), 'secret');
    await _tap(tester, 'backup-regenerate');
    expect(_key('backup-once'), findsOneWidget);
    await _tap(tester, 'backup-file');
    expect(saved.single, contains('CODE-1'));
    expect(find.textContaining('/home/mar/breeze-backup-codes.txt'), findsOneWidget);
    await _tap(tester, 'backup-done');
    expect(tester.takeException(), isNull);
  });

  testWidgets('everything fits in Portuguese on a phone', (tester) async {
    final a = await _start(tester, size: const Size(360, 720));
    a.ui.setLanguage('pt-BR');
    addTearDown(() => i18n.setLanguage('en'));
    a.ui.replayLog.add(song(1), DateTime.now(), seconds: 900, started: true);
    a.ui
      ..cloud = _Devices()
      ..setCloudUser({'displayName': 'Mar', 'email': 'mar@example.com'})
      ..openSettings.addAll([
        for (final part in [
          'language', 'appearance', 'playback', 'lyrics', 'suggestions', //
          'downloads', 'connections', 'categories', 'backup', 'about',
        ])
          part,
      ]);
    for (final route in [BreezeRoute.replay, BreezeRoute.releases, BreezeRoute.settings]) {
      a.ui.setRoute(route);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: route.name);
    }
    for (final sheet in [
      BreezeSheetType.lyricCard,
      BreezeSheetType.stats,
      BreezeSheetType.blocked,
      BreezeSheetType.folder,
      BreezeSheetType.newPlaylist,
      BreezeSheetType.account,
    ]) {
      a.ui.openSheet(sheet);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: sheet.name);
      a.ui.closeSheet();
      await _settle(tester);
    }
  });
}

class _Devices implements BreezeCloudActions {
  @override
  Future<Json> backupCodes() async => {'available': true, 'unused': 8};
  @override
  Future<bool> keepBackupCodes(List<String> codes) async => false;
  @override
  Future<List<String>> regenerateBackupCodes(String password) async => [
    'CODE-1',
    'CODE-2',
  ];

  @override
  Future<List<Json>> devices() async => [
    {
      'id': 'device-0001',
      'deviceName': 'A computer with quite a long name in the living room',
      'platform': 'linux',
      'current': true,
    },
    {'id': 'device-0002', 'deviceName': 'Phone', 'online': true},
  ];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

String jsonOf(Library library) => '${library.toJson()}';
