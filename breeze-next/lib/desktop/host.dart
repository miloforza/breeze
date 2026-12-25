import '../src/platform.dart';
import '../ui/components/moving_cover.dart';
import 'desktop_app.dart';
import 'downloads.dart';

/// What a phone does differently from the desktop defaults in [DesktopBreeze].
abstract interface class BreezeHost {
  /// Shown to other devices in Play On and in the account's device list.
  String get deviceName;

  /// The Breeze Cloud platform id, for example `android`.
  String get platform;

  /// The app's own version, for example `0.7.0`.
  String get version;

  /// Name used in Together rooms when the profile has none.
  String get displayName;

  /// Runs on a TV, known before [attach].
  bool get television;

  /// Shows a moving cover, or null where that is not possible.
  MovingCoverView? get movingCover;

  Future<DownloadBlock> downloadGate({required bool wifiOnly});

  /// New downloads are waiting: ask the system to keep them running.
  void downloadsQueued({required bool wifiOnly});
  void downloadChanged(Download entry, double? progress);

  Future<String?> pickImage();
  Future<void> selectOutput(String name);

  /// Called once everything else is wired, and before it is torn down.
  Future<void> attach(DesktopBreeze app);
  Future<void> detach();
}
