import 'dart:io';
import 'package:breeze_next/desktop/mpv_cover.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// Needs libmpv: `BREEZE_RUN_NATIVE=1 flutter test …`.
void main() {
  test('libmpv draws a clip into memory', () async {
    mk.MediaKit.ensureInitialized();
    // Made with ffmpeg: testsrc=size=486x486:rate=30, two seconds of it.
    final path =
        Platform.environment['BREEZE_CLIP'] ??
        File('test/fixtures/clip.mp4').absolute.path;
    final clip = MpvClip.open(path)!;
    var frames = 0, colours = <int>{}, spent = Duration.zero;
    // Past its end, so it is seen to start over.
    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < 3500) {
      final one = Stopwatch()..start();
      final pixels = clip.frame();
      if (pixels != null) {
        spent += one.elapsed;
        frames++;
        colours.add(Object.hashAll(pixels.take(200000).skip(100000)));
        expect(pixels[3], 255);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    // ignore: avoid_print
    print('LIVE $frames pictures, ${spent.inMicroseconds ~/ frames} µs each');
    expect(frames, greaterThan(30));
    expect(colours.length, greaterThan(10));
    await clip.close();
  }, skip: Platform.environment['BREEZE_RUN_NATIVE'] != '1');
}
