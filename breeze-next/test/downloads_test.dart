import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/downloads.dart';
import 'package:breeze_next/ui/screens/library_screen.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

class _Links implements SourceResolver {
  var calls = 0;
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async {
    calls++;
    return AudioSource(
      Uri.parse('https://audio.example/${track.id}'),
      cacheKey: '${track.id}:251',
      loudness: 6.12,
    );
  }
}

class _Server implements HttpClientAdapter {
  final file = Uint8List(2500)..setAll(0, [0x1a, 0x45, 0xdf, 0xa3]);
  int failures = 0, served = 0;

  /// When set, the next range waits here so a test can act mid-transfer.
  Completer<void>? hold;
  final waiting = StreamController<void>.broadcast();

  /// Pictures by address; every other one is missing.
  final pictures = <String, Uint8List>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    if (o.uri.host != 'audio.example') {
      final picture = pictures['${o.uri}'];
      return ResponseBody.fromBytes(picture ?? [], picture == null ? 404 : 200);
    }
    final h = hold;
    if (h != null) {
      waiting.add(null);
      await Future.any([h.future, ?cancel]);
    }
    if (failures > 0) {
      failures--;
      throw const SocketException('dropped');
    }
    served++;
    final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch('${o.headers['Range']}')!;
    final start = int.parse(m[1]!);
    final end = int.parse(m[2]!).clamp(0, file.length - 1);
    return ResponseBody.fromBytes(
      file.sublist(start, end + 1),
      206,
      headers: {
        'content-range': ['bytes $start-$end/${file.length}'],
        'content-type': ['audio/webm'],
        'etag': ['"v1"'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The real download manager and controller, wired as the app wires them.
class _Rig {
  final Directory dir;
  final db = BreezeDb(NativeDatabase.memory());
  final server = _Server();
  final links = _Links();
  late final files = LocalOfflineFiles(dir);
  var block = DownloadBlock.none;
  late final ProviderContainer container;
  late final BreezeUiController ui;
  late final DownloadManager manager;

  _Rig(this.dir) {
    container = ProviderContainer(
      overrides: [
        engineProvider.overrideWithValue(Engine()),
        resolverProvider.overrideWithValue(links),
        dbProvider.overrideWithValue(db),
      ],
    );
    ui = BreezeUiController(container);
    manager = _manager();
    ui
      ..onDownloadTrack = manager.enqueue
      ..onPauseDownload = manager.pause
      ..onRemoveDownload = manager.remove;
  }

  DownloadManager _manager() => DownloadManager(
    db: db,
    http: Dio()..httpClientAdapter = server,
    network: links,
    files: files,
    quality: () => Quality.high,
    gate: () async => block,
    chunkBytes: 1000,
    maxAttempts: 3,
    backoff: (_) => Duration.zero,
    onState: (entry, {progress, problem = '', removed = false}) =>
        ui.setDownload(
          entry,
          progress: progress,
          problem: problem,
          removed: removed,
        ),
  );

  /// Waits until the queue has stayed idle for a while.
  Future<void> settle() async {
    var idle = 0;
    // A busy build machine can stand still for seconds.
    final waited = Stopwatch()..start();
    while (idle < 12 && waited.elapsed < const Duration(seconds: 25)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final working = manager.busy && block == DownloadBlock.none;
      idle = working ? 0 : idle + 1;
    }
    expect(idle, 12, reason: 'the download queue never became idle');
  }

  Future<void> close() async {
    await manager.dispose();
    ui.dispose();
    container.dispose();
    await db.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}

Track _track(int n) => song(n);

/// A picture one pixel wide and [height] pixels high (BMP).
Uint8List _picture(int height) {
  final b = ByteData(54 + height * 4)
    ..setUint16(0, 0x424d)
    ..setUint32(2, 54 + height * 4, Endian.little)
    ..setUint32(10, 54, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, 1, Endian.little)
    ..setInt32(22, height, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 24, Endian.little);
  return b.buffer.asUint8List();
}

void main() {
  test('downloads keep a sharp cover, also those saved before', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final r = _Rig(await Directory.systemTemp.createTemp('breeze-covers'));
    addTearDown(r.close);
    Track video(int n) => Track.fromJson({
      ...song(n).toJson(),
      'thumbnail':
          'https://i.ytimg.com/vi/${song(n).id}/hqdefault.jpg?sqp=small',
    });
    final small = _picture(94), sharp = _picture(720);
    for (final n in [1, 2, 3]) {
      r.server.pictures[video(n).thumbnail] = small;
    }
    String sharpOf(int n) => 'https://i.ytimg.com/vi/${song(n).id}/hq720.jpg';
    r.server.pictures[sharpOf(1)] = sharp;
    int saved(int n) => r.files.artworkFor(song(n).id).lengthSync();

    r.manager.enqueue(video(1));
    r.manager.enqueue(video(2));
    await r.settle();
    // Covers follow after their songs, without the queue waiting for them.
    for (var i = 0; i < 400; i++) {
      if ([1, 2].every((n) => r.files.artworkFor(song(n).id).existsSync())) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(saved(1), sharp.length);
    expect(saved(2), small.length, reason: 'an old video has no other cover');
    expect(r.ui.downloads.map((d) => d.bytes), everyElement(2500));

    // Saved small by an earlier version, and brought over without a cover.
    r.server.pictures[sharpOf(2)] = sharp;
    r.files.artworkFor(song(1).id).deleteSync();
    await r.manager.repairArtwork();
    expect(saved(1), sharp.length);
    expect(saved(2), sharp.length);
  });

  late _Rig r;
  setUp(() async {
    r = _Rig(await Directory.systemTemp.createTemp('breeze-dl'));
  });
  tearDown(() => r.close());

  test('liking downloads the song; removing it keeps the like', () async {
    r.ui.setLikeToDownload(true);
    r.ui.toggleLike(_track(1));
    await r.settle();
    expect(r.ui.offlineTracks.single.id, _track(1).id);
    expect(await r.files.fileFor(_track(1).id).exists(), isTrue);

    r.ui.removeDownload(_track(1));
    await r.settle();
    expect(r.ui.offlineTracks, isEmpty);
    expect(await r.files.fileFor(_track(1).id).exists(), isFalse);
    expect(await r.db.download(_track(1).id), isNull);
    expect(r.ui.likedTracks.single.id, _track(1).id);

    // Still gone after a restart: a like never downloads by itself again.
    expect(await r.manager.restore(), isEmpty);
  });

  test('liking does not download when the setting is off', () async {
    r.ui.setLikeToDownload(false);
    r.ui.toggleLike(_track(1));
    await r.settle();
    expect(r.links.calls, 0);
    expect(r.ui.downloads, isEmpty);
  });

  test('unliking preserves the downloaded file', () async {
    r.ui.setLikeToDownload(true);
    r.ui.toggleLike(_track(1));
    await r.settle();
    r.ui.toggleLike(_track(1));
    await r.settle();
    expect(r.ui.likedTracks, isEmpty);
    expect(r.ui.offlineTracks, hasLength(1));
    expect(await r.files.fileFor(_track(1).id).exists(), isTrue);
  });

  test('many downloads are removed together, liked or not', () async {
    for (var n = 1; n <= 4; n++) {
      if (n.isEven) r.ui.toggleLike(_track(n));
      r.ui.toggleDownload(_track(n));
    }
    await r.settle();
    expect(r.ui.offlineTracks, hasLength(4));
    r.ui.removeDownloads([_track(1), _track(2), _track(4)]);
    await r.settle();
    expect(r.ui.offlineTracks.single.id, _track(3).id);
    expect(await r.db.downloads(), hasLength(1));
    expect(r.ui.likedTracks, hasLength(2));
  });

  test('playing a song never adds it to Available offline', () async {
    await r.ui.playTrack(_track(1));
    await r.settle();
    expect(r.ui.downloads, isEmpty);
    expect(await r.db.downloads(), isEmpty);
  });

  group('Smart Downloads', () {
    Library library({int liked = 0, Map<int, (int, int)> plays = const {}}) {
      var l = Library.empty();
      for (var i = 0; i < 40; i++) {
        l = l.recordPlay(song(i));
      }
      for (var i = 0; i < liked; i++) {
        l = l.react(song(i), Reaction.like);
      }
      for (final MapEntry(key: i, value: (count, at)) in plays.entries) {
        for (var n = 0; n < count; n++) {
          l = l.recordListening(song(i), seconds: 100, started: true, now: at);
        }
      }
      return l;
    }

    Download smart(int i, int mb) => Download(
      song(i),
      DownloadStatus.complete,
      bytes: mb << 20,
      saved: false,
    );

    test('likes and favourites, never more than there is room for', () {
      final l = library(liked: 2, plays: {5: (4, 100), 6: (2, 100)});
      final plan = planSmartDownloads(
        library: l,
        downloads: const [],
        cap: 500 << 20,
      );
      expect(plan.add.map((t) => t.id).toSet(), {
        song(0).id, song(1).id, song(5).id, //
      });
      // About 3.6 MB each, so only two fit.
      final tight = planSmartDownloads(
        library: l,
        downloads: const [],
        cap: 8 << 20,
      );
      expect(tight.add, hasLength(2));
      expect(
        planSmartDownloads(
          library: l,
          downloads: const [],
          cap: 500 << 20,
          skip: {song(5).id},
        ).add.map((t) => t.id),
        isNot(contains(song(5).id)),
      );
    });

    test('lets go of the longest unheard first, never of own downloads', () {
      final l = library(
        liked: 1,
        plays: {10: (1, 100), 11: (1, 300), 12: (1, 200), 13: (1, 50)},
      );
      final plan = planSmartDownloads(
        library: l,
        cap: 10 << 20,
        downloads: [
          Download(song(13), DownloadStatus.complete, bytes: 900 << 20),
          smart(10, 4),
          smart(11, 4),
          smart(12, 4),
          smart(0, 4),
        ],
      );
      expect(plan.evict.map((t) => t.id), [song(10).id, song(12).id]);
      expect(plan.add, isEmpty);
      final playing = planSmartDownloads(
        library: l,
        cap: 10 << 20,
        keep: {song(10).id},
        downloads: [smart(10, 6), smart(11, 6)],
      );
      expect(playing.evict.map((t) => t.id), [song(11).id]);
    });

    test('what was let go is not fetched again at once', () {
      final l = library(liked: 5);
      var have = <Download>[];
      for (var round = 0; round < 6; round++) {
        final plan = planSmartDownloads(
          library: l,
          downloads: have,
          cap: 13 << 20,
        );
        if (round > 1) expect([...plan.add, ...plan.evict], isEmpty);
        final gone = {for (final t in plan.evict) t.id};
        have = [
          for (final d in have)
            if (!gone.contains(d.track.id)) d,
          for (final t in plan.add)
            Download(t, DownloadStatus.complete, bytes: 3 << 20, saved: false),
        ];
      }
      expect(have.fold(0, (s, d) => s + d.bytes), lessThanOrEqualTo(13 << 20));
    });

    test(
      'the manager only lets go of its own; keeping makes it yours',
      () async {
        await r.manager.enqueueSmart(song(1));
        r.ui.toggleDownload(song(2));
        await r.settle();
        expect(r.ui.isSmartDownload(song(1).id), isTrue);
        expect(r.ui.isSmartDownload(song(2).id), isFalse);
        expect(r.ui.savedTracks.map((t) => t.id), isNot(contains(song(1).id)));

        await r.manager.evict(song(2));
        expect(r.ui.isDownloaded(song(2).id), isTrue);
        await r.manager.enqueueSmart(song(2));
        expect((await r.db.download(song(2).id))!.saved, isTrue);

        r.ui.toggleDownload(song(1));
        await r.settle();
        expect(r.ui.isSmartDownload(song(1).id), isFalse, reason: 'kept');
        await r.manager.evict(song(1));
        expect(r.ui.isDownloaded(song(1).id), isTrue);

        await r.manager.enqueueSmart(song(3));
        await r.settle();
        await r.manager.evict(song(3));
        expect(r.files.fileFor(song(3).id).existsSync(), isFalse);
        expect(r.ui.isDownloaded(song(3).id), isFalse);
      },
    );

    test('after a restart it still knows whose is whose', () async {
      await r.manager.enqueueSmart(song(1));
      await r.settle();
      final again = r._manager();
      await again.restore(start: false);
      await again.evict(song(1));
      expect(await r.db.download(song(1).id), isNull);
      await again.dispose();
    });

    test('off unless asked for; removed by hand stays removed', () async {
      expect(r.ui.smartDownloads, isFalse);
      await r.manager.enqueueSmart(song(1));
      await r.settle();
      r.ui.removeDownload(song(1));
      expect(r.ui.smartRemoved, [song(1).id]);
      await r.settle();
    });
  });

  test('pause keeps the bytes and resume continues from them', () async {
    r.server.hold = Completer<void>();
    final started = r.server.waiting.stream.first;
    r.ui.toggleDownload(_track(1));
    await started;
    r.server.hold!.complete();
    r.server.hold = null;
    r.ui.pauseDownload(_track(1));
    await r.settle();
    expect(r.ui.downloadOf(_track(1).id)!.status, DownloadStatus.paused);
    expect(r.manager.busy, isFalse);
    r.ui.resumeDownload(_track(1));
    await r.settle();
    expect(r.ui.downloadOf(_track(1).id)!.status, DownloadStatus.complete);
    expect(await r.files.fileFor(_track(1).id).readAsBytes(), r.server.file);
  });

  test('a broken connection is retried, then reported and retryable', () async {
    r.server.failures = 2;
    r.ui.toggleDownload(_track(1));
    await r.settle();
    expect(r.ui.isAvailableOffline(_track(1).id), isTrue);

    r.server.failures = 99;
    r.ui.toggleDownload(_track(2));
    await r.settle();
    expect(r.ui.downloadOf(_track(2).id)!.status, DownloadStatus.error);
    expect(r.ui.isAvailableOffline(_track(2).id), isFalse);
    expect(r.ui.downloadProblem(_track(2).id), isNotEmpty);
    r.server.failures = 0;
    r.ui.resumeDownload(_track(2));
    await r.settle();
    expect(r.ui.isAvailableOffline(_track(2).id), isTrue);
  });

  test('Wi-Fi only waits without using data, then finishes on Wi-Fi', () async {
    r.block = DownloadBlock.wifi;
    r.ui.toggleDownload(_track(1));
    await r.settle();
    expect(r.server.served, 0);
    expect(r.ui.downloadOf(_track(1).id)!.status, DownloadStatus.queued);
    expect(r.ui.downloadProblem(_track(1).id), DownloadBlock.wifi.message);
    r.block = DownloadBlock.none;
    expect(await r.manager.drain(), isFalse);
    await r.settle();
    expect(r.ui.isAvailableOffline(_track(1).id), isTrue);
  });

  test(
    'offline songs play from the file; a missing file goes online',
    () async {
      r.ui.toggleDownload(_track(1));
      await r.settle();
      final before = r.links.calls;
      final offline = OfflineFirst(r.files, r.db, r.links);
      final source = await offline.resolve(
        _track(1),
        Quality.high,
        CancelToken(),
      );
      expect(source.uri.isScheme('file'), isTrue);
      expect(source.loudness, 6.12, reason: 'kept with the download');
      expect(r.links.calls, before);

      await r.files.fileFor(_track(1).id).delete();
      final online = await offline.resolve(
        _track(1),
        Quality.high,
        CancelToken(),
      );
      expect(online.uri.isScheme('https'), isTrue);
      r.ui.removeDownload(_track(1));
      await r.settle();
      expect(await r.db.loudness(_track(1).id), isNull);
    },
  );

  testWidgets('Available offline removes one song or a selection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (var n = 1; n <= 4; n++) {
      if (n == 2) r.ui.toggleLike(_track(n));
      r.ui.setDownload(
        Download(_track(n), DownloadStatus.complete, bytes: 3 << 20),
      );
    }
    r.ui.onRemoveDownload = (t) async {};
    r.ui.setLibrarySubView(LibrarySubView.downloaded);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BreezeScope(
            controller: r.ui,
            child: const BreezeLibraryScreen(
              wide: false,
              bottomInset: 0,
              loadNetworkImage: false,
            ),
          ),
        ),
      ),
    );
    expect(find.text('4 songs · 12.0 MB'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('offline-remove-${_track(2).id}')));
    await tester.pump();
    expect(find.text('3 songs · 9.0 MB'), findsOneWidget);
    expect(r.ui.likedTracks.single.id, _track(2).id);

    // Holding opens the song menu here too; choosing several has its button.
    await tester.longPress(find.byKey(ValueKey('offline-row-${_track(1).id}')));
    await tester.pump();
    expect(r.ui.contextMenuTrack?.id, _track(1).id);
    r.ui.closeContextMenu();
    await tester.tap(find.byKey(const ValueKey('offline-select')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('offline-select-all')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('offline-remove-selected')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('offline-confirm-remove')));
    await tester.pumpAndSettle();
    expect(r.ui.downloads, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
