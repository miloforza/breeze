import 'package:flutter/foundation.dart';
import '../../src/json.dart';

/// A newer version found on GitHub.
class AppUpdate {
  final String version, notes, url, sha256;
  final int code, bytes;
  const AppUpdate({
    required this.version,
    this.code = 0,
    required this.url,
    required this.sha256,
    this.notes = '',
    this.bytes = 0,
  });
}

enum UpdatePhase { idle, waiting, downloading, ready, damaged, failed }

/// What an update may be downloaded over without asking. A cable is `wifi`.
enum UpdateNetwork { any, wifi, mobile }

/// The update Android is downloading or has finished, with Breeze open or not.
class UpdateStatus {
  final UpdatePhase phase;
  final String version;
  final double progress;

  /// Started by automatic updates, not by the listener.
  final bool quiet;
  const UpdateStatus([
    this.phase = UpdatePhase.idle,
    this.version = '',
    this.progress = 0,
    this.quiet = false,
  ]);

  bool get running =>
      phase == UpdatePhase.waiting || phase == UpdatePhase.downloading;

  /// Until there is the right connection; it can still be downloaded by hand.
  bool get waitsQuietly => quiet && phase == UpdatePhase.waiting;

  factory UpdateStatus.fromJson(Json j) => UpdateStatus(
    UpdatePhase.values.asNameMap()[j['phase']] ?? UpdatePhase.idle,
    '${j['version'] ?? ''}',
    ((j['progress'] as num?) ?? 0).toDouble().clamp(0, 1),
    j['quiet'] == true,
  );
}

/// Features only a phone host offers. Widgets show them when
/// `BreezeUiController.phone` is set, so desktop never sees them.
abstract interface class PhoneActions {
  /// Installed version, for example `0.7.0`.
  String get version;

  /// The beta installs next to Breeze and says so.
  bool get beta;

  /// Opens the camera and returns what a QR code said, or null if cancelled.
  /// [pairing] scans a sign-in code instead of a Together invite.
  Future<String?> scanQr({bool pairing = false});
  Future<void> share(String text);

  /// Opens the share sheet with a picture.
  Future<void> shareImage(String name, List<int> png);
  Future<void> openExternal(String url);

  /// Sends the app to the background, as Back does on Home.
  void moveToBack();

  /// System file pickers. Each returns null when the user cancels.
  Future<String?> pickBackup();
  Future<String?> saveFile(String name, String mime, List<int> bytes);
  Future<List<int>> backupCodesPdf(List<String> lines);

  /// Asks for the phone's own screen lock. Throws `no_lock` without one.
  Future<bool> authenticate(String reason);

  bool get lockScreenPlayer;
  Future<void> setLockScreenPlayer(bool enabled);
  Future<void> previewLockScreen();

  /// Missing Android permissions; only `overlay` so far.
  Set<String> get missingPermissions;
  Future<void> openPermission(String name);

  /// Audio kept from recent streaming; separate from downloads.
  Future<int> audioCacheBytes();
  Future<void> clearAudioCache();

  Future<AppUpdate?> checkUpdate();
  ValueListenable<UpdateStatus> get updateStatus;

  /// Downloads in the background, then opens Android's installer, or leaves a
  /// notification that does when Breeze is not on screen. A [quiet] download
  /// waits for its [network] and never opens the installer by itself; when it fails,
  /// the status goes back to idle.
  Future<void> startUpdate(
    AppUpdate update, {
    bool quiet = false,
    UpdateNetwork network = UpdateNetwork.any,
  });
  Future<void> cancelUpdate();
  Future<void> installUpdate();

  /// Sends a bug report and returns its reference code.
  Future<String> sendReport(Json report);

  /// What would be attached, already redacted, so the user can read it first.
  Future<Json> reportDetails();
}

/// The icons Breeze has on an iPhone; [id] is what the iOS project calls it.
enum AppIcon {
  glass('', 'Glass'),
  classic('AppIconClassic', 'Classic'),
  night('AppIconNight', 'Night'),
  frosted('AppIconFrosted', 'Frosted');

  const AppIcon(this.id, this.label);
  final String id, label;
}

/// An iPhone. iOS draws the lock-screen player and installs updates itself, so
/// Settings leaves those out.
abstract interface class ApplePhone implements PhoneActions {
  /// What the music comes out of. `port` is phone, wired, car, airplay or
  /// device, which is Bluetooth and everything else.
  ({String name, String port}) get output;

  /// Opens iOS's own list of headphones and speakers.
  Future<void> pickOutput();

  AppIcon get icon;

  /// Changes the icon on the Home Screen. Throws when iOS refuses.
  Future<void> setIcon(AppIcon icon);

  /// The first of these SF Symbols this iOS knows, as a white PNG.
  Future<Uint8List?> symbol(List<String> names);
}

extension PhoneName on PhoneActions {
  String get appName => beta ? 'Breeze Beta' : 'Breeze';
}
