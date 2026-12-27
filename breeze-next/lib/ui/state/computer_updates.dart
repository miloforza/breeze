import 'package:flutter/foundation.dart';

enum ComputerUpdatePhase {
  idle,
  checking,
  upToDate,
  checkFailed,
  available,
  downloading,

  /// Verified and waiting for Breeze to restart.
  ready,

  /// The system is replacing its package, after asking for a password.
  installing,
  damaged,
  failed,

  /// Downloaded, but the system would not install it: get it by hand.
  notInstalled,
}

/// Updates for Breeze on Windows and Linux. Phones have their own
/// (`PhoneActions`); `BreezeUiController.updates` is null there.
abstract class ComputerUpdates extends ChangeNotifier {
  ComputerUpdatePhase get phase;

  /// The newer version, or empty while none is known.
  String get version;
  double get progress;

  /// Whether Breeze can put the new version in place itself. Otherwise
  /// [update] opens the download.
  bool get installsItself;

  /// Whether a new version is downloaded without asking, so that only the
  /// restart is left. Means nothing where Breeze does not install itself.
  bool get automatic;
  set automatic(bool value);

  /// Whether [restart] opens Breeze again. In the Steam Deck's Game Mode it
  /// only closes, because Steam has to start it.
  bool get reopens;

  /// Whether the notice should show; Settings always tells.
  bool get noticed;

  Future<void> check();
  Future<void> update();
  void cancel();
  void later();
  Future<void> restart();
}
