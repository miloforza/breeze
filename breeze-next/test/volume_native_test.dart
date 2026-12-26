import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// Plays through the real libmpv into a file, and measures how loud it is.
final _run = Platform.environment['BREEZE_RUN_NATIVE'] == '1';

const _rate = 48000, _peak = 12000;

Uint8List _tone() {
  const frames = _rate * 2;
  final data = ByteData(44 + frames * 4);
  for (final (at, s) in [(0, 'RIFF'), (8, 'WAVEfmt '), (36, 'data')]) {
    for (final (i, c) in s.codeUnits.indexed) {
      data.setUint8(at + i, c);
    }
  }
  for (final (at, v) in [
    (4, 36 + frames * 4),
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
  for (var i = 0; i < frames; i++) {
    final v = (_peak * sin(2 * pi * 500 * i / _rate)).round();
    data
      ..setInt16(44 + i * 4, v, Endian.little)
      ..setInt16(46 + i * 4, v, Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  test('the slider says how much of the signal is heard', () async {
    MediaKitAudioEngine.ensureInitialized();
    final dir = await Directory.systemTemp.createTemp('breeze-volume-');
    addTearDown(() => dir.delete(recursive: true));
    final tone = await File('${dir.path}/in.wav').writeAsBytes(_tone());

    /// The share of the song's own signal that comes out.
    Future<double> heard(double slider, {double? loudness}) async {
      final out = File('${dir.path}/$slider-$loudness.wav');
      final player = mk.Player(), native = player.platform! as mk.NativePlayer;
      await native.setProperty('ao-pcm-file', out.path);
      await native.setProperty('ao', 'pcm');
      // The leveling filter would switch the file to floating point.
      await native.setProperty('audio-format', 's16');
      final engine = MediaKitAudioEngine(player: player);
      await engine.setNormalize(loudness != null);
      await engine.setVolume(slider);
      final over = engine.events
          .firstWhere((e) => e.signal == Signal.ended)
          .timeout(const Duration(seconds: 20));
      await engine.open(
        AudioSource(tone.uri, loudness: loudness),
        1,
        CancelToken(),
        crossfade: Duration.zero,
      );
      await engine.play();
      await over;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await engine.dispose();
      final sound = ByteData.sublistView(await out.readAsBytes(), 44);
      expect(sound.lengthInBytes, greaterThan(_rate * 4));
      var top = 0;
      // The middle: past the start, before the end.
      for (var i = _rate ~/ 2; i < _rate; i++) {
        top = max(top, sound.getInt16(i * 4, Endian.little).abs());
      }
      final share = top / _peak;
      // ignore: avoid_print
      print('slider $slider, loudness $loudness: ${share.toStringAsFixed(3)}');
      return share;
    }

    expect(await heard(1), closeTo(1, .01));
    expect(await heard(.5), closeTo(.5, .01));
    expect(await heard(.29), closeTo(.29, .01));
    expect(await heard(0), 0);
    // 8 dB too loud for YouTube comes down by 3 dB here.
    expect(await heard(1, loudness: 8), closeTo(.708, .01));
  }, skip: _run ? false : 'Set BREEZE_RUN_NATIVE=1 (needs libmpv)');
}
