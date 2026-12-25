import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'equalizer.dart';
import 'models.dart';
import 'playback.dart';

/// Breeze for Windows and Linux: the version in pubspec.yaml. Phones tell their own.
const desktopVersion = '0.1.18';

enum MediaKey { play, pause, previous, next, seek, stop }

abstract interface class MediaSession {
  Stream<({MediaKey key, Duration? position})> get commands;
  Future<void> publish(PlaybackState state);
}

abstract interface class FileLocations {
  Future<Uri> database(String profileId);
  Future<Uri> audio(String id);
}

abstract interface class SecureStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

abstract interface class Equalizer {
  Future<void> apply(
    List<int> gains, {
    required bool enabled,
    int bassBoost = 0,
    SpatialMode spatial = SpatialMode.off,
  });
}

/// Output controls an [AudioEngine] may offer besides transport.
abstract interface class EngineControls {
  Future<void> setVolume(double normalized);
  Future<void> setRate(double rate);
}

/// Short sounds an [AudioEngine] can play over the music.
abstract interface class ClipPlayer {
  /// Completes once it can be heard.
  Future<void> playClip(Uint8List sound, double volume);
  Future<void> stopClip();
}

abstract interface class OfflineFiles {
  /// Verify length and return a trusted local URI, or null when missing.
  Future<Uri?> complete(String trackId, int bytes);
  Future<void> remove(String trackId);
}

enum DownloadStatus { queued, downloading, paused, complete, error }

class Download {
  final Track track;
  final DownloadStatus status;

  /// The verified file size once complete; the bytes fetched so far before that.
  final int bytes;
  final bool saved;
  const Download(this.track, this.status, {this.bytes = 0, this.saved = true});
  Download restart() => status == DownloadStatus.downloading
      ? Download(track, DownloadStatus.queued, bytes: bytes, saved: saved)
      : this;
}

abstract interface class DownloadIndex {
  Future<Download?> download(String id);
  Future<void> saveDownload(Download entry);

  /// [AudioSource.loudness] of a downloaded song, or null when never told.
  Future<double?> loudness(String id);
}

class OfflineFirst implements SourceResolver {
  final OfflineFiles files;
  final DownloadIndex store;
  final SourceResolver network;

  /// Whether files may be missing only for now (an unplugged drive). Their
  /// songs then stream, and stay listed as downloaded.
  final bool Function()? away;
  const OfflineFirst(this.files, this.store, this.network, {this.away});
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async {
    final entry = await store.download(track.id);
    if (entry != null && entry.status == DownloadStatus.complete) {
      final uri = entry.bytes > 0
          ? await files.complete(track.id, entry.bytes)
          : null;
      if (uri != null) {
        return AudioSource(
          uri,
          label: 'Offline',
          client: 'offline',
          loudness: await store.loudness(track.id),
        );
      }
      if (!(away?.call() ?? false)) {
        await store.saveDownload(
          Download(track, DownloadStatus.error, saved: entry.saved),
        );
      }
    }
    if (token.isCancelled) throw token.cancelError!;
    return network.resolve(track, quality, token, refresh: refresh);
  }
}
