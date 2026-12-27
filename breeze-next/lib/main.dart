import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType, PlatformDispatcher;
import 'ui/theme/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:dio/dio.dart' show BaseOptions, Dio;
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart' show ServicesBinding;
import 'package:path_provider/path_provider.dart';
import 'android/android_app.dart';
import 'breeze_next.dart';
import 'desktop/app_menu.dart';
import 'desktop/big_screen.dart';
import 'desktop/desktop_app.dart';
import 'desktop/gamepad.dart';
import 'desktop/leave.dart';
import 'desktop/updates.dart';
import 'desktop/window_state.dart';
import 'ios/ios_app.dart';
import 'src/json.dart';
import 'src/platform.dart' show desktopVersion;
import 'ui/components/update_notice.dart';
import 'ui/i18n/i18n.dart';
import 'ui/state/computer_updates.dart';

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

  final big = onBigScreen();
  final window = WindowPersistence.current();
  // On a big screen the window stays as linux/runner made it.
  final bounds = big || window == null
      ? null
      : WindowPersistence(window, (json) => app.db.saveState('window', json));
  if (bounds != null) {
    bounds.restore(WindowBounds.fromJson(await app.db.state('window')));
    bounds.start();
  }

  var putOff = await app.db.state('update');
  final updates = DesktopUpdates(
    http: Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        headers: {'User-Agent': 'Breeze/$desktopVersion'},
      ),
    ),
    installedVersion: desktopVersion,
    installed: Installed.find(),
    folder: Directory('${support.path}${Platform.pathSeparator}updates'),
    playing: () => app.ui.isPlaying,
    open: app.ui.openLink,
    remembered: () => putOff,
    remember: (Json value) {
      putOff = value;
      app.db.saveState('update', value).ignore();
    },
    // In Game Mode, Steam has to start Breeze again.
    reopens: !big,
    quit: () =>
        ServicesBinding.instance.exitApplication(AppExitType.cancelable),
  );
  app.ui.updates = updates;

  Gamepads? gamepads;
  Future<void>? closing;
  Future<void> shutdown() => closing ??= () async {
    try {
      updates.dispose();
      gamepads?.stop();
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
      if (Platform.isLinux) leaveNow();
      return AppExitResponse.exit;
    },
  );
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen((_) async {
      lifecycle.dispose();
      await shutdown();
      leaveNow();
    });
  }

  // Before the window shows: that is when the desktop looks for its icon.
  if (Platform.isLinux) await addToAppMenu();
  if (!big && window != null) app.ui.window = DesktopWindow(window);
  if (big) {
    app.ui
      ..isTv = true
      ..onLeave = () => ServicesBinding.instance.exitApplication(
        AppExitType.cancelable,
      );
  }
  app.ui
    ..playOpening()
    ..offerNews();
  await LiquidGlass.load();
  final shown = BreezeApp(controller: app.ui);
  runApp(big ? BigScreen(child: shown) : shown);
  if (big) {
    gamepads = Gamepads.start();
    // The television layout has no card for it.
    var told = '';
    updates.addListener(() {
      final ready = updates.phase == ComputerUpdatePhase.ready;
      final news = '${updates.version} $ready';
      if ((ready || updates.phase == ComputerUpdatePhase.available) &&
          updates.noticed &&
          told != news) {
        told = news;
        app.ui.showToast(
          ready
              ? updateText(updates)!
              : t('Breeze {version} is out. Get it in Settings → Updates.', {
                  'version': updates.version,
                }),
          stays: const Duration(seconds: 8),
        );
      }
    });
  }
  if (kReleaseMode) updates.start();
}
