import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import '../src/equalizer.dart';
import '../src/headset.dart';
import '../src/platform.dart';
import '../src/playback.dart';

/// Media3 (ExoPlayer) behind the shared [AudioEngine] contract. The native side
/// is `BreezeAudioEngine.kt`: two players for crossfade, Breeze's own DSP for
/// EQ / Deep Bass / Spatial Sound / normalization, and Android audio focus.
class AndroidAudioEngine
    implements
        AudioEngine,
        Equalizer,
        EngineControls,
        GaplessEngine,
        LiveTitles,
        ClipPlayer,
        EngineStats {
  final MethodChannel channel;
  final EventChannel _source;
  final _events = StreamController<AudioEvent>.broadcast();
  final _titles = StreamController<({int generation, String title})>.broadcast();
  @override
  Stream<({int generation, String title})> get liveTitles => _titles.stream;
  StreamSubscription<Object?>? _native;
  int _generation = 0, _failed = -1;
  bool _normalize = true, _disposed = false;
  Map<String, Object?> _fx = const {
    'bands': <int>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    'enabled': false,
    'bass': 0,
    'spatial': 'off',
  };

  /// Set while a pause only echoes a call or another app's audio, so Android
  /// may resume playback when the interruption ends.
  bool interrupted = false;

  AndroidAudioEngine({
    this.channel = const MethodChannel('app.melo.music/audio'),
    EventChannel events = const EventChannel('app.melo.music/audio-events'),
  }) : _source = events {
    _native = _source.receiveBroadcastStream().listen(_onEvent);
  }

  void _onEvent(Object? raw) {
    if (_disposed || raw is! Map) return;
    if (raw['output'] case final Map output) {
      final name = '${output['name'] ?? ''}';
      onOutput?.call(switch (output['kind']) {
        'speaker' => const AudioOutput.speakers(),
        'jack' => const AudioOutput.headphoneJack(),
        _ => name.isEmpty ? null : AudioOutput(name),
      });
      return;
    }
    if (raw case {'title': final String title, 'generation': final int id}) {
      return _titles.add((generation: id, title: title));
    }
    final signal = Signal.values.asNameMap()[raw['signal']];
    final generation = raw['generation'];
    if (signal == null || generation is! int) return;
    final ms = raw['ms'];
    if (signal == Signal.next) _generation = generation;
    _events.add(
      AudioEvent(generation, signal, ms is int ? Duration(milliseconds: ms) : null),
    );
  }

  Future<T?> _call<T>(String method, [Object? arguments]) async =>
      _disposed ? null : await channel.invokeMethod<T>(method, arguments);

  @override
  Stream<AudioEvent> get events => _events.stream;

  @override
  Future<void> open(
    AudioSource source,
    int generation,
    CancelToken token, {
    required Duration crossfade,
  }) async {
    if (token.isCancelled) return;
    _generation = generation;
    final opened = _call<String>('open', {
      'url': source.uri.toString(),
      'headers': source.headers,
      if (source.cacheKey.isNotEmpty) 'cacheKey': source.cacheKey,
      'generation': generation,
      'crossfadeMs': crossfade.inMilliseconds,
      if (source.live) 'live': true,
      if (source.live && source.mimeType.isNotEmpty)
        'mimeType': source.mimeType,
    });
    final result = await Future.any([
      opened,
      token.whenCancel.then((_) => 'cancelled'),
    ]);
    if (result == 'failed') _failed = generation;
  }

  @override
  Future<void> prepareNext(AudioSource? source, int generation) =>
      _call<void>('next', {
        if (source != null) ...{
          'url': source.uri.toString(),
          'headers': source.headers,
          if (source.cacheKey.isNotEmpty) 'cacheKey': source.cacheKey,
        },
        'generation': generation,
      });

  @override
  Future<AudioStats> stats() async {
    final j = await _call<Map<Object?, Object?>>('stats') ?? const {};
    int number(String key) => j[key] is int ? j[key]! as int : 0;
    final bands = _fx['bands'];
    return AudioStats(
      codec: '${j['codec'] ?? ''}'.replaceFirst('audio/', ''),
      filter: [
        if (_fx['enabled'] == true && bands is List && bands.any((b) => b != 0))
          'EQ',
        if (_fx['bass'] != 0) 'Deep Bass',
        if (_fx['spatial'] != 'off') 'Spatial',
        if (_normalize) 'Normalize',
      ].join(' + '),
      output: 'ExoPlayer',
      bitrate: number('bitrate') ~/ 1000,
      sampleRate: number('sampleRate'),
      channels: number('channels'),
    );
  }

  @override
  Future<void> play() async {
    interrupted = false;
    final generation = _generation;
    if (_failed == generation) {
      // The player only listens once this call returns; it then looks the
      // stream up again instead of giving up on one expired link.
      Timer.run(() {
        if (!_disposed) _events.add(AudioEvent(generation, Signal.failed));
      });
      return;
    }
    await _call<bool>('play');
  }

  @override
  Future<void> pause() async {
    final echo = interrupted;
    interrupted = false;
    await _call<void>('pause', {'interrupted': echo});
  }

  @override
  Future<void> seek(Duration position) =>
      _call<void>('seek', {'ms': position.inMilliseconds});

  @override
  Future<void> stop() => _call<void>('stop');

  @override
  Future<void> setVolume(double normalized) =>
      _call<void>('volume', {'value': normalized.clamp(0.0, 1.0)});

  @override
  Future<void> playClip(Uint8List sound, double volume) => _call<void>(
    'clip',
    {'sound': sound, 'volume': volume.clamp(0.0, 1.0)},
  );

  @override
  Future<void> stopClip() => _call<void>('clipStop');

  @override
  Future<void> setRate(double rate) =>
      _call<void>('speed', {'value': rate.clamp(0.5, 3.0)});

  @override
  Future<void> apply(
    List<int> gains, {
    required bool enabled,
    int bassBoost = 0,
    SpatialMode spatial = SpatialMode.off,
  }) {
    _fx = {
      'bands': gains,
      'enabled': enabled,
      'bass': bassBoost,
      'spatial': spatial.name,
    };
    return _sendFx();
  }

  Future<void> setNormalize(bool enabled) {
    _normalize = enabled;
    return _sendFx();
  }

  Future<void> _sendFx() => _call<void>('fx', {..._fx, 'normalize': _normalize});

  /// Called when Android moves the music to other speakers or headphones.
  void Function(AudioOutput? output)? onOutput;

  /// Starts [onOutput], beginning with the current one.
  Future<void> watchOutput() => _call<void>('watchOutput');

  Future<List<String>> outputs() async =>
      (await _call<List<Object?>>('outputs'))?.whereType<String>().toList() ??
      const [];

  /// Null follows Android's own routing.
  Future<void> selectOutput(String? name) => _call<void>('output', {'name': name});

  /// Whether played audio is kept (up to 512 MB); turning it off clears it.
  /// Recently streamed audio kept on disk. Never listed as a download.
  Future<int> cacheBytes() async => await channel.invokeMethod<int>('cacheSize') ?? 0;
  Future<void> clearCache() => _call<void>('cacheClear');
  Future<void> setCacheEnabled(bool enabled) =>
      _call<void>('cache', {'enabled': enabled});

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await _call<void>('dispose');
    _disposed = true;
    await _native?.cancel();
    await _events.close();
    await _titles.close();
  }
}
