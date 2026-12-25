import '../src/catalog.dart' show largeArt, videoStill;
import '../src/models.dart';
import '../src/playback.dart';
import '../ui/state/ui_controller.dart';

/// What the notification, lock screen and home-screen widgets show. The keys
/// match `Snapshot.of` in `PlaybackHub.kt`.
Map<String, Object?> hostSnapshot(BreezeUiController ui) {
  final track = ui.currentTrack;
  if (track == null) return const {};
  final state = ui.playback;
  final timeline = ui.timeline;
  final next = timeline.upcoming.firstOrNull?.track;
  final podcast = track.kind == 'podcasts';
  final album = track.catalog?['album'];
  return {
    'id': track.id,
    'queueId': timeline.current?.queueId ?? '',
    'title': track.title,
    'artist': ui.nowArtist,
    'album': album is Map ? '${album['title'] ?? ''}' : '',
    // It fills the lock screen; widgets make it smaller themselves. A video's
    // usual still is small and has black bars, so the sharp one is asked for.
    'artwork':
        videoStill(track.thumbnail, small: false) ??
        largeArt(track.thumbnail, 1080),
    'podcast': podcast,
    'intent': state.playIntent,
    'playing': state.phase == Phase.playing,
    'loading': const [
      Phase.resolving,
      Phase.preparing,
      Phase.buffering,
      Phase.recovering,
    ].contains(state.phase),
    'position': state.position.inMilliseconds,
    'duration': ui.totalDuration.inMilliseconds,
    'canNext': next != null || ui.repeatMode == BreezeRepeatMode.all,
    'canPrevious': true,
    'nextTitle': next?.title ?? '',
    'nextArtist': next?.artist ?? '',
    'liked': ui.reactionFor(track.id) == Reaction.like,
    'mode': ui.shuffle ? 'shuffle' : ui.repeatMode.name,
    'speed': podcast ? ui.playbackRate : 1.0,
    'deadline': ui.sleepDeadline?.millisecondsSinceEpoch ?? 0,
  };
}

/// Android works the position out by itself while audio plays, so only a real
/// change (or a seek) needs to cross the channel.
bool needsPublish(
  Map<String, Object?> last,
  Map<String, Object?> next,
  Duration elapsed,
) {
  if (last.length != next.length) return true;
  for (final key in next.keys) {
    if (key != 'position' && last[key] != next[key]) return true;
  }
  if (next.isEmpty) return false;
  final moved = last['playing'] == true
      ? elapsed.inMilliseconds * (last['speed']! as double)
      : 0;
  final expected = (last['position']! as int) + moved;
  return ((next['position']! as int) - expected).abs() > 1200;
}
