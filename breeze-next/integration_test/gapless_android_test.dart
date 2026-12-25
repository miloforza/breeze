// Runs inside the real Android app, on Android's own player:
//   flutter test integration_test/gapless_android_test.dart --flavor beta -d <phone>
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:breeze_next/android/android_engine.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<File> _tone(Directory dir, String name, int seconds) async {
  const rate = 44100;
  final frames = rate * seconds, data = ByteData(44 + frames * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + frames * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < frames; i++) {
    data.setInt16(44 + i * 2, (9000 * sin(2 * pi * 441 * i / rate)).round(), Endian.little);
  }
  return File('${dir.path}/$name.wav').writeAsBytes(data.buffer.asUint8List());
}

Track _track(String id) =>
    Track.fromJson({'id': id, 'title': id, 'artist': 'Tone', 'duration': 5});

class _Files implements SourceResolver {
  final Map<String, File> files;
  _Files(this.files);
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async => AudioSource(files[track.id]!.uri);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ExoPlayer goes on to the queued song by itself', (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('gapless');
      const a = 'aaaaaaaaaaa', b = 'bbbbbbbbbbb';
      final player = Player(
        AndroidAudioEngine(),
        _Files({for (final id in [a, b]) id: await _tone(dir, id, 5)}),
      );
      final phases = <String>[];
      final clock = Stopwatch()..start();
      final late = <int>[];
      var ended = 0;
      player.states.listen((s) {
        final step = '${s.track?.id[0]} ${s.phase.name}';
        if (phases.lastOrNull != step) phases.add(step);
        if (s.track?.id == a && s.phase == Phase.ended) {
          ended = clock.elapsedMilliseconds;
          unawaited(player.load(_track(b)));
        }
        if (s.track?.id == b && s.position > Duration.zero) {
          late.add(clock.elapsedMilliseconds - ended - s.position.inMilliseconds);
        }
      });
      await player.load(_track(a));
      await player.prepareNext(_track(b));
      final stats = await (player.engine as EngineStats).stats();
      await player.states
          .firstWhere((s) => s.track?.id == b && s.phase == Phase.ended)
          .timeout(const Duration(seconds: 25));
      // ignore: avoid_print
      print('LIVE phases $phases; B behind its clock by ${late.take(5)} ms; '
          '${stats.codec} ${stats.sampleRate} Hz ${stats.channels} ch');
      expect(phases, contains('b playing'));
      expect(phases, isNot(contains('b preparing')), reason: 'never reopened');
      expect(late.reduce(min), lessThan(400));
      await player.dispose();
    });
  });
}
