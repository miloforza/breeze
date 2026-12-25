import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// Plays through the real libmpv into a file, and looks for silence in it.
final _run = Platform.environment['BREEZE_RUN_NATIVE'] == '1';

const _rate = 48000;

Future<File> _tone(Directory dir, String name, double seconds) async {
  final frames = (_rate * seconds).round(), data = ByteData(44 + frames * 4);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + frames * 4, Endian.little);
  text(8, 'WAVEfmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 2, Endian.little)
    ..setUint32(24, _rate, Endian.little)
    ..setUint32(28, _rate * 4, Endian.little)
    ..setUint16(32, 4, Endian.little)
    ..setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, frames * 4, Endian.little);
  for (var i = 0; i < frames; i++) {
    final v = (12000 * sin(2 * pi * 500 * i / _rate)).round();
    data
      ..setInt16(44 + i * 4, v, Endian.little)
      ..setInt16(46 + i * 4, v, Endian.little);
  }
  return File('${dir.path}/$name').writeAsBytes(data.buffer.asUint8List());
}

Track _track(String id) => Track.fromJson({
  'id': id,
  'title': id,
  'artist': 'Tone',
  'duration': 3,
});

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
  test('libmpv goes from one track to the next without silence', () async {
    MediaKitAudioEngine.ensureInitialized();
    final dir = await Directory.systemTemp.createTemp('breeze-gapless-');
    addTearDown(() => dir.delete(recursive: true));
    const a = 'aaaaaaaaaaa', b = 'bbbbbbbbbbb';
    final files = {for (final id in [a, b]) id: await _tone(dir, id, 3)};
    final out = File('${dir.path}/out.wav');
    final first = mk.Player();
    final native = first.platform! as mk.NativePlayer;
    await native.setProperty('ao-pcm-file', out.path);
    await native.setProperty('ao', 'pcm');
    final engine = MediaKitAudioEngine(player: first);
    final player = Player(engine, _Files(files));
    final phases = <String>[];
    player.states.listen((s) {
      final step = '${s.track!.id[0]} ${s.phase.name}';
      if (phases.lastOrNull != step) phases.add(step);
    });
    Future<void> ended() => player.states
        .firstWhere((s) => s.phase == Phase.ended)
        .timeout(const Duration(seconds: 20));

    // The pcm output runs faster than real time, so queue before playing.
    await player.load(_track(a), play: false);
    var over = ended();
    await player.prepareNext(_track(b));
    unawaited(player.setPlaying(true));
    await over;
    over = ended();
    await player.load(_track(b));
    expect(player.state.phase, Phase.playing);
    await over;
    await player.dispose();
    expect(phases, isNot(contains('b preparing')), reason: 'B was adopted');

    final sound = ByteData.sublistView(await out.readAsBytes(), 44);
    var longest = 0, run = 0, loud = 0;
    for (var i = 0; i + 4 <= sound.lengthInBytes; i += 4) {
      if (sound.getInt16(i, Endian.little).abs() < 40) {
        run++;
      } else {
        longest = max(longest, loud == 0 ? 0 : run);
        run = 0;
        loud++;
      }
    }
    // ignore: avoid_print
    print('seconds of sound: ${loud / _rate}, longest silence: $longest frames');
    expect(sound.lengthInBytes / 4 / _rate, closeTo(6, 0.01));
    expect(longest, lessThan(48), reason: 'more than a millisecond of silence');
  }, skip: _run ? false : 'Set BREEZE_RUN_NATIVE=1 (needs libmpv)');

  test('skipping to the very end finishes the song', () async {
    MediaKitAudioEngine.ensureInitialized();
    final dir = await Directory.systemTemp.createTemp('breeze-end-');
    addTearDown(() => dir.delete(recursive: true));
    const a = 'aaaaaaaaaaa';
    final first = mk.Player();
    await (first.platform! as mk.NativePlayer).setProperty('ao', 'null');
    final engine = MediaKitAudioEngine(player: first);
    final player = Player(engine, _Files({a: await _tone(dir, a, 30)}));
    final playing = player.states.firstWhere(
      (s) => s.phase == Phase.playing && s.position > Duration.zero,
    );
    await player.load(_track(a));
    await playing.timeout(const Duration(seconds: 10));
    final over = player.states.firstWhere((s) => s.phase == Phase.ended);
    await player.seek(const Duration(seconds: 30));
    await over.timeout(const Duration(seconds: 5));
    await player.dispose();
  }, skip: _run ? false : 'Set BREEZE_RUN_NATIVE=1 (needs libmpv)');
}
