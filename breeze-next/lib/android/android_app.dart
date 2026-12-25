import 'dart:io';
import 'dart:ui' show PlatformDispatcher;
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import '../desktop/desktop_app.dart';
import '../desktop/downloads.dart';
import '../desktop/keyring_vault.dart';
import '../src/catalog.dart';
import '../src/playback.dart';
import '../src/storage.dart';
import '../src/youtube_extractor.dart';
import '../ui/theme/liquid_glass.dart';
import '../ui/shells/breeze_app.dart';
import 'android_engine.dart';
import 'android_host.dart';

/// The phone app: the same core and UI as desktop, on Android's own player.
/// media_kit is never initialised here; its Android build has no EQ filters.
Future<void> runBreezeAndroid() async {
  final engine = AndroidAudioEngine();
  // Tokens stay in Android Keystore; there is no plain-file fallback.
  const vault = SystemKeyring();
  final host = await AndroidHost.create(
    engine: engine,
    vault: vault,
    cacheDir: await getTemporaryDirectory(),
  );
  final locale = PlatformDispatcher.instance.locale;
  final app = await DesktopBreeze.boot(
    dataDir: await getApplicationSupportDirectory(),
    engine: engine,
    vault: vault,
    host: host,
    mediaControls: false,
    systemLanguage: locale.languageCode == 'pt' ? 'pt-BR' : 'en',
  );
  app.ui.playOpening();
  await LiquidGlass.load();
  runApp(BreezeApp(controller: app.ui));
}

/// Finishes queued downloads after Android closed the app. Opening Breeze ends
/// this engine; partial files stay and the app continues them.
Future<void> runDownloadWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.melo.music/host');
  final data = await getApplicationSupportDirectory();
  final db = BreezeDb(
    NativeDatabase.createInBackground(File('${data.path}/breeze.db')),
  );
  final settings = await db.state('settings') ?? const {};
  final wifiOnly = settings['wifiOnlyDownloads'] != false;
  final downloads = DownloadManager(
    db: db,
    http: Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
      ),
    ),
    network: StreamResolver(InnerTubeExtractor().call),
    files: LocalOfflineFiles(Directory('${data.path}/downloads')),
    quality: () =>
        Quality.values.asNameMap()[settings['quality']] ?? Quality.high,
    gate: () => AndroidHost.networkBlock(wifiOnly: wifiOnly),
    onState: (entry, {progress, problem = '', removed = false}) {},
  );
  await downloads.restore(start: false);
  channel.setMethodCallHandler((call) async {
    if (call.method == 'downloads.drain') return downloads.drain();
    if (call.method == 'downloads.pause') downloads.suspend();
    return null;
  });
  await channel.invokeMethod<Object?>('ready', {'controls': false});
}
