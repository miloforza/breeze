import 'dart:async';
import 'dart:math' show pow;
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'equalizer.dart';
import 'platform.dart';
import 'playback.dart';

/// Native libmpv/media_kit adapter implementing [AudioEngine].
///
/// Two libmpv players alternate so a crossfade can overlap the outgoing and
/// incoming tracks. Only the active player publishes events. Volume, EQ
/// (`af` lavfi chain), playback rate and output device apply to both.
///
/// Without a crossfade the next track joins the active player's own playlist,
/// so libmpv decodes on into it and the sound never stops in between.
class MediaKitAudioEngine
    implements
        AudioEngine,
        Equalizer,
        EngineControls,
        GaplessEngine,
        LiveTitles,
        ClipPlayer,
        EngineStats {
  static bool _initialized = false;

  static void ensureInitialized() {
    if (_initialized) return;
    mk.MediaKit.ensureInitialized();
    _initialized = true;
  }

  final List<mk.Player> _players;
  final _events = StreamController<AudioEvent>.broadcast();
  final _titles = StreamController<({int generation, String title})>.broadcast();
  @override
  Stream<({int generation, String title})> get liveTitles => _titles.stream;

  /// Which players are on a radio station.
  final List<bool> _station = [false, false];
  final List<StreamSubscription<Object?>> _subs = [];
  final List<int> _generations = [0, 0];
  final List<bool> _loaded = [false, false];
  final List<bool> _opening = [false, false];
  int _active = 0;
  double _volume = 1;
  double _rate = 1;
  String _filter = '';

  /// How far each player turns its song down, in dB.
  final List<double> _levels = [0, 0];
  double _nextLevel = 0;
  bool _disposed = false;
  Timer? _fade;
  int? _fadingOut;
  Duration _pendingFade = Duration.zero;

  /// The track queued behind the current one: its place in the playlist.
  ({int player, int index, int generation})? _queued;

  /// Since the last change without a gap. libmpv still reports the end and the
  /// position of the old track for a moment.
  final Stopwatch _sinceNext = Stopwatch();
  static const _settling = Duration(seconds: 1);
  bool get _settled =>
      !_sinceNext.isRunning || _sinceNext.elapsed >= _settling;

  MediaKitAudioEngine({mk.Player? player, mk.Player? second})
    : _players = [player ?? _create(), second ?? _create()] {
    for (var i = 0; i < 2; i++) {
      final p = _players[i];
      _configureNative(p);
      bool live() => !_disposed && i == _active && _loaded[i];
      if (p.platform case final mk.NativePlayer native) {
        // What a radio station announces. Only stations have it, so nothing
        // wakes up for songs.
        unawaited(
          native
              .observeProperty('metadata/by-key/icy-title', (title) async {
                if (!live() || !_station[i]) return;
                _titles.add((generation: _generations[i], title: title));
              })
              .catchError((Object _) {}),
        );
      }
      _subs.add(
        p.stream.position.listen((pos) {
          if (!_settled && pos > const Duration(seconds: 3)) return;
          if (live()) _events.add(AudioEvent(_generations[i], Signal.position, pos));
        }),
      );
      _subs.add(
        p.stream.duration.listen((dur) {
          if (live() && dur > Duration.zero) {
            _events.add(AudioEvent(_generations[i], Signal.duration, dur));
          }
        }),
      );
      _subs.add(
        p.stream.buffering.listen((b) {
          if (live())
            _events.add(
              AudioEvent(_generations[i], b ? Signal.buffering : Signal.ready),
            );
        }),
      );
      _subs.add(
        p.stream.completed.listen((done) {
          if (!done || !live()) return;
          final generation = _generations[i];
          void ended() => _events.add(AudioEvent(generation, Signal.ended));
          if (_queued?.player != i && _settled) return ended();
          // The next track takes over in this very moment. If it does not,
          // this was the end after all.
          Timer(_settling, () {
            if (live() && generation == _generations[i] && p.state.completed) {
              _forgetNext();
              ended();
            }
          });
        }),
      );
      _subs.add(
        p.stream.playlist.listen((list) {
          final next = _queued;
          if (next == null || next.player != i || list.index != next.index) return;
          _queued = null;
          if (_levels[i] != _nextLevel) {
            _levels[i] = _nextLevel;
            // libmpv builds the filters again for every track, from this text.
            // A command to the running filter would be forgotten right then.
            if (levels) {
              unawaited(_filterPlayer(i).catchError((Object _) {}));
            }
          }
          if (!live()) return;
          _generations[i] = next.generation;
          _sinceNext
            ..reset()
            ..start();
          _events.add(AudioEvent(next.generation, Signal.next));
        }),
      );
      _subs.add(
        p.stream.error.listen((err) {
          final msg = err.trim();
          if (!live() || _opening[i] || msg.isEmpty) return;
          if (msg.contains('Failed to create file cache')) return;
          // Opening the queued track early went wrong; this one plays on, and
          // the next is then looked up again.
          if (_queued?.player == i) {
            final left = p.state.duration - p.state.position;
            _forgetNext();
            if (left > const Duration(seconds: 2)) return;
            _events.add(AudioEvent(_generations[i], Signal.ended));
            return;
          }
          _events.add(AudioEvent(_generations[i], Signal.failed));
        }),
      );
    }
  }

  static void _configureNative(mk.Player p) {
    final native = p.platform;
    if (native is! mk.NativePlayer) return;
    for (final (k, v) in const [
      ('vid', 'no'),
      ('ytdl', 'no'),
      ('cache', 'yes'),
      ('demuxer-readahead-secs', '20'),
      ('replaygain', 'no'),
      ('audio-client-name', 'Breeze'),
      // The output stays open between tracks, and the next one is opened
      // before the current one ends.
      ('gapless-audio', 'yes'),
      ('prefetch-playlist', 'yes'),
    ]) {
      unawaited(native.setProperty(k, v).catchError((Object _) {}));
    }
  }

  static mk.Player _create() => mk.Player(
    configuration: const mk.PlayerConfiguration(
      title: 'Breeze',
      osc: false,
      bufferSize: 4 * 1024 * 1024,
    ),
  );

  mk.Player get _player => _players[_active];

  @override
  Stream<AudioEvent> get events => _events.stream;

  double get volume => _volume;

  /// What libmpv has to be told so that [share] of the signal is heard. It
  /// cubes its volume: told 29, it lets a fortieth through, which is silence
  /// on a laptop. Android's player takes the share as it is.
  static double mpvVolume(double share) =>
      100 * pow(share.clamp(0.0, 1.0), 1 / 3).toDouble();

  /// Volume from 0.0 to 1.0: the share of the signal that is heard.
  @override
  Future<void> setVolume(double normalized) async {
    if (_disposed) return;
    _volume = normalized.clamp(0.0, 1.0);
    if (_fade == null) await _player.setVolume(mpvVolume(_volume));
  }

  /// Playback speed, used for podcasts (0.5x – 3x).
  @override
  Future<void> setRate(double rate) async {
    if (_disposed) return;
    _rate = rate.clamp(0.5, 3.0);
    for (final p in _players) {
      await p.setRate(_rate);
    }
  }

  double get rate => _rate;

  /// Output devices reported by libmpv (`auto` first).
  List<mk.AudioDevice> get audioDevices => _players.first.state.audioDevices;
  Stream<List<mk.AudioDevice>> get audioDeviceChanges =>
      _players.first.stream.audioDevices;
  mk.AudioDevice get audioDevice => _players.first.state.audioDevice;

  Future<void> setAudioDevice(mk.AudioDevice device) async {
    if (_disposed) return;
    for (final p in _players) {
      await p.setAudioDevice(device);
    }
  }

  /// Applies the ten-band EQ, Deep Bass shelf, and Spatial Sound chain as a
  /// libmpv `af` lavfi filter.
  @override
  Future<void> apply(
    List<int> bands, {
    required bool enabled,
    int bassBoost = 0,
    SpatialMode spatial = SpatialMode.off,
  }) async {
    if (_disposed) return;
    _filter = mpvEqualizerFilter(
      bands,
      enabled: enabled,
      bassBoost: bassBoost,
      spatial: spatial,
    );
    await refilter();
  }

  /// Whether songs are brought to one level before any effect. What is turned
  /// down first leaves the effects room, so the limiter has nothing to squash.
  bool get levels => _leveling;
  bool _leveling = true;

  /// "Volume normalization" in Settings.
  Future<void> setNormalize(bool on) async {
    if (_leveling == on) return;
    _leveling = on;
    await refilter();
  }

  /// How many dB above YouTube's normal level songs may stay. That level is
  /// too quiet for the speakers of a laptop, even at full volume.
  double get allowance => 5;

  /// How many dB to turn [source] down. Loud songs come down to YouTube's
  /// normal level plus [allowance]; quiet ones stay as they are, since lifting
  /// them could overload the loudest moments.
  static double levelOf(AudioSource source, {double allowance = 0}) {
    if (source.loudness case final over?) {
      return -(over - allowance).clamp(0.0, 14.0);
    }
    // Podcasts are quiet as published. Stations and older downloads do not
    // tell how loud they are; most music is about this much too loud.
    final podcast = source.client.isEmpty && !source.live;
    return podcast ? 0 : -(6 - allowance).clamp(0.0, 6.0);
  }

  String _gain(int i) => '${_levels[i].toStringAsFixed(2)}dB';

  /// What player [i] puts its sound through.
  String chainOf(int i) => [
    if (levels) '@level:lavfi=[volume=${_gain(i)}]',
    if (_filter.isNotEmpty) _filter,
  ].join(',');

  Future<void> refilter() async {
    for (var i = 0; i < _players.length; i++) {
      await _filterPlayer(i);
    }
  }

  Future<void> _filterPlayer(int i) async {
    final native = _players[i].platform;
    if (_disposed || native is! mk.NativePlayer) return;
    await native.setProperty('af', chainOf(i));
  }

  String get filter => _filter;

  /// The `af` chain libmpv actually holds on the active player (diagnostics).
  Future<String> activeFilter() async {
    final native = _player.platform;
    return native is mk.NativePlayer ? native.getProperty('af') : '';
  }

  @override
  Future<AudioStats> stats() async {
    final native = _player.platform, params = _player.state.audioParams;
    if (_disposed || native is! mk.NativePlayer) return const AudioStats();
    Future<String> read(String name) =>
        native.getProperty(name).catchError((Object _) => '');
    final bitrate = double.tryParse(await read('audio-bitrate')) ?? 0;
    return AudioStats(
      codec: await read('audio-codec-name'),
      filter: await read('af'),
      output: await read('current-ao'),
      bitrate: (bitrate / 1000).round(),
      sampleRate:
          int.tryParse(await read('audio-params/samplerate')) ??
          params.sampleRate ??
          0,
      channels: params.channelCount ?? 0,
    );
  }

  @override
  Future<void> open(
    AudioSource source,
    int generation,
    CancelToken token, {
    required Duration crossfade,
  }) async {
    if (_disposed || token.isCancelled) return;
    _cancelFade();
    _forgetNext();
    final overlap =
        crossfade > Duration.zero && _loaded[_active] && _player.state.playing;
    if (overlap) {
      _fadingOut = _active;
      _active = 1 - _active;
      _pendingFade = crossfade;
    } else {
      _pendingFade = Duration.zero;
    }
    final i = _active;
    _generations[i] = generation;
    _loaded[i] = true;
    _station[i] = source.live;
    _opening[i] = true;
    _sinceNext.stop();
    final p = _players[i];
    // Subscribe before open() so an instant duration or error event is never
    // missed. Cap the wait at 5 s so a stalled stream recovers rapidly instead
    // of hanging playback startup.
    final ready = Completer<bool>();
    final durSub = p.stream.duration.listen((d) {
      if (d > Duration.zero && !ready.isCompleted) ready.complete(true);
    });
    // A station never tells a length, but it does start to sound.
    final liveSub = source.live
        ? p.stream.audioParams.listen((a) {
            if ((a.sampleRate ?? 0) > 0 && !ready.isCompleted) {
              ready.complete(true);
            }
          })
        : null;
    final errSub = p.stream.error.listen((err) {
      final msg = err.trim();
      if (msg.isNotEmpty &&
          !msg.contains('Failed to create file cache') &&
          !ready.isCompleted) {
        ready.complete(false);
      }
    });
    try {
      await p.setVolume(overlap ? 0 : mpvVolume(_volume));
      final level = levelOf(source, allowance: allowance);
      if (_levels[i] != level) {
        _levels[i] = level;
        if (levels) await _filterPlayer(i);
      }
      await p.open(
        mk.Media(
          source.uri.toString(),
          httpHeaders: source.headers.isEmpty ? null : source.headers,
        ),
        play: false,
      );
      if (p.state.duration <= Duration.zero &&
          !ready.isCompleted &&
          !token.isCancelled) {
        await Future.any<Object?>([
          ready.future,
          token.whenCancel,
          Future<void>.delayed(const Duration(seconds: 5)),
        ]).catchError((Object _) => null);
      }
    } finally {
      _opening[i] = false;
      await durSub.cancel();
      await liveSub?.cancel();
      await errSub.cancel();
    }
    if (_disposed || token.isCancelled || i != _active) {
      if (i == _active) {
        await p.stop();
        _loaded[i] = false;
      }
      if (overlap) await _stopOutgoing();
      return;
    }
    if (ready.isCompleted && !(await ready.future)) {
      _events.add(AudioEvent(generation, Signal.failed));
      return;
    }
    if (!source.live && p.state.duration > Duration.zero) {
      _events.add(AudioEvent(generation, Signal.duration, p.state.duration));
    }
    _events.add(AudioEvent(generation, Signal.ready));
  }

  @override
  Future<void> prepareNext(AudioSource? source, int generation) async {
    if (_disposed) return;
    _forgetNext();
    final i = _active, p = _players[i];
    if (source == null || !_loaded[i] || _opening[i] || _fadingOut != null) {
      return;
    }
    // Prefetching starts before media_kit can set headers for one file. Both
    // tracks come from the same kind of source, so these fit both.
    final native = p.platform;
    if (source.headers.isNotEmpty && native is mk.NativePlayer) {
      final agent = source.headers.entries
          .where((h) => h.key.toLowerCase() == 'user-agent')
          .firstOrNull;
      if (agent != null) await native.setProperty('user-agent', agent.value);
    }
    if (_disposed || i != _active || !_loaded[i]) return;
    _queued = (
      player: i,
      index: p.state.playlist.medias.length,
      generation: generation,
    );
    _nextLevel = levelOf(source, allowance: allowance);
    await p.add(
      mk.Media(
        source.uri.toString(),
        httpHeaders: source.headers.isEmpty ? null : source.headers,
      ),
    );
  }

  /// Takes a queued track out of the playlist, unless it plays already.
  void _forgetNext() {
    final next = _queued;
    _queued = null;
    if (next == null || _disposed) return;
    final p = _players[next.player];
    if (p.state.playlist.medias.length > next.index &&
        p.state.playlist.index != next.index) {
      unawaited(p.remove(next.index).catchError((Object _) {}));
    }
  }

  @override
  Future<void> play() async {
    if (_disposed || !_loaded[_active]) return;
    await _player.play();
    if (_pendingFade > Duration.zero && _fadingOut != null) {
      _startFade(_pendingFade);
      _pendingFade = Duration.zero;
    }
  }

  void _startFade(Duration length) {
    final incoming = _players[_active];
    final outgoing = _players[_fadingOut!];
    const step = Duration(milliseconds: 50);
    final total = (length.inMilliseconds / step.inMilliseconds).ceil();
    var n = 0;
    _fade = Timer.periodic(step, (t) {
      if (_disposed) return t.cancel();
      n++;
      final k = (n / total).clamp(0.0, 1.0);
      unawaited(incoming.setVolume(mpvVolume(_volume * k)));
      unawaited(outgoing.setVolume(mpvVolume(_volume * (1 - k))));
      if (n >= total) {
        t.cancel();
        _fade = null;
        unawaited(_stopOutgoing());
      }
    });
  }

  void _cancelFade() {
    if (_fade == null && _fadingOut == null) return;
    _fade?.cancel();
    _fade = null;
    unawaited(_stopOutgoing());
    if (!_disposed) unawaited(_player.setVolume(mpvVolume(_volume)));
  }

  Future<void> _stopOutgoing() async {
    final i = _fadingOut;
    _fadingOut = null;
    if (i == null || i == _active || _disposed) return;
    _loaded[i] = false;
    await _players[i].stop();
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    _pendingFade = Duration.zero;
    _cancelFade();
    if (!_loaded[_active]) return;
    await _player.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed || !_loaded[_active]) return;
    await _player.seek(position);
  }

  @override
  Future<void> stop() async {
    _pendingFade = Duration.zero;
    _fade?.cancel();
    _fade = null;
    _queued = null;
    if (_disposed) return;
    final outgoing = _fadingOut;
    _fadingOut = null;
    for (final i in {_active, ?outgoing}) {
      _loaded[i] = false;
      await _players[i].stop();
    }
    await _player.setVolume(mpvVolume(_volume));
  }

  mk.Player? _clip;

  @override
  Future<void> playClip(Uint8List sound, double volume) async {
    await stopClip();
    if (_disposed) return;
    final p = _clip = _create();
    _configureNative(p);
    await p.setAudioDevice(_player.state.audioDevice);
    await p.setVolume(mpvVolume(volume));
    final heard = p.stream.position.firstWhere((at) => at > Duration.zero);
    await p.open(await mk.Media.memory(sound));
    await heard.timeout(
      const Duration(seconds: 2),
      onTimeout: () => Duration.zero,
    );
  }

  @override
  Future<void> stopClip() async {
    final p = _clip;
    _clip = null;
    await p?.dispose();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopClip();
    _fade?.cancel();
    _loaded.fillRange(0, 2, false);
    for (final s in _subs) {
      await s.cancel();
    }
    await _events.close();
    await _titles.close();
    for (final p in _players) {
      await p.dispose();
    }
  }
}
