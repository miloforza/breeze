import 'models.dart';
import 'playback.dart';

typedef Heard =
    void Function(
      Track track, {
      double seconds,
      bool started,
      bool skipped,
      bool completed,
    });

/// Turns playback states into listening time, plays, skips and completions.
/// Only sound that actually played counts: not pauses, waiting or seeks.
class ListeningRecorder {
  final Heard heard;
  final int Function() _now;

  /// How often listening time is written down while a song plays.
  static const every = 5000;

  ListeningRecorder(this.heard, {int Function()? now})
    : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  Track? _track;
  Duration _from = Duration.zero, _last = Duration.zero;
  int _since = 0, _seen = 0;
  bool _playing = false, _started = false, _finished = false;

  void observe(PlaybackState s) {
    final track = s.track;
    if (track == null) return;
    // Loading the same song again is a new play; recovering a stall is not.
    final again =
        s.phase == Phase.resolving &&
        (_finished || _started && s.position < _last);
    if (track.id != _track?.id || again) {
      sample();
      _begin(track, s.position);
    }
    if (_finished) return;
    final now = _now(), playing = s.phase == Phase.playing;
    if (_playing) {
      final step = (s.position - _last).inMilliseconds;
      if (step < 0 || step > now - _seen + 2000) {
        // A seek: keep what was heard before it, and go on from there.
        sample();
        _from = s.position;
      }
      _last = s.position;
      _seen = now;
    } else {
      _restart(s.position, now);
    }
    if (s.phase == Phase.ended) return finish(completed: true);
    final due = playing != _playing || now - _since >= every;
    if (playing && !_started) {
      _started = true;
      sample(started: true);
    } else if (due) {
      sample();
    }
    _playing = playing;
  }

  void _begin(Track track, Duration position) {
    _track = track;
    _started = _finished = _playing = false;
    _restart(position, _now());
  }

  void _restart(Duration position, int now) {
    _from = _last = position;
    _since = _seen = now;
  }

  /// Writes down what has been heard since the last time.
  void sample({bool started = false}) => _write(started: started);

  /// The current song is over: it was skipped, or played to its end.
  void finish({bool skipped = false, bool completed = false}) {
    if (_track == null || _finished) return;
    _write(skipped: skipped, completed: completed);
    _finished = true;
    _playing = false;
  }

  void _write({
    bool started = false,
    bool skipped = false,
    bool completed = false,
  }) {
    final track = _track;
    if (track == null || _finished) return;
    final now = _now();
    final played = (_last - _from).inMilliseconds.clamp(0, 300000);
    final passed = now - _since;
    final ms = played < passed ? played : passed;
    _restart(_last, now);
    if (ms <= 0 && !started && !skipped && !completed) return;
    heard(
      track,
      seconds: ms <= 0 ? 0 : ms / 1000,
      started: started,
      skipped: skipped,
      completed: completed,
    );
  }
}
