import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

final _runLive = Platform.environment['BREEZE_RUN_LIVE'] == '1';
const _cloudOrigin = 'https://breeze-cloud.gustavray42.workers.dev';

/// Generates a minimal valid 16-bit PCM WAV file in [dir] for deterministic
/// native libmpv/media_kit playback testing.
File _writeToneWav(Directory dir, String name, {int seconds = 4}) {
  const sampleRate = 22050;
  final numSamples = sampleRate * seconds;
  final dataBytes = numSamples * 2;
  final bytes = ByteData(44 + dataBytes);

  void writeAscii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      bytes.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataBytes, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little); // PCM
  bytes.setUint16(22, 1, Endian.little); // mono
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, sampleRate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  bytes.setUint32(40, dataBytes, Endian.little);

  for (var i = 0; i < numSamples; i++) {
    final sample = (math.sin(2 * math.pi * 220 * i / sampleRate) * 4000).round();
    bytes.setInt16(44 + i * 2, sample, Endian.little);
  }

  final file = File('${dir.path}/$name');
  file.writeAsBytesSync(bytes.buffer.asUint8List());
  return file;
}

class _LocalWavResolver implements SourceResolver {
  final Map<String, Uri> uris;
  _LocalWavResolver(this.uris);

  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async {
    final uri = uris[track.id];
    if (uri == null) throw StateError('Unknown local track ${track.id}');
    return AudioSource(uri, bitrate: 160, label: 'local-wav');
  }
}

