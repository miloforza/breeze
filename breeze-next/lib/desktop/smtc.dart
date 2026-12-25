import 'dart:async';
import 'package:smtc_windows/smtc_windows.dart' as smtc;
import '../src/playback.dart';
import '../ui/state/ui_controller.dart';

/// Pure mapping from Breeze UI state to the Windows System Media Transport
/// Controls model (kept separate so it is testable off Windows).
class SmtcSnapshot {
  final String trackId, title, artist, album, thumbnail;
  final smtc.PlaybackStatus status;
  final int positionMs, durationMs;
  final bool shuffle;
  final smtc.RepeatMode repeat;

  const SmtcSnapshot({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.thumbnail,
    required this.status,
    required this.positionMs,
    required this.durationMs,
    required this.shuffle,
    required this.repeat,
  });

  factory SmtcSnapshot.of(BreezeUiController ui) {
    final t = ui.currentTrack;
    final album = t?.catalog?['album'];
    return SmtcSnapshot(
      trackId: t?.id ?? '',
      title: t?.title ?? '',
      artist: t == null ? '' : ui.nowArtist,
      album: album is Map ? '${album['title'] ?? ''}' : '',
      thumbnail: (t?.thumbnail ?? '').startsWith('https://') ? t!.thumbnail : '',
      status: switch (ui.playback.phase) {
        _ when t == null => smtc.PlaybackStatus.stopped,
        Phase.playing => smtc.PlaybackStatus.playing,
        Phase.resolving ||
        Phase.preparing ||
        Phase.buffering ||
        Phase.recovering => smtc.PlaybackStatus.changing,
        _ => ui.isPlaying
            ? smtc.PlaybackStatus.playing
            : smtc.PlaybackStatus.paused,
      },
      positionMs: ui.playback.position.inMilliseconds,
      durationMs: ((t?.duration ?? 0) * 1000).round(),
      shuffle: ui.shuffle,
      repeat: switch (ui.repeatMode) {
        BreezeRepeatMode.off => smtc.RepeatMode.none,
        BreezeRepeatMode.one => smtc.RepeatMode.track,
        BreezeRepeatMode.all => smtc.RepeatMode.list,
      },
    );
  }
}

/// Applies a hardware/OS media button to the UI.
Future<void> handleSmtcButton(BreezeUiController ui, smtc.PressedButton b) async {
  switch (b) {
    case smtc.PressedButton.play:
      if (!ui.isPlaying) await ui.togglePlayPause();
    case smtc.PressedButton.pause || smtc.PressedButton.stop:
      if (ui.isPlaying) await ui.togglePlayPause();
    case smtc.PressedButton.next:
      await ui.nextTrack();
    case smtc.PressedButton.previous:
      await ui.previousTrack();
    case smtc.PressedButton.fastForward:
      await ui.seekBy(const Duration(seconds: 10));
    case smtc.PressedButton.rewind:
      await ui.seekBy(const Duration(seconds: -10));
    default:
      break;
  }
}

/// Windows System Media Transport Controls (taskbar/lock-screen media
/// flyout and media keys), the Windows counterpart of [MprisBridge].
class SmtcBridge {
  final BreezeUiController ui;
  smtc.SMTCWindows? _smtc;
  final List<StreamSubscription<Object?>> _subs = [];
  Timer? _throttle;
  SmtcSnapshot? _last;

  SmtcBridge(this.ui);

  Future<bool> start() async {
    try {
      await smtc.SMTCWindows.initialize();
      final s = _smtc = smtc.SMTCWindows(
        config: const smtc.SMTCConfig(
          playEnabled: true,
          pauseEnabled: true,
          stopEnabled: false,
          nextEnabled: true,
          prevEnabled: true,
          fastForwardEnabled: true,
          rewindEnabled: true,
        ),
      );
      _subs
        ..add(s.buttonPressStream.listen((b) => unawaited(handleSmtcButton(ui, b))))
        ..add(s.shuffleChangeStream.listen((v) {
          if (v != ui.shuffle) ui.toggleShuffle();
        }))
        ..add(s.repeatModeChangeStream.listen((mode) {
          for (var i = 0; i < 3 && SmtcSnapshot.of(ui).repeat != mode; i++) {
            ui.cycleRepeat();
          }
        }));
      ui.addListener(_changed);
      ui.progress.addListener(_played);
      _flush();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Windows does not count along by itself.
  void _played() {
    if (_sinceFlush.elapsed > const Duration(seconds: 2)) _changed();
  }

  final Stopwatch _sinceFlush = Stopwatch();

  void _changed() {
    if (_throttle?.isActive ?? false) return;
    _throttle = Timer(const Duration(milliseconds: 250), _flush);
  }

  void _flush() {
    final s = _smtc;
    if (s == null) return;
    _sinceFlush
      ..reset()
      ..start();
    final now = SmtcSnapshot.of(ui), last = _last;
    _last = now;
    if (last == null ||
        last.trackId != now.trackId ||
        last.title != now.title ||
        last.thumbnail != now.thumbnail) {
      unawaited(s.updateMetadata(smtc.MusicMetadata(
        title: now.title,
        artist: now.artist,
        album: now.album,
        albumArtist: now.artist,
        thumbnail: now.thumbnail.isEmpty ? null : now.thumbnail,
      )));
    }
    if (last?.status != now.status) unawaited(s.setPlaybackStatus(now.status));
    unawaited(s.updateTimeline(smtc.PlaybackTimeline(
      startTimeMs: 0,
      endTimeMs: now.durationMs,
      positionMs: now.positionMs,
      minSeekTimeMs: 0,
      maxSeekTimeMs: now.durationMs,
    )));
    if (last?.shuffle != now.shuffle) unawaited(s.setShuffleEnabled(now.shuffle));
    if (last?.repeat != now.repeat) unawaited(s.setRepeatMode(now.repeat));
  }

  Future<void> close() async {
    ui.removeListener(_changed);
    ui.progress.removeListener(_played);
    _throttle?.cancel();
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _smtc?.dispose();
    _smtc = null;
  }
}
