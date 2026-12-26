import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/updates.dart';
import 'package:breeze_next/ui/state/computer_updates.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Updates a real AppImage to the public release and opens it. The release
/// workflow names a copy to use; it needs a screen, so nothing else runs it.
void main() {
  final path = Platform.environment['BREEZE_LIVE_UPDATE'] ?? '';

  test(
    'an AppImage becomes the newest public Breeze',
    () async {
      final image = File(path);
      final before = await image.length();
      final updates = DesktopUpdates(
        http: Dio(),
        installedVersion: '0.7.9',
        installed: Installed.appImage,
        folder: image.parent,
        playing: () => false,
        quit: () async {},
        open: (_) async => false,
        remembered: () => null,
        remember: (Json _) {},
        environment: {
          ...Platform.environment,
          'APPIMAGE': image.path,
          'APPDIR': '/tmp/.mount_old',
        },
      );
      await updates.check();
      expect(updates.phase, ComputerUpdatePhase.available);
      await updates.update();
      expect(updates.phase, ComputerUpdatePhase.ready);
      expect(updates.progress, 1);
      expect((await image.stat()).modeString(), 'rwxr-xr-x');
      printOnFailure('was $before bytes, is ${await image.length()}');

      // This test does not close as Breeze does, so the wait runs out first.
      var opened = false;
      for (var i = 0; i < 90 && !opened; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        opened =
            (await Process.run('pgrep', ['-x', 'breeze_next'])).exitCode == 0;
      }
      expect(opened, isTrue);
    },
    skip: path.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
