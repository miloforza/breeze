import 'dart:async';
import 'package:dio/dio.dart';
import 'models.dart';

enum Quality {
  low(64),
  medium(96),
  high(160),
  ultra(0x7fffffff);

  final int cap;
  const Quality(this.cap);
}

class AudioSource {
  final Uri uri;
  final int bitrate;
  final bool fallback;
  final String label;

  /// Request headers the stream host expects (for example yt-dlp's
  /// `http_headers`). Empty for local files and podcasts.
  final Map<String, String> headers;

  /// Identifies the exact encoding across signed links, so an engine can
  /// reuse audio it already streamed. Empty when it must not be cached.
  final String cacheKey;

  /// For Stats for Nerds; empty or 0 when unknown. [client] is the YouTube
  /// client the stream was issued to, or `offline`.
  final String mimeType, client;
  final int sampleRate, channels, itag;

  /// How many dB louder than its normal level YouTube finds this song, or
  /// null when nobody told.
  final double? loudness;

  /// A stream without an end: it is not waited for to tell its length.
  final bool live;
  const AudioSource(
    this.uri, {
    this.live = false,
    this.loudness,
    this.mimeType = '',
    this.client = '',
    this.sampleRate = 0,
    this.channels = 0,
    this.itag = 0,
    this.bitrate = 0,
    this.fallback = false,
    this.label = '',
    this.headers = const {},
    this.cacheKey = '',
  });
}

abstract interface class SourceResolver {
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  });
}

/// [next] means a track readied by [GaplessEngine] has started by itself; its
/// event carries the new generation.
enum Signal { position, duration, buffering, ready, ended, failed, next }

class AudioEvent {
  final int generation;
  final Signal signal;
  final Duration? position;
  const AudioEvent(this.generation, this.signal, [this.position]);
}

/// open prepares a paused source. Events carry the generation passed to open.
/// A backend must abort pending preparation on cancellation.
abstract interface class AudioEngine {
  Stream<AudioEvent> get events;
  Future<void> open(
    AudioSource source,
    int generation,
    CancelToken token, {
    required Duration crossfade,
  });
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

/// An engine that can go from one track to the next without any silence.
abstract interface class GaplessEngine {
  /// Queues [source] behind the current track. It starts as [generation] in
  /// the moment the current one ends. Null takes a queued track out again.
  Future<void> prepareNext(AudioSource? source, int generation);
}

/// An engine that reads what a radio station says it is playing.
abstract interface class LiveTitles {
  Stream<({int generation, String title})> get liveTitles;
}

/// What the engine really does with the current track, for Stats for Nerds.
/// Unknown values are empty or 0.
class AudioStats {
  final String codec, filter, output;
  final int bitrate, sampleRate, channels;
  const AudioStats({
    this.codec = '',
    this.filter = '',
    this.output = '',
    this.bitrate = 0,
    this.sampleRate = 0,
    this.channels = 0,
  });
}

abstract interface class EngineStats {
  Future<AudioStats> stats();
}

/// YouTube has the song but does not hand it out to Breeze. Asking again
/// changes nothing.
class NotPlayable implements Exception {
  final String reason;

  /// Only for now: YouTube has had too many requests from this connection.
  /// Every further one makes it last longer.
  final bool forNow;
  const NotPlayable(this.reason, {this.forNow = false});
  @override
  String toString() => 'Not playable: $reason';
}

/// The track that waits behind the current one.
class _Next {
  final Track track;
  final Quality quality;
  final int generation;
  AudioSource? source;
  Duration duration = Duration.zero;
  bool started = false, failed = false;
  _Next(this.track, this.quality, this.generation);
}

enum Phase {
  idle,
  resolving,
  preparing,
  playing,
  paused,
  buffering,
  recovering,
  ended,
  failed,
}

class PlaybackState {
  final Phase phase;
  final Track? track;
  final Duration position;
  final Duration duration;
  final AudioSource? source;
  final bool playIntent;
  final Object? error;

