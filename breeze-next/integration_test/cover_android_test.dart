// Runs inside the real Android app and needs the internet:
// Keep the screen on, or nothing is drawn and it waits for ever.
//   flutter test integration_test/cover_android_test.dart --flavor beta -d <phone>
import 'dart:async';
import 'dart:io';
import 'package:breeze_next/android/android_cover.dart';
import 'package:breeze_next/android/android_engine.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

class _Station implements SourceResolver {
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async => AudioSource(Uri.parse(track.url), live: true);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a moving cover is found, saved and played', (tester) async {
    final ready = Completer<void>(), playing = ValueNotifier(true);
    final dir = await Directory.systemTemp.createTemp('covers');
    final file = await tester.runAsync(
      () => MovingCovers(
        Dio(),
        dir: dir,
        load: () async => null,
        save: (_) async {},
      ).find(
        Track.fromJson({
          'id': 'J7p4bzqLvCw',
          'title': 'Blinding Lights',
          'artist': 'The Weeknd',
          'duration': 201,
          'catalog': {
            'provider': 'youtube-music',
            'album': {'id': 'MPREb_abcdefgh', 'title': 'After Hours'},
          },
        }),
      ).timeout(const Duration(seconds: 30)),
    );
    expect(file, isNotNull);
    // ignore: avoid_print
    print('LIVE clip saved: ${await file!.length()} bytes');
    await tester.pumpWidget(
      Center(
        child: SizedBox.square(
          dimension: 300,
          child: AndroidCover(
            file: file,
            playing: playing,
            onReady: ready.complete,
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => ready.future.timeout(const Duration(seconds: 15)),
    );
    // ignore: avoid_print
    print('LIVE first picture on the texture');
    await tester.pump();
    expect(find.byType(Texture), findsOneWidget);
    playing.value = false;
    await tester.pump(const Duration(milliseconds: 300));
    playing.value = true;
    await tester.pump(const Duration(milliseconds: 300));
    // Gone, and a second one opens after it.
    await tester.pumpWidget(const SizedBox());
    final again = Completer<void>();
    await tester.pumpWidget(
      AndroidCover(file: file, playing: playing, onReady: again.complete),
    );
    await tester.runAsync(
      () => again.future.timeout(const Duration(seconds: 15)),
    );
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('a station plays through Android and says what is on', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final player = Player(AndroidAudioEngine(), _Station());
      final heard = Completer<void>();
      final watch = Stopwatch()..start();
      final sub = player.states.listen((s) {
        if (s.phase == Phase.playing && !heard.isCompleted) heard.complete();
      });
      unawaited(
        player.load(
          customStation('https://ice1.somafm.com/groovesalad-128-mp3'),
          play: true,
        ),
      );
      await heard.future.timeout(const Duration(seconds: 25));
      // ignore: avoid_print
      print('LIVE radio on Android after ${watch.elapsedMilliseconds} ms');
      for (var i = 0; i < 20 && player.state.liveTitle.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      expect(player.state.liveTitle, isNotEmpty);
      await sub.cancel();
      await player.dispose();
    });
  });
}
