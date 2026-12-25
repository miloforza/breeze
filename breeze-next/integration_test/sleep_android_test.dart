// The sleep timer with the screen off and Android in its deepest sleep, without
// the "Alarms & reminders" permission. Run it on the test phone and, once it
// prints SLEEP READY, from a second terminal:
//   adb shell "dumpsys battery unplug; input keyevent SLEEP; dumpsys deviceidle force-idle"
import 'dart:io';
import 'dart:typed_data';
import 'package:breeze_next/android/android_engine.dart';
import 'package:breeze_next/android/android_host.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:breeze_next/desktop/keyring_vault.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Ten minutes of silence.
Uint8List _silence() {
  const rate = 8000, bytes = rate * 600 * 2;
  final data = ByteData(44 + bytes);
  for (final (at, s) in [(0, 'RIFF'), (8, 'WAVEfmt '), (36, 'data')]) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }
  data
    ..setUint32(4, 36 + bytes, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, bytes, Endian.little);
  return data.buffer.asUint8List();
}

/// Android's own player, given a local sound instead of the web's.
class _Local extends AndroidAudioEngine {
  final File file;
  _Local(this.file);
  @override
  Future<void> open(
    AudioSource source,
    int generation,
    CancelToken token, {
    required Duration crossfade,
  }) => super.open(
    AudioSource(file.uri),
    generation,
    token,
    crossfade: crossfade,
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the sleep timer pauses on time', (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('sleep');
      final file = await File('${dir.path}/a.wav').writeAsBytes(_silence());
      final engine = _Local(file);
      final host = await AndroidHost.create(
        engine: engine,
        vault: const SystemKeyring(),
        cacheDir: dir,
      );
      final app = await DesktopBreeze.boot(
        dataDir: dir,
        engine: engine,
        vault: const SystemKeyring(),
        host: host,
        mediaControls: false,
        extract: (id, token) async => [
          {'url': 'https://audio.example/a', 'mimeType': 'audio/wav', 'bitrate': 128000},
        ],
      );
      var phase = '';
      app.player.states.listen((s) {
        if (phase == s.phase.name) return;
        phase = s.phase.name;
        // ignore: avoid_print
        print('SLEEP $phase intent=${s.playIntent} ${s.error ?? ''}');
      });
      await app.ui.playTrack(
        Track.fromJson({
          'id': 'aaaaaaaaaaa',
          'title': 'Silence',
          'artist': 'Test',
          'duration': 600,
        }),
      );
      await app.player.states
          .firstWhere((s) => s.position > const Duration(seconds: 1))
          .timeout(const Duration(seconds: 20));
      const after = Duration(seconds: 75);
      final due = DateTime.now().add(after);
      app.ui.setSleepTimer(after: after, label: '15 min');
      // ignore: avoid_print
      print('SLEEP READY');
      await app.player.states
          .firstWhere((s) => !s.playIntent)
          .timeout(after + const Duration(seconds: 60));
      final late = DateTime.now().difference(due);
      // ignore: avoid_print
      print('SLEEP paused ${late.inMilliseconds} ms after the time, '
          'at ${app.player.state.position.inSeconds} s of the song');
      expect(late.inSeconds.abs(), lessThan(3));
      await app.dispose();
    });
  }, timeout: const Timeout(Duration(minutes: 4)));
}