void main() {
  test(
    'LIVE: YouTube Music search and related radio (AutoPlay)',
    () async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      addTearDown(dio.close);

      final catalog = Catalog(dio, '1.20261201.01.00');
      final search = await catalog.search('Nickelback How You Remind Me');
      expect(search.tracks, isNotEmpty, reason: 'Expected live YT Music results');

      final first = search.tracks.first;
      final radio = await catalog.radio(first);
      expect(radio, isNotEmpty, reason: 'Expected live YT Music radio tracks');
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'LIVE: Desktop YouTube audio extraction (yt-dlp + youtube_explode chain) with quality caps and cache',
    () async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      addTearDown(dio.close);

      final catalog = Catalog(dio, '1.20261201.01.00');
      final search = await catalog.search('Nickelback How You Remind Me');
      final first = search.tracks.first;
      final chain = desktopExtractor();
      final resolver = StreamResolver(chain.call);
      final high = await resolver.resolve(first, Quality.high, CancelToken());
      expect(high.uri.scheme, 'https');
      expect(high.uri.host, endsWith('googlevideo.com'));
      expect(high.bitrate, inInclusiveRange(1, 160));
      final low = await resolver.resolve(first, Quality.low, CancelToken());
      expect(low.bitrate, lessThanOrEqualTo(64));
      // Cached: a second lookup returns the identical source without work.
      expect(
        identical(
          await resolver.resolve(first, Quality.high, CancelToken()),
          high,
        ),
        isTrue,
      );
      // Cancellation aborts an in-flight extraction.
      final token = CancelToken();
      final pending = StreamResolver(chain.call)
          .resolve(search.tracks[1], Quality.high, token);
      token.cancel();
      await expectLater(pending, throwsA(anything));
      // The bytes are real audio reachable with the returned headers.
      final probe = await dio.getUri<List<int>>(
        high.uri,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {...high.headers, 'Range': 'bytes=0-4095'},
        ),
      );
      expect(probe.statusCode, anyOf(200, 206));
      expect(probe.data!.length, greaterThan(1000));
      // ignore: avoid_print
      print('LIVE extractor: ${first.title} -> ${high.label} / ${low.label}');
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 120)),
  );

  test(
    'LIVE: Real YouTube playback through MediaKitAudioEngine (play, seek, 10 rapid skips, AutoPlay refill)',
    () async {
      MediaKitAudioEngine.ensureInitialized();
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      addTearDown(dio.close);
      final catalog = Catalog(dio, '1.20261201.01.00');
      final results = (await catalog.search('Dua Lipa Levitating')).tracks;
      expect(results.length, greaterThanOrEqualTo(5));

      final engine = MediaKitAudioEngine();
      await engine.setVolume(0.0); // silent automated verification
      final resolver = StreamResolver(desktopExtractor().call);
      final player = Player(engine, resolver);
      addTearDown(player.dispose);

      Future<void> waitFor(bool Function() ok, String what) async {
        final sw = Stopwatch()..start();
        while (!ok()) {
          if (sw.elapsed > const Duration(seconds: 40)) fail('Timed out: $what');
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }

      await player.load(results.first, play: true);
      await waitFor(
        () => player.state.position > const Duration(milliseconds: 800),
        'first track position advancing',
      );
      expect(player.state.phase, Phase.playing);
      expect(player.state.source!.uri.host, endsWith('googlevideo.com'));

      // Seek while (possibly) buffering, then confirm playback continues.
      await player.seek(const Duration(seconds: 60));
      await waitFor(
        () => player.state.position >= const Duration(seconds: 60),
        'seek to 60s',
      );
      expect(player.state.phase, isNot(Phase.failed));

      // 10 back-to-back skips: only the last load may publish state.
      final skips = [...results, ...results].take(10).toList();
      for (final t in skips.take(9)) {
        unawaited(player.load(t, play: true));
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      await player.load(skips.last, play: true);
      await waitFor(
        () =>
            player.state.track?.id == skips.last.id &&
            player.state.position > const Duration(milliseconds: 500),
        'last skipped track playing',
      );
      expect(player.state.phase, Phase.playing);

      // AutoPlay refill from live Catalog.radio on a one-track queue.
      final queue = Timeline([QueueEntry(skips.last)]);
      final refilled = await Autoplay(catalog.radio).load(queue, Library.empty());
      expect(refilled.suggestions, isNotEmpty);
      final next = refilled.suggestions.first.track;
      await player.load(next, play: true);
      await waitFor(
        () =>
            player.state.track?.id == next.id &&
            player.state.position > const Duration(milliseconds: 500),
        'AutoPlay pick playing',
      );
      await player.setPlaying(false);
      expect(player.state.phase, Phase.paused);
      // ignore: avoid_print
      print('LIVE playback: ${skips.last.title} then AutoPlay ${next.title} '
          '(${refilled.suggestions.length} picks)');
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 240)),
  );

  test(
    'LIVE: LRCLIB synced lyrics lookup',
    () async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      addTearDown(dio.close);

      final client = LyricsClient(dio);
      final track = Track.fromJson({
        'id': '9bZkp7q19f0',
        'title': 'How You Remind Me',
        'artist': 'Nickelback',
        'duration': 223,
        'source': 'youtube',
        'kind': 'music',
      });
      final result = await client.lookup(track);
      expect(
        result.lines.isNotEmpty || result.plain.isNotEmpty,
        isTrue,
        reason: 'Expected real lyrics from lrclib.net',
      );
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 25)),
  );

  test(
    'LIVE: Public HTTPS Podcast RSS feed fetch and parsing',
    () async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      addTearDown(dio.close);

      final repo = PodcastRepository(dio);
      final feed = await repo.fetch('https://feeds.npr.org/510318/podcast.xml');
      expect((feed.metadata['title'] ?? '').toString(), isNotEmpty);
      expect(feed.episodes, isNotEmpty);
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 25)),
  );

  test(
    'LIVE: Native Linux media_kit playback (play, position, seek, rapid skips, pause)',
    () async {
      MediaKitAudioEngine.ensureInitialized();
      final tmp = await Directory.systemTemp.createTemp('breeze_audio_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final f1 = _writeToneWav(tmp, 't1.wav', seconds: 5);
      final f2 = _writeToneWav(tmp, 't2.wav', seconds: 5);
      final f3 = _writeToneWav(tmp, 't3.wav', seconds: 5);

      final t1 = Track.fromJson({
        'id': 'aaaaaaaaaa1',
        'title': 'Tone 1',
        'artist': 'Test',
        'duration': 5,
      });
      final t2 = Track.fromJson({
        'id': 'aaaaaaaaaa2',
        'title': 'Tone 2',
        'artist': 'Test',
        'duration': 5,
      });
      final t3 = Track.fromJson({
        'id': 'aaaaaaaaaa3',
        'title': 'Tone 3',
        'artist': 'Test',
        'duration': 5,
      });

      final engine = MediaKitAudioEngine();
      await engine.setVolume(0.0); // Silent during automated verification
      final resolver = _LocalWavResolver({
        t1.id: f1.uri,
        t2.id: f2.uri,
        t3.id: f3.uri,
      });
      final player = Player(engine, resolver);
      addTearDown(() async {
        await player.dispose();
        await engine.dispose();
      });

      // Play track 1 and verify native libmpv reaches playing + advances position
      await player.load(t1, play: true);
      expect(player.state.phase, Phase.playing);

      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(
        player.state.position,
        greaterThan(Duration.zero),
        reason: 'Expected native libmpv position to advance',
      );

      // Seek to 2s and verify seek succeeds without failing
      await player.seek(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(player.state.phase, isNot(Phase.failed));

      // Rapid skip stress: fire t2, t3, t1, t2 back-to-back
      unawaited(player.load(t2, play: true));
      unawaited(player.load(t3, play: true));
      unawaited(player.load(t1, play: true));
      await player.load(t2, play: true);
      expect(player.state.track?.id, t2.id);
      expect(player.state.phase, Phase.playing);

      // Pause cleanly
      await player.setPlaying(false);
      expect(player.state.phase, Phase.paused);
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'LIVE: Breeze Together anonymous room lifecycle on production Cloudflare Worker',
    () async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      addTearDown(dio.close);

      final cloud = Cloud(
        dio,
        Vault(),
        _cloudOrigin,
        deviceId: 'breeze-ci-probe-host',
        deviceName: 'Breeze Verify Linux',
        platform: 'linux',
      );
      final created = await cloud.createRoom(
        guestsCanControl: true,
        fresh: true,
      );
      final code = (created['code'] ?? '').toString();
      expect(code.length, 6);

      final summary = await cloud.inspectRoom(code);
      expect(summary['guestsCanControl'], isTrue);

      final session = await cloud.together(code, 'Breeze Verify', host: true);
      final stream = session.messages.asBroadcastStream();
      try {
        final welcome = await stream
            .firstWhere((m) => m['type'] == 'welcome' || m['type'] == 'state')
            .timeout(const Duration(seconds: 10));
        expect(welcome['type'], isIn(['welcome', 'state']));
        // ignore: avoid_print
        print(
          'LIVE server keeps "fresh": in the room '
          '${Room.startedFresh(summary)}, in its state '
          '${Room.startedFresh(object(welcome['state']))}',
        );

        session.send({'type': 'ping', 'clientSentAt': DateTime.now().millisecondsSinceEpoch});
        final pong = await stream
            .firstWhere((m) => m['type'] == 'pong')
            .timeout(const Duration(seconds: 10));
        expect(pong['type'], 'pong');

        // Cleanly end the ephemeral test room so nothing lingers
        session.send({'type': 'end'});
        await Future<void>.delayed(const Duration(milliseconds: 250));
      } finally {
        await session.close();
      }
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'LIVE: Cloud Sync & Play On endpoint reachability and auth enforcement (non-destructive)',
    () async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 15),
          validateStatus: (_) => true,
        ),
      );
      addTearDown(dio.close);

      final syncResp = await dio.get<Object?>('$_cloudOrigin/v1/sync/library');
      expect(syncResp.statusCode, 401);

      final ticketResp = await dio.post<Object?>(
        '$_cloudOrigin/v1/devices/ticket',
        data: const <String, Object?>{},
      );
      expect(ticketResp.statusCode, 401);
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 20)),
  );

  test(
    'LIVE: Oversized Podcast RSS (NYT The Daily, >4 MB) via the Desktop repository',
    () async {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      addTearDown(dio.close);
      // The stock 4 MB repository rejects it; the Desktop one truncates safely.
      await expectLater(
        PodcastRepository(dio).fetch('https://feeds.simplecast.com/54nAGcIl'),
        throwsA(anything),
      );
      final feed = await PodcastRepository.desktop(
        dio,
      ).fetch('https://feeds.simplecast.com/54nAGcIl');
      expect((feed.metadata['title'] ?? '').toString(), contains('Daily'));
      expect(feed.episodes.length, greaterThanOrEqualTo(50));
      expect(feed.episodes.first.url, startsWith('https://'));
      print('LIVE big feed: ${feed.episodes.length} episodes, '
          'truncated=${feed.metadata['truncated']}');
    },
    skip: !_runLive,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
