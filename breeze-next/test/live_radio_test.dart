import 'dart:async';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// The real radio directory, and one real station through libmpv into
/// nowhere. Prints counts and timings.
final _live = Platform.environment['BREEZE_RUN_LIVE'] == '1';
final _native = Platform.environment['BREEZE_RUN_NATIVE'] == '1';

void main() {
  final http = Dio();
  void say(String s) => stdout.writeln('LIVE $s');
  RadioBrowser directory({bool secureOnly = false}) => RadioBrowser(
    http,
    load: () async => null,
    save: (_) async {},
    secureOnly: secureOnly,
  );
  setUpAll(() => HttpOverrides.global = null);

  test('Radio Browser', () async {
    final asked = Stopwatch()..start();
    final brazil = await directory().stations(
      (name: '', country: 'BR', tag: ''),
    );
    say('Brazil: ${brazil.stations.length} in ${asked.elapsedMilliseconds} ms');
    expect(brazil.stations.length, greaterThan(30));
    final secure = await directory(
      secureOnly: true,
    ).stations((name: '', country: '', tag: 'jazz'));
    say('Jazz, https only: ${secure.stations.length}');
    expect(secure.stations, isNotEmpty);
    expect(secure.stations.every((s) => s.url.startsWith('https:')), isTrue);
  }, skip: _live ? false : 'Set BREEZE_RUN_LIVE=1');

  test(
    'a real station plays and says what is on',
    () async {
      MediaKitAudioEngine.ensureInitialized();
      final player = mk.Player();
      await (player.platform! as mk.NativePlayer).setProperty('ao', 'null');
      final engine = MediaKitAudioEngine(player: player);
      addTearDown(engine.dispose);
      final page = await directory().stations(
        (name: 'SomaFM', country: '', tag: ''),
      );
      final station = page.stations.firstWhere((s) => s.radio?['hls'] != true);
      final title = Completer<String>();
      engine.liveTitles.listen((t) {
        if (t.title.isNotEmpty && !title.isCompleted) title.complete(t.title);
      });
      final waited = Stopwatch()..start();
      await engine.open(
        AudioSource(Uri.parse(station.url), live: true),
        1,
        CancelToken(),
        crossfade: Duration.zero,
      );
      say('${station.title}: ready in ${waited.elapsedMilliseconds} ms');
      await engine.play();
      final said = await title.future.timeout(const Duration(seconds: 25));
      say('Says: ${said.length} characters');
      expect(said, isNotEmpty);
    },
    skip: _live && _native ? false : 'Set BREEZE_RUN_LIVE=1 and _NATIVE=1',
    timeout: const Timeout(Duration(seconds: 50)),
  );
}
