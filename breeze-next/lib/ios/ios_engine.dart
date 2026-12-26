import 'dart:async';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as mk;
import '../src/media_kit_engine.dart';

/// The desktop's libmpv engine on an iPhone. iOS only lets an app sound with
/// the screen locked while its audio session is on, so that comes first.
class IosAudioEngine extends MediaKitAudioEngine {
  static const _channel = MethodChannel('app.melo.music/host');

  /// media_kit's libmpv has no sound output for the [simulator], where nothing
  /// would ever play. There it keeps time in silence instead.
  IosAudioEngine({bool simulator = false})
    : super(
        player: simulator ? _silent() : null,
        second: simulator ? _silent() : null,
      );

  /// Songs come down to YouTube's normal level, as they always did here.
  @override
  double get allowance => 0;

  static mk.Player _silent() {
    final player = mk.Player(
      configuration: const mk.PlayerConfiguration(osc: false),
    );
    if (player.platform case final mk.NativePlayer native) {
      unawaited(native.setProperty('ao', 'null'));
    }
    return player;
  }

  @override
  Future<void> play() async {
    try {
      await _channel.invokeMethod<void>('session.start');
    } on PlatformException {
      // A phone call holds the audio. The player still knows what to do once
      // iOS hands it back.
    }
    await super.play();
  }
}
