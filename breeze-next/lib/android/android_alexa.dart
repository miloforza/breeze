import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../src/alexa.dart';

/// Keeps Breeze reachable for Alexa with the screen off. The native half is
/// `AlexaService.kt`.
class AndroidAlexa implements AlexaKeeper {
  const AndroidAlexa();
  static const _channel = MethodChannel('app.melo.music/host');

  /// Connects, and has Android keep Breeze alive for as long as [link] is
  /// paired.
  static Future<void> follow(AlexaLink link) async {
    bool? kept;
    var asked = false;
    void keep() {
      if (link.paired == kept) return;
      kept = link.paired;
      _channel.invokeMethod<void>('alexa.keep', kept).ignore();
      // Shows that Breeze is on. It works without the notification too.
      // Asked once: the question itself makes Breeze resume.
      if (link.paired && !asked) {
        asked = true;
        _channel
            .invokeMethod<bool>('requestNotifications')
            .catchError((Object _) => asked = false)
            .ignore();
      }
    }

    link.addListener(keep);
    AppLifecycleListener(
      onResume: () {
        // Android can turn a start in the background down, but not this one.
        kept = null;
        keep();
        link.wake();
      },
    );
    await link.start().catchError((Object _) {});
    keep();
  }

  /// Waits until Breeze has a window to draw in.
  static Future<void> onScreen() async {
    bool ready() =>
        PlatformDispatcher.instance.implicitView?.physicalSize.isEmpty == false;
    if (ready()) return;
    final seen = Completer<void>();
    final watch = _Metrics(() {
      if (ready() && !seen.isCompleted) seen.complete();
    });
    WidgetsBinding.instance.addObserver(watch);
    await seen.future;
    WidgetsBinding.instance.removeObserver(watch);
  }

  @override
  Future<AlexaPower> power() async {
    final j =
        await _channel.invokeMapMethod<String, Object?>('alexa.status') ??
        const {};
    return AlexaPower(
      running: j['running'] == true,
      unrestricted: j['unrestricted'] == true,
      xiaomi: j['xiaomi'] == true,
      exits: [
        for (final e in (j['exits'] as List? ?? const []).cast<Map>())
          AlexaExit(
            DateTime.fromMillisecondsSinceEpoch(e['at'] as int),
            e['reason'] as int,
            status: e['status'] as int,
            text: '${e['text']}',
          ),
      ],
    );
  }

  @override
  Future<void> open(String page) =>
      _channel.invokeMethod<void>('alexa.settings', page);
}

class _Metrics with WidgetsBindingObserver {
  final VoidCallback changed;
  _Metrics(this.changed);
  @override
  void didChangeMetrics() => changed();
}
