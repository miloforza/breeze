import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:breeze_next/breeze_next.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// Plays through the libmpv that ships and listens to what comes out. A build of
/// it without the needed filters plays nothing at all with the equalizer on.
/// `BREEZE_RUN_NATIVE=1 flutter test …`.
const _rate = 48000;
const _tones = [50.0, 1000.0, 12000.0];

Uint8List _wav(int seconds) {
  final frames = _rate * seconds, data = ByteData(44 + frames * 4);
  void text(int at, String s) {
    for (final (i, c) in s.codeUnits.indexed) {
      data.setUint8(at + i, c);
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + frames * 4, Endian.little);
  text(8, 'WAVEfmt ');
  for (final (at, v) in [
    (16, 16),
    (24, _rate),
    (28, _rate * 4),
    (40, frames * 4),
  ]) {
    data.setUint32(at, v, Endian.little);
  }
  for (final (at, v) in [(20, 1), (22, 2), (32, 4), (34, 16)]) {
    data.setUint16(at, v, Endian.little);
  }
  text(36, 'data');
  for (var i = 0; i < frames; i++) {
    for (var side = 0; side < 2; side++) {
      var v = 0.0;
      for (final (n, hz) in _tones.indexed) {
        v += 3000 * sin(2 * pi * hz * i / _rate + side * n * .6);
      }
      data.setInt16(44 + i * 4 + side * 2, v.round(), Endian.little);
    }
  }
  return data.buffer.asUint8List();
}

/// How loud each tone is on the left, and how far the sides differ, in dB.
List<double> _measure(Uint8List wav) {
  final data = ByteData.sublistView(wav, 44);
  // After the first half second, whole periods of every tone.
  const from = _rate ~/ 2, count = _rate;
  expect(
    data.lengthInBytes ~/ 4,
    greaterThan(from + count),
    reason: 'too short',
  );
  double db(double v) => 20 * log(max(v, 1e-3)) / ln10;
  var apart = 0.0;
  final sums = [for (final _ in _tones) (0.0, 0.0)];
  for (var i = 0; i < count; i++) {
    final l = data.getInt16((from + i) * 4, Endian.little);
    final r = data.getInt16((from + i) * 4 + 2, Endian.little);
    apart += pow(l - r, 2);
    for (final (n, hz) in _tones.indexed) {
      final at = 2 * pi * hz * i / _rate;
      final (a, b) = sums[n];
      sums[n] = (a + l * cos(at), b + l * sin(at));
    }
  }
  return [
    for (final (a, b) in sums) db(sqrt(a * a + b * b) * 2 / count),
    db(sqrt(apart / count)),
  ];
}

void main() {
  test('equalizer, Deep Bass and Spatial Sound are heard', () async {
    MediaKitAudioEngine.ensureInitialized();
    final dir = await Directory.systemTemp.createTemp('breeze-eq-');
    addTearDown(() => dir.delete(recursive: true));
    final tone = await File('${dir.path}/in.wav').writeAsBytes(_wav(2));
    const settle = Duration(milliseconds: 500);
    const flat = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

    Future<List<double>> play(
      String name, {
      List<int> bands = flat,
      int bass = 0,
      SpatialMode spatial = SpatialMode.off,
    }) async {
      final out = File('${dir.path}/$name.wav');
      final player = mk.Player(), native = player.platform! as mk.NativePlayer;
      await native.setProperty('ao-pcm-file', out.path);
      await native.setProperty('ao', 'pcm');
      await native.setProperty(
        'af',
        mpvEqualizerFilter(
          bands,
          enabled: bands != flat,
          bassBoost: bass,
          spatial: spatial,
        ),
      );
      final over = player.stream.completed
          .firstWhere((done) => done)
          .timeout(const Duration(seconds: 20));
      await player.open(mk.Media(tone.uri.toString()));
      await over;
      // Closing in the very moment a song ends can cut what is still on its
      // way out. Breeze keeps its players, so the test gives it a moment too.
      await Future<void>.delayed(settle);
      await player.dispose();
      // The player closes the file a moment later; until then its end is
      // missing. A song must not lose its ending either: all of it has to come.
      final whole = await tone.length();
      final wait = Stopwatch()..start();
      while (await out.length() < whole && wait.elapsed.inSeconds < 15) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      // ignore: avoid_print
      print('LIVE $name: ${await out.length()} of $whole bytes');
      expect(await out.length(), greaterThanOrEqualTo(whole), reason: name);
      final heard = _measure(await out.readAsBytes());
      // ignore: avoid_print
      print('LIVE $name ${heard.map((v) => v.toStringAsFixed(1)).join(' ')}');
      return heard;
    }

    final [low, mid, high, apart] = await play('plain');
    final eq = await play('eq', bands: const [6, 6, 4, 0, 0, -6, 0, 0, 4, 6]);
    expect(eq[0] - eq[1], greaterThan(low - mid + 6));
    expect(eq[2] - eq[1], greaterThan(high - mid + 4));
    final bass = await play('bass', bass: 8);
    expect(bass[0] - bass[1], greaterThan(low - mid + 4));
    for (final mode in SpatialMode.values.where((m) => m != SpatialMode.off)) {
      final wide = await play(mode.name, spatial: mode);
      expect(wide[3], greaterThan(apart + 1.5), reason: mode.name);
      expect(
        wide[0],
        closeTo(low, 1.5),
        reason: 'the bass stays in the middle',
      );
    }
  }, skip: Platform.environment['BREEZE_RUN_NATIVE'] != '1');
}
