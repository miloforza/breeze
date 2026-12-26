import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import '../desktop/desktop_app.dart';
import '../desktop/downloads.dart';
import '../desktop/keyring_vault.dart';
import '../src/alexa.dart';
import '../src/alexa_taste.dart';
import '../src/catalog.dart';
import '../src/old_app.dart';
import '../src/platform.dart';
import '../src/playback.dart';
import '../src/storage.dart';
import '../src/youtube_extractor.dart';
import '../ui/theme/liquid_glass.dart';
import '../ui/shells/breeze_app.dart';
import '../ui/state/phone_updates.dart';
import 'android_alexa.dart';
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
  final brought = await _bringOldApp(vault);
  final locale = PlatformDispatcher.instance.locale;
  final app = await DesktopBreeze.boot(
    dataDir: await getApplicationSupportDirectory(),
    engine: engine,
    vault: vault,
    host: host,
    mediaControls: false,
    systemLanguage: locale.languageCode == 'pt' ? 'pt-BR' : 'en',
  );
  var putOff = await app.db.state('update');
  final updates = PhoneUpdates(
    phone: host,
    remembered: () => putOff,
    remember: (value) {
      putOff = value;
      app.db.saveState('update', value).ignore();
    },
  );
  app.ui.phoneUpdates = updates;
  if (alexaAddress.isNotEmpty) {
    final finder = AlexaFinder(
      app.catalog,
      InnerTubeExtractor(
        null,
        const Duration(seconds: 2),
        InternetAddressType.IPv4,
      ).call,
      taste: app.alexaTaste.call,
    );
    final alexa = AlexaLink(
      server: Uri.parse(alexaAddress),
      vault: vault,
      keeper: const AndroidAlexa(),
      find: finder.call,
      link: finder.link,
      related: (seed) async =>
          app.extras.allowed(await app.catalog.radio(seed)),
      plays: AlexaPlays(app.heardElsewhere),
    );
    app.ui.alexa = alexa;
    unawaited(AndroidAlexa.follow(alexa));
  }
  if (!brought) await OldAppImport.startedWithout(app.db, app.ui.settingsJson);
  // Android may have started Breeze only to listen for Alexa.
  if (alexaAddress.isNotEmpty) await AndroidAlexa.onScreen();
  app.ui
    ..playOpening()
    ..offerNews();
  await LiquidGlass.load();
  runApp(BreezeApp(controller: app.ui));
  if (kReleaseMode) {
    updates.start();
    // Android often keeps Breeze running, so coming back counts as opening.
    AppLifecycleListener(onResume: updates.look);
  }
}

/// On the first start after updating from Breeze 0.6: takes over its library,
/// settings, sign-in and downloads. When that fails (false) the app opens
/// anyway, and the next start tries again.
Future<bool> _bringOldApp(SecureStorage vault) async {
  const channel = MethodChannel('app.melo.music/host');
  BreezeDb? db;
  try {
    if (await channel.invokeMethod<bool>('oldApp.present') != true) return true;
    final files = await getApplicationSupportDirectory();
    db = BreezeDb(NativeDatabase(File('${files.path}/breeze.db')));
    final import = OldAppImport(db: db, vault: vault, files: files);
    if (!await import.needed) return true;
    final old = await channel.invokeMethod<Map<Object?, Object?>>(
      'oldApp.read',
    );
    if (old == null) throw StateError('The old storage did not open');
    Map<String, String> texts(Object? map) => {
      for (final e in (map as Map? ?? const {}).entries)
        '${e.key}': '${e.value}',
    };
    final result = await import.run(
      OldAppData(
        web: texts(old['web']),
        account: texts(old['account']),
        codes: {
          for (final e in (old['codes'] as Map? ?? const {}).entries)
            '${e.key}': [for (final code in e.value as List) '$code'],
        },
      ),
    );
    if (old['lockScreenPlayer'] == false) {
      await channel.invokeMethod<void>('lockScreenPlayer', false);
    }
    await channel.invokeMethod<void>('oldApp.done');
    debugPrint('BreezeUpdate from 0.6: $result');
    return true;
  } catch (error) {
    // Only the kind of failure: the text could hold parts of the library.
    debugPrint('BreezeUpdate from 0.6 failed: ${error.runtimeType}');
    return false;
  } finally {
    await db?.close();
  }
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
