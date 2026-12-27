import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/updates.dart';
import 'package:breeze_next/ui/state/computer_updates.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Build machines share an address, and GitHub soon stops answering those that
/// ask without a name. Only its API gets to see the token.
Dio _http() {
  final token = Platform.environment['GH_TOKEN'] ?? '';
  return Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, next) {
          if (token.isNotEmpty && request.uri.host == 'api.github.com') {
            request.headers['Authorization'] = 'Bearer $token';
          }
          next.next(request);
        },
      ),
    );
}

/// A test does not close as Breeze does, so the new one waits 30 seconds.
Future<bool> _opens() async {
  for (var i = 0; i < 90; i++) {
    await Future<void>.delayed(const Duration(seconds: 1));
    // A package starts it by the name of its command.
    final found = await Process.run('pgrep', [
      '-x',
      'breeze_next|breeze-desktop',
    ]);
    if (found.exitCode == 0) return true;
  }
  return false;
}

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
        http: _http(),
        installedVersion: '0.7.9',
        installed: Installed.appImage,
        folder: image.parent,
        playing: () => false,
        quit: () async {},
        open: (_) async => false,
        remembered: () => const {'automatic': false},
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

      expect(await _opens(), isTrue);
    },
    skip: path.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  // Needs the package of an older version, and a system that lets this user
  // install updates without typing a password.
  final package = Platform.environment['BREEZE_LIVE_PACKAGE'] ?? '';
  test(
    'an installed package becomes the newest public Breeze',
    () async {
      final folder = await Directory.systemTemp.createTemp('breeze-package');
      addTearDown(() => folder.delete(recursive: true));
      var closed = false;
      final updates = DesktopUpdates(
        http: _http(),
        installedVersion: '0.7.9',
        installed: Installed.values.byName(package),
        folder: folder,
        playing: () => false,
        quit: () async => closed = true,
        open: (_) async => false,
        remembered: () => const {'automatic': false},
        remember: (Json _) {},
      );
      expect(updates.installsItself, isTrue);
      await updates.check();
      await updates.update();
      expect(updates.phase, ComputerUpdatePhase.installing);
      expect(closed, isTrue);
      expect(await folder.list().isEmpty, isTrue);
      expect(await _opens(), isTrue);
    },
    skip: package.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