  /// The song or show a radio station announces right now, or empty.
  final String liveTitle;
  const PlaybackState(
    this.phase,
    this.track,
    this.position,
    this.source,
    this.playIntent, [
    this.error,
    this.duration = Duration.zero,
    this.liveTitle = '',
  ]);
}

class Player {
  final AudioEngine engine;
  final SourceResolver resolver;
  final Duration stallTimeout;
  /// A seek that produces no position for this long is treated as stuck
  /// (libmpv can hang seeking far ahead in a remote stream); recovery
  /// reopens a fresh source at the target.
  final Duration seekTimeout;
  Duration crossfade = Duration.zero;
  Quality quality = Quality.high;
  final _states = StreamController<PlaybackState>.broadcast();
  late final StreamSubscription<AudioEvent> _events;
  StreamSubscription<Object?>? _titles;
  String _title = '';
  static final _ends = RegExp(r'^[\s\-–]+|[\s\-–]+$');
  static final _links = RegExp(r'https?://\S+');
  bool get _live => _track?.live ?? false;
  Stream<PlaybackState> get states => _states.stream;
  PlaybackState state = const PlaybackState(
    Phase.idle,
    null,
    Duration.zero,
    null,
    false,
  );
  int _generation = 0, _issued = 0, _attempts = 0;
  _Next? _next;
  CancelToken _token = CancelToken();
  Timer? _stall, _sleep;
  bool _picked = false;

  /// Whether the listener asked for this very song, instead of the queue
  /// having come to it.
  bool get picked => _picked;
  bool _intent = false, _disposed = false, _ready = false, _sleepAtEnd = false;
  Track? _track;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  AudioSource? _source;
  Future<void> _commands = Future.value();
  Player(
    this.engine,
    this.resolver, {
    this.stallTimeout = const Duration(seconds: 10),
    this.seekTimeout = const Duration(seconds: 4),
  }) {
    _events = engine.events.listen(_onEvent, onError: (Object e) => _fail(e));
    if (engine case final LiveTitles radio) {
      _titles = radio.liveTitles.listen((said) {
        // Many stations send only a dash between two empty names.
        final title = said.title.replaceAll(_ends, '');
        if (!_live || said.generation != _generation || title == _title) return;
        _title = title;
        _emit(state.phase);
      });
    }
  }
  void _emit(Phase phase, [Object? error]) {
    if (_disposed) return;
    state = PlaybackState(
      phase,
      _track,
      _position,
      _source,
      _intent,
      error,
      _duration,
      _title,
    );
    _states.add(state);
  }

  void _fail(Object error) {
    _stall?.cancel();
    _intent = false;
    _ready = false;
    _token.cancel();
    // The only trace of it on a phone or TV. Links stay out of the log.
    // ignore: avoid_print
    print('Breeze could not play: ${'$error'.replaceAll(_links, '(link)')}');
    _emit(Phase.failed, error);
  }

  // Serializing only engine mutations leaves network lookups free to overtake.
  Future<void> _run(int gen, Future<void> Function() action) {
    return _commands = _commands.then((_) async {
      if (gen != _generation || _disposed) return;
      try {
        await action();
      } catch (e) {
        if (gen == _generation) _fail(e);
      }
    });
  }

  Future<void> load(
    Track track, {
    Duration at = Duration.zero,
    bool play = true,
    bool picked = false,
  }) {
    _picked = picked;
    final next = _next;
    _next = null;
    _attempts = 0;
    _track = track;
    _title = '';
    _duration = Duration(milliseconds: (track.duration * 1000).round());
    _position = track.live ? Duration.zero : _bound(at);
    _intent = play;
    if (next != null &&
        next.started &&
        !next.failed &&
        play &&
        next.track.id == track.id &&
        at == Duration.zero &&
        !_disposed) {
      return _adopt(next);
    }
    return _resolve(false);
  }

  /// The track is already playing: the engine went on to it without a gap.
  Future<void> _adopt(_Next next) async {
    _token.cancel();
    _token = CancelToken();
    _stall?.cancel();
    _generation = next.generation;
    _source = next.source;
    if (next.duration > Duration.zero) _duration = next.duration;
    _emit(Phase.resolving);
    _ready = true;
    _emit(Phase.playing);
    _watch();
  }

