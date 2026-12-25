import 'package:flutter/foundation.dart';
import 'dart:ui' show Offset;

/// What Breeze's own window buttons can do. Null on phones, where there is no
/// window. Notifies when [maximized] or [focused] changes.
abstract interface class WindowActions implements Listenable {
  bool get maximized;
  bool get focused;

  /// Whether Breeze rounds the window itself; Windows 11 already does.
  bool get roundCorners;

  void minimize();
  void toggleMaximize();
  void startDrag();
  void showMenu(Offset position);
  Future<void> close();
}
