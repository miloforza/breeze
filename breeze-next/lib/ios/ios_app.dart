import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import '../desktop/desktop_app.dart';
import '../desktop/keyring_vault.dart';
import '../src/media_kit_engine.dart';
import '../ui/shells/breeze_app.dart';
import '../ui/theme/liquid_glass.dart';
import 'ios_engine.dart';
import 'ios_host.dart';

/// The iPhone app: the same core and UI as Android and desktop, on the
/// desktop's libmpv player.
Future<void> runBreezeIos() async {
  MediaKitAudioEngine.ensureInitialized();
  // Room for about fifty large covers.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;
  // Tokens stay in this iPhone's Keychain. Music plays on with the screen
  // locked, so they must be readable then too.
  const vault = SystemKeyring(
    FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
      ),
    ),
  );
  final host = await IosHost.create(
    vault: vault,
    cacheDir: await getTemporaryDirectory(),
  );
  final locale = PlatformDispatcher.instance.locale;
  final app = await DesktopBreeze.boot(
    dataDir: await getApplicationSupportDirectory(),
    engine: IosAudioEngine(simulator: host.simulator),
    vault: vault,
    host: host,
    mediaControls: false,
    systemLanguage: locale.languageCode == 'pt' ? 'pt-BR' : 'en',
  );
  app.ui
    ..playOpening()
    ..offerNews();
  await LiquidGlass.load();
  runApp(BreezeApp(controller: app.ui));
}
