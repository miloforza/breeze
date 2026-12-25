import '../../src/json.dart';
import '../../src/models.dart';
import '../../src/playback.dart';
import '../../src/providers.dart' show Repeat;
import '../../src/queue.dart';
import '../../src/wire.dart';

/// What another signed-in Breeze device plays. While this device controls it,
/// Breeze's own player shows this instead of its local playback.
class RemotePlayback {
  final String deviceId, deviceName;
  final Track? track;
  final Timeline timeline;
  final bool playing, loading, shuffle;
  final Repeat repeat;
  final double volume, rate;
  final Duration duration, _position;

  /// When [_position] was true, by this device's own clock: the clocks of two
  /// devices can be seconds apart.
  final int _at;

  const RemotePlayback({
    required this.deviceId,
    required this.deviceName,
    required this.track,
    required this.timeline,
    required this.playing,
    this.loading = false,
    this.shuffle = false,
    this.repeat = Repeat.off,
    this.volume = .7,
    this.rate = 1,
    this.duration = Duration.zero,
    Duration position = Duration.zero,
    required int at,
  }) : _position = position,
       _at = at;

  /// Reads the device relay's playback format. A queue that cannot be read
  /// still leaves the song.
  factory RemotePlayback.fromJson(
    String deviceId,
    String deviceName,
    Json pb, {
    required int at,
  }) {
    Track? track;
    var timeline = Timeline([]);
    try {
      timeline = Transport.fromPlayback(pb).timeline;
      track = timeline.current?.track;
    } catch (_) {}
    if (track == null && object(pb['track']).isNotEmpty) {
      try {
        final entry = QueueEntry.fromJson(object(pb['track']));
        track = entry.track;
        timeline = Timeline([entry], autoplay: pb['autoplay'] != false);
      } catch (_) {}
    }
    double number(Object? v, double fallback) =>
        v is num && v.isFinite ? v.toDouble() : fallback;
    Duration time(double s) =>
        Duration(milliseconds: (s.clamp(0, 360000) * 1000).round());
    final length = number(pb['duration'], 0);
    return RemotePlayback(
      deviceId: deviceId,
      deviceName: deviceName,
      track: track,
      timeline: timeline,
      playing: pb['playing'] == true,
      loading: pb['loading'] == true,
      shuffle: pb['shuffle'] == true,
      repeat: Repeat.values.asNameMap()[pb['repeat']] ?? Repeat.off,
      volume: number(pb['volume'], .7).clamp(0, 1),
      rate: number(pb['podcastSpeed'], 1).clamp(.5, 3),
      duration: time(length > 0 ? length : (track?.duration ?? 0).toDouble()),
      position: time(number(pb['currentTime'], 0)),
      at: at,
    );
  }

  Duration position([int? now]) {
    if (!playing || loading) return _position;
    now ??= DateTime.now().millisecondsSinceEpoch;
    final value =
        _position + Duration(milliseconds: ((now - _at) * rate).round());
    if (value < _position) return _position;
    return duration > Duration.zero && value > duration ? duration : value;
  }

  PlaybackState get state => PlaybackState(
    track == null
        ? Phase.idle
        : loading
        ? Phase.buffering
        : playing
        ? Phase.playing
        : Phase.paused,
    track,
    position(),
    null,
    playing || loading,
    null,
    duration,
  );
}