  /// Readies [track] to follow the current one without a gap; null takes that
  /// back. Whatever goes wrong here, the next track still loads as usual.
  Future<void> prepareNext(Track? track) async {
    final e = engine;
    if (e is! GaplessEngine || _disposed) return;
    final gapless = e as GaplessEngine;
    final old = _next;
    if (track == null || _sleepAtEnd || track.live || _live) {
      if (old == null || old.started) return;
      _next = null;
      return _quietly(() => gapless.prepareNext(null, 0));
    }
    if (!_ready) return;
    if (old != null &&
        (old.started || old.track.id == track.id && old.quality == quality)) {
      return;
    }
    final next = _next = _Next(track, quality, ++_issued);
    if (old != null) unawaited(_quietly(() => gapless.prepareNext(null, 0)));
    try {
      final source = await resolver.resolve(track, quality, _token);
      if (_next != next) return;
      next.source = source;
      await _quietly(() async {
        if (_next == next) await gapless.prepareNext(source, next.generation);
      });
    } catch (_) {
      next.failed = true;
    }
  }

  /// Runs in line with the other engine commands, but cannot fail playback.
  Future<void> _quietly(Future<void> Function() action) =>
      _run(_generation, () => action().catchError((Object _) {}));

  Future<void> _resolve(bool recovery) async {
    if (_disposed) throw StateError('Player disposed');
    final gen = _generation = ++_issued;
    _next = null;
    _token.cancel();
    final token = _token = CancelToken();
    _stall?.cancel();
    final fade =
        !recovery && _intent && !_live && state.phase == Phase.playing
        ? crossfade
        : Duration.zero;
    _ready = false;
    _source = null;
    if (_live) _position = Duration.zero;
    _emit(recovery ? Phase.recovering : Phase.resolving);
    if (fade == Duration.zero) unawaited(_run(gen, engine.stop));
    try {
      final src = await resolver.resolve(
        _track!,
        quality,
        token,
        refresh: recovery,
      );
      if (token.isCancelled) return;
      _source = src;
      _emit(Phase.preparing);
      await _run(gen, () async {
        await engine.open(src, gen, token, crossfade: fade);
        if (token.isCancelled) return;
        while (_position > Duration.zero) {
          final target = _position;
          await engine.seek(target);
          if (token.isCancelled) return;
          if (target == _position) break;
          if (_position == Duration.zero) await engine.seek(Duration.zero);
        }
        if (token.isCancelled) return;
        _ready = true;
        await _applyIntent(gen);
      });
    } catch (e) {
      if (token.isCancelled) return;
      // YouTube often refuses a link once and gives a good one when asked
      // again, so ask again before saying anything went wrong.
      if (_source == null &&
          e is! UnsupportedError &&
          // Asked for again once when picked: the answer may be an old one, or
          // YouTube may only have been in a mood.
          (e is! NotPlayable || !e.forNow && _picked && _attempts == 0) &&
          _attempts++ < 2) {
        await _resolve(true);
        return;
      }
      _fail(e);
      await _run(gen, engine.stop);
    }
  }

  Future<void> _applyIntent(int gen) async {
    final play = _intent;
    await (play ? engine.play() : engine.pause());
    if (gen != _generation || play != _intent || !_ready) return;
    _emit(play ? Phase.playing : Phase.paused);
    _watch();
  }

  /// Lets go of the track, as if nothing had been played yet.
  Future<void> clear() {
    _token.cancel();
    _stall?.cancel();
    final gen = _generation = ++_issued;
    _next = null;
    _track = null;
    _source = null;
    _title = '';
    _position = _duration = Duration.zero;
    _intent = _ready = false;
    _emit(Phase.idle);
    return _run(gen, engine.stop);
  }

