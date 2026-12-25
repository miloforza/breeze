import 'dart:io' show Platform;
import 'dart:math' show min;
import 'package:flutter/widgets.dart';

/// Whether Breeze has a screen to itself, as in the Steam Deck's Game Mode:
/// then it shows the layout of a television. linux/runner/my_application.cc
/// decides the same way. `BREEZE_BIG_SCREEN=1` asks for it anywhere on Linux,
/// `0` never wants it.
bool onBigScreen([Map<String, String>? environment]) {
  if (environment == null && !Platform.isLinux) return false;
  final env = environment ?? Platform.environment;
  if (env['BREEZE_BIG_SCREEN'] case final asked? when asked.isNotEmpty) {
    return asked != '0';
  }
  return (env['GAMESCOPE_WAYLAND_DISPLAY'] ?? '').isNotEmpty ||
      env['XDG_CURRENT_DESKTOP'] == 'gamescope';
}

/// Enlarges [child] until the picture has the size every television reports,
/// about 960 × 540, for which its layout is drawn.
class BigScreen extends StatelessWidget {
  final Widget child;
  const BigScreen({super.key, required this.child});

  static double scaleFor(Size screen) =>
      screen.isEmpty ? 1 : min(screen.width / 960, screen.height / 540);

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context), scale = scaleFor(media.size);
    return FittedBox(
      child: SizedBox.fromSize(
        size: media.size / scale,
        child: MediaQuery(
          data: media.copyWith(
            size: media.size / scale,
            devicePixelRatio: media.devicePixelRatio * scale,
            padding: media.padding / scale,
            viewPadding: media.viewPadding / scale,
            viewInsets: media.viewInsets / scale,
          ),
          child: child,
        ),
      ),
    );
  }
}
