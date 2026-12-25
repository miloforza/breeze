import 'dart:io';
import 'dart:typed_data';
import 'package:breeze_next/android/android_engine.dart';
import 'package:breeze_next/android/snapshot.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/downloads.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

class _Resolver implements SourceResolver {
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async => AudioSource(
    Uri.parse('https://audio.example/${track.id}'),
    cacheKey: '${track.id}:251',
  );
}

/// A server that honours Range and If-Range, and can drop a connection.
class _Server implements HttpClientAdapter {
  final Uint8List file;
  int failAfter;
  final ranges = <String>[];
  _Server(this.file, {this.failAfter = -1});
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    final range = o.headers['Range'] as String;
    ranges.add(range);
    if (failAfter == 0) throw const SocketException('dropped');
    failAfter--;
    final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Android engine', () {
    const channel = MethodChannel('test/audio');
    final calls = <MethodCall>[];
    var opened = 'ready';
    setUp(() {
      calls.clear();
      opened = 'ready';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'open' ? opened : null;
      });
      messenger.setMockStreamHandler(
        const EventChannel('test/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    });
    AndroidAudioEngine engine() => AndroidAudioEngine(
      channel: channel,
      events: const EventChannel('test/events'),
    );

    test('EQ, Deep Bass, Spatial and normalization reach Android together', () async {
      final e = engine();
      await e.apply(
        const [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
        enabled: true,
        bassBoost: 7,
        spatial: SpatialMode.surround,
      );
      await e.setNormalize(false);
      expect(calls.last.method, 'fx');
      expect(calls.last.arguments, {
        'bands': [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
        'enabled': true,
        'bass': 7,
        'spatial': 'surround',
        'normalize': false,
      });
    });

    test('a stream that will not open is reported as failed, not swallowed', () async {
      opened = 'failed';
      final e = engine();
      final failed = e.events.first;
      await e.open(
        AudioSource(Uri.parse('https://a.example/x')),
        4,
        CancelToken(),
        crossfade: Duration.zero,
      );
      await e.play();
      final event = await failed;
      expect((event.generation, event.signal), (4, Signal.failed));
    });

    test('only a pause caused by a call keeps the automatic resume', () async {
      final e = engine()..interrupted = true;
      await e.pause();
      await e.pause();
      expect([for (final c in calls) (c.arguments as Map)['interrupted']], [true, false]);
    });
  });

  group('Phone controls', () {
    late BreezeDb db;
    late ProviderContainer container;
    late BreezeUiController ui;
    setUp(() {
      db = BreezeDb(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(Engine()),
          resolverProvider.overrideWithValue(_Resolver()),
          dbProvider.overrideWithValue(db),
        ],
      );
      ui = BreezeUiController(container);
    });
    tearDown(() async {
      ui.dispose();
      container.dispose();
      await db.close();
    });

    test('the mode button follows off, one, all, shuffle', () {
      final seen = <String>[];
      for (var i = 0; i < 4; i++) {
        ui.cyclePlaybackMode();
        seen.add(ui.shuffle ? 'shuffle' : ui.repeatMode.name);
      }
      expect(seen, ['one', 'all', 'shuffle', 'off']);
    });

    test('the sleep deadline reaches the OS alarm and its alarm pauses', () async {
      final deadlines = <DateTime?>[];
      ui.onSleepChanged = deadlines.add;
      await ui.playTrack(song(1));
      ui.setSleepTimer(after: const Duration(minutes: 15), label: '15 min');
      expect(deadlines.single!.isAfter(DateTime.now()), isTrue);
      expect(hostSnapshot(ui)['deadline'], isNot(0));
      await ui.sleepNow();
      expect(deadlines.last, isNull);
      expect(ui.playback.playIntent, isFalse);
      expect(ui.sleepTimerLabel, 'Off');
    });

    test('a countdown frozen while the phone slept ends by the clock', () async {
      await ui.playTrack(song(1));
      fakeAsync((time) {
        ui.setSleepTimer(after: const Duration(minutes: 15), label: '15 min');
        time.elapse(const Duration(seconds: 30));
        expect(ui.sleepTimerLabel, '15 min');
        ui.now = () => DateTime.now().add(const Duration(minutes: 15));
        time.elapse(const Duration(seconds: 15));
        expect(ui.sleepTimerLabel, 'Off');
        expect(ui.playback.playIntent, isFalse);
      });
    });

    test('Android is told about seeks and changes, not every position tick', () async {
      await ui.playTrack(song(1), contextTracks: [song(1), song(2)]);
      final a = {...hostSnapshot(ui), 'playing': true, 'position': 10000};
      expect(a['nextTitle'], 'Song 2');
      const second = Duration(seconds: 1);
      expect(needsPublish(a, {...a, 'position': 11000}, second), isFalse);
      expect(needsPublish(a, {...a, 'position': 60000}, second), isTrue);
      expect(needsPublish(a, {...a, 'liked': true}, Duration.zero), isTrue);
    });
  });

  test('a dropped download continues from the bytes it has', () async {
    final dir = await Directory.systemTemp.createTemp('breeze-dl');
    final db = BreezeDb(NativeDatabase.memory());
    final file = Uint8List(2500)..setAll(0, [0x1a, 0x45, 0xdf, 0xa3]);
    final server = _Server(file, failAfter: 1);
    final files = LocalOfflineFiles(dir);
    final manager = DownloadManager(
      db: db,
      http: Dio()..httpClientAdapter = server,
      network: _Resolver(),
      files: files,
      quality: () => Quality.high,
      chunkBytes: 1000,
      backoff: (_) {
        server.failAfter = -1;
        return Duration.zero;
      },
      onState: (entry, {progress, problem = '', removed = false}) {},
    );
    await manager.enqueue(song(1));
    await manager.drain();
    final saved = await db.download(song(1).id);
    expect((saved!.status, saved.bytes), (DownloadStatus.complete, 2500));
    expect(await files.fileFor(song(1).id).readAsBytes(), file);
    expect(server.ranges, [
      'bytes=0-999',
      'bytes=1000-1999',
      'bytes=1000-1999',
      'bytes=2000-2999',
    ]);
    await manager.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });
}
