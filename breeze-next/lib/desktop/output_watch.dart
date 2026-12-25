import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../src/headset.dart';
import '../src/json.dart';
import 'windows_output.dart';

/// Tells Breeze which speakers or headphones the PC is playing through.
abstract class OutputWatcher {
  final void Function(AudioOutput? output) onOutput;
  OutputWatcher(this.onOutput);

  /// Null where Breeze cannot tell; the Headset Profile then stays manual.
  static OutputWatcher? forPlatform(void Function(AudioOutput?) onOutput) =>
      Platform.isLinux
      ? PulseOutputWatcher(onOutput)
      : Platform.isWindows
      ? WindowsOutputWatcher(onOutput)
      : null;

  /// The device picked inside Breeze (libmpv's name), or null for the
  /// system's own choice.
  String? device;

  Future<void> start();

  /// Looks again now, for example after [device] changed.
  Future<void> refresh();
  void stop();
}

/// PipeWire and PulseAudio, through `pactl`.
class PulseOutputWatcher extends OutputWatcher {
  PulseOutputWatcher(super.onOutput);

  Process? _events;
  Timer? _soon;
  bool _stopped = false;

  static const _env = {'LC_ALL': 'C.UTF-8'};

  Future<String?> _pactl(List<String> args) async {
    final r = await Process.run(
      'pactl',
      args,
      environment: _env,
      stdoutEncoding: utf8,
    ).timeout(const Duration(seconds: 4));
    return r.exitCode == 0 ? r.stdout as String : null;
  }

  @override
  Future<void> start() async {
    try {
      final events = await Process.start('pactl', [
        'subscribe',
      ], environment: _env);
      if (_stopped) {
        events.kill();
        return;
      }
      _events = events;
      unawaited(events.stderr.drain<void>());
      events.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .where((l) => RegExp(' on (sink|server|card) ').hasMatch('$l '))
          // Moving the volume also lands here, many times a second.
          .listen(
            (_) => _soon ??= Timer(const Duration(milliseconds: 400), () {
              _soon = null;
              unawaited(refresh());
            }),
            onError: (Object _) {},
          );
    } catch (_) {
      return; // No pactl on this system.
    }
    await refresh();
  }

  @override
  Future<void> refresh() async {
    try {
      final sinks = await _pactl(['-f', 'json', 'list', 'sinks']);
      final chosen = device;
      final name = chosen == null || !chosen.contains('/')
          ? await _pactl(['get-default-sink'])
          : chosen.substring(chosen.indexOf('/') + 1);
      if (_stopped || sinks == null || name == null) return;
      onOutput(pulseOutput(jsonDecode(sinks), name.trim()));
    } catch (_) {
      // Ask again at the next change.
    }
  }

  @override
  void stop() {
    _stopped = true;
    _soon?.cancel();
    _events?.kill();
  }
}

/// Reads `pactl -f json list sinks`.
@visibleForTesting
AudioOutput? pulseOutput(Object? sinks, String name) {
  final sink = rows(sinks).where((s) => s['name'] == name).firstOrNull;
  if (sink == null) return null;
  final props = object(sink['properties']);
  final port = rows(
    sink['ports'],
  ).where((p) => p['name'] == sink['active_port']).firstOrNull;
  final type = '${port?['type'] ?? ''}'.toLowerCase();
  final bus = '${props['device.bus'] ?? ''}';
  final own = '${sink['description'] ?? ''}';
  if (bus == 'bluetooth' || bus == 'usb' || name.startsWith('bluez')) {
    final product = '${props['device.product.name'] ?? ''}';
    // Drivers and people both rename devices; use whichever is recognised.
    final known = [
      own,
      '${props['device.description'] ?? ''}',
      product,
    ].where((n) => matchHeadset(n).isNotEmpty).firstOrNull;
    return AudioOutput(known ?? (own.isEmpty ? name : own));
  }
  if (type.contains('headphone') || type.contains('headset')) {
    return const AudioOutput.headphoneJack();
  }
  // Older drivers keep one output and only change its port.
  if (type.contains('speaker') || type.isEmpty && bus == 'pci') {
    return const AudioOutput.speakers();
  }
  return AudioOutput(own.isEmpty ? name : own);
}

class WindowsOutputWatcher extends OutputWatcher {
  WindowsOutputWatcher(super.onOutput);

  Timer? _timer;

  @override
  Future<void> start() async {
    await refresh();
    _timer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(refresh()),
    );
  }

  @override
  Future<void> refresh() async {
    try {
      final chosen = device;
      onOutput(
        windowsOutput(
          chosen != null && chosen.startsWith('wasapi/')
              ? '{0.0.0.00000000}.${chosen.substring(7)}'
              : null,
        ),
      );
    } catch (_) {
      stop();
    }
  }

  @override
  void stop() => _timer?.cancel();
}
