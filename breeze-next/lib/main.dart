import 'dart:io';
import 'dart:ui' show AppExitResponse, PlatformDispatcher;
import 'ui/theme/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'android/android_app.dart';
import 'breeze_next.dart';
import 'desktop/app_menu.dart';
import 'desktop/desktop_app.dart';
import 'desktop/window_state.dart';
import 'ios/ios_app.dart';

/// Started by Android's WorkManager, without a screen, to finish downloads.
@pragma('vm:entry-point')
Future<void> breezeDownloadWorker() => runDownloadWorker();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) return runBreezeAndroid();
  if (Platform.isIOS) return runBreezeIos();
  MediaKitAudioEngine.ensureInitialized();
  useSystemSqlite();
  // Room for about fifty large covers.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;

  final support = await getApplicationSupportDirectory();
  final exports =
      await getDownloadsDirectory() ??
      // A bare Linux may not know its folders.
      await getApplicationDocumentsDirectory().catchError((_) => support);
  final locale = PlatformDispatcher.instance.locale;
  final app = await DesktopBreeze.boot(
    dataDir: support,
    exportDir: exports,
    engine: MediaKitAudioEngine(),
    systemLanguage: locale.languageCode == 'pt' ? 'pt-BR' : 'en',
  );

  final window = WindowPersistence.current();
  final bounds = window == null
      ? null
      : WindowPersistence(window, (json) => app.db.saveState('window', json));
  if (bounds != null) {
    bounds.restore(WindowBounds.fromJson(await app.db.state('window')));
    bounds.start();
  }

  Future<void>? closing;
  Future<void> shutdown() => closing ??= () async {
    try {
      await bounds?.stop();
      window?.hide();
      await app.dispose();
    } catch (_) {
      // Whatever went wrong, X still closes the app.
    }
  }().timeout(const Duration(seconds: 6), onTimeout: () {});

  final lifecycle = AppLifecycleListener(
    onExitRequested: () async {
      await shutdown();
      return AppExitResponse.exit;
    },
  );
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen((_) async {
      lifecycle.dispose();
      await shutdown();
      exit(0);
    });
  }

  // Before the window shows: that is when the desktop looks for its icon.
  if (Platform.isLinux) await addToAppMenu();
  if (window != null) app.ui.window = DesktopWindow(window);
  app.ui.playOpening();
  await LiquidGlass.load();
  runApp(BreezeApp(controller: app.ui));
}