  Future<void> setPlaying(bool play) {
    if (_track == null || _disposed) return Future.value();
    // What a paused station still has buffered is old by now.
    if (play &&
        (state.phase == Phase.failed ||
            state.phase == Phase.ended ||
            _live && state.phase == Phase.paused))
      return load(
        _track!,
        at: state.phase == Phase.ended ? Duration.zero : _position,
        picked: true,
      );
    _intent = play;
    if (!play) _stall?.cancel();
    final gen = _generation;
    _emit(state.phase);
    if (!_ready) return play ? Future.value() : _run(gen, engine.pause);
    return _run(gen, () => _applyIntent(gen));
  }

  Duration _bound(Duration value) {
    final trackLen = Duration(
      milliseconds: ((_track?.duration ?? 0) * 1000).round(),
    );
    final length = _duration > Duration.zero ? _duration : trackLen;
    if (value.isNegative) return Duration.zero;
    return length > Duration.zero && value > length ? length : value;
  }

  Future<void> seek(Duration position) {
    if (_live) return Future.value();
    final target = _position = _bound(position);
    _emit(state.phase);
    if (!_ready) return Future.value();
    _watch(seekTimeout < stallTimeout ? seekTimeout : stallTimeout);
    return _run(_generation, () => engine.seek(target));
  }

  void _watch([Duration? timeout]) {
    _stall?.cancel();
    if (!_intent || !_ready) return;
    _stall = Timer(timeout ?? stallTimeout, _recover);
  }

  void _recover() {
    if (!_intent || !_ready) return;
    if (_attempts++ >= 2) {
      _fail(TimeoutException('Playback stalled'));
      unawaited(_run(_generation, engine.stop));
    } else {
      unawaited(_resolve(true));
    }
  }

  void _onEvent(AudioEvent event) {
    final next = _next;
    if (next != null && event.generation == next.generation && !_disposed) {
      switch (event.signal) {
        case Signal.duration:
          next.duration = event.position ?? Duration.zero;
        case Signal.failed:
          next.failed = true;
        case Signal.next when _ready:
          // Ends the current track as usual; whoever then loads the next one
          // finds it playing.
          next.started = true;
          _stall?.cancel();
          _intent = false;
          _ready = false;
          _emit(Phase.ended);
          // Nobody wanted it after all: the queue changed at the last moment.
          Timer(const Duration(seconds: 1), () {
            if (_next == next) unawaited(_run(_generation, engine.stop));
          });
        default:
          break;
      }
      return;
    }
    if (event.generation != _generation || _disposed) return;
    if (event.signal == Signal.duration) {
      // How much a station has buffered is not its length.
      if (_live) return;
      if (event.position != null &&
          event.position! > Duration.zero &&
          event.position != _duration) {
        _duration = event.position!;
        _emit(state.phase);
      }
      return;
    }
    if (!_ready) return;
    switch (event.signal) {
      case Signal.duration || Signal.next:
        break;
      case Signal.position:
        if (event.position != null && event.position != _position) {
          // Audio is flowing again: a later stall gets a fresh retry budget.
          if (_intent) _attempts = 0;
          _position = _bound(event.position!);
          _watch();
          _emit(_intent ? Phase.playing : Phase.paused);
        }
      case Signal.ready:
        if (_intent) _emit(Phase.playing);
      case Signal.buffering:
        if (_intent) _emit(Phase.buffering);
      case Signal.failed:
        _recover();
      // A station has no end: the connection broke.
      case Signal.ended when _live:
        _recover();
      case Signal.ended:
        _stall?.cancel();
        _intent = false;
        _ready = false;
        _emit(_sleepAtEnd ? Phase.paused : Phase.ended);
        _sleepAtEnd = false;
    }
  }

  /// The current track is the last one before sleep: nothing may skip its end.
  bool get sleepsAtEnd => _sleepAtEnd;

  void sleep({Duration? after, bool endOfTrack = false}) {
    _sleep?.cancel();
    _sleepAtEnd = endOfTrack;
    if (endOfTrack) unawaited(prepareNext(null));
    if (after != null)
      _sleep = Timer(after, () => unawaited(setPlaying(false)));
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _generation = ++_issued;
    _token.cancel();
    _stall?.cancel();
    _sleep?.cancel();
    await _events.cancel();
    await _titles?.cancel();
    await _commands;
    await engine.dispose();
    await _states.close();
  }
}
