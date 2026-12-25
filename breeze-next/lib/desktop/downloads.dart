import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageDescriptor, ImmutableBuffer;
import 'package:dio/dio.dart';
import '../src/catalog.dart' show largeArt, videoStill;
import '../src/json.dart';
import '../src/models.dart';
import '../src/platform.dart';
import '../src/playback.dart';
import '../src/storage.dart';

/// Downloaded audio, verified by byte length before playback ever trusts it.
/// New songs go to [dir]; songs saved earlier stay playable in the folders
/// used before, so changing the folder never loses a download.
class LocalOfflineFiles implements OfflineFiles {
  Directory _dir;
  final List<Directory> _older;
  LocalOfflineFiles(
    this._dir, {
    Iterable<Directory> older = const [],
    Directory? standard,
  }) : _standard = standard,
       _older = [for (final d in older) if (d.path != _dir.path) d];

  Directory get dir => _dir;

  /// Every folder that may hold downloads, the current one first.
  List<Directory> get folders => [_dir, ..._older];

  /// A folder with downloads is not there now, such as on an unplugged drive.
  /// Its songs are not lost, so nothing may be thrown away or fetched again.
  bool get away => _older.any((d) => _kept(d) && !d.existsSync());
  final Directory? _standard;
  bool _kept(Directory d) => d.path != _standard?.path;

  /// Opens the folders from the settings; [standard] is Breeze's own one, used
  /// when the chosen folder is missing.
  factory LocalOfflineFiles.chosen(
    Directory standard, {
    String chosen = '',
    List<String> older = const [],
  }) {
    final wanted = chosen.isEmpty ? standard : Directory(chosen);
    final there = chosen.isEmpty || wanted.existsSync();
    return LocalOfflineFiles(
      there ? wanted : standard,
      older: [
        if (!there) wanted,
        for (final path in older) Directory(path),
        standard,
      ],
      standard: standard,
    );
  }

  /// Saves new downloads in [next] from now on.
  void moveTo(Directory next) {
    if (next.path == _dir.path) return;
    _older
      ..removeWhere((d) => d.path == next.path)
      ..insert(0, _dir);
    _dir = next;
  }

  /// Where a song already is, or where it would go.
  File _file(String trackId, String extension) {
    final name =
        '${trackId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.$extension';
    final files = [
      for (final d in folders) File('${d.path}${Platform.pathSeparator}$name'),
    ];
    return files.where((f) => f.existsSync()).firstOrNull ?? files.first;
  }

  File fileFor(String trackId) => _file(trackId, 'audio');

  /// A transfer in progress, and what is needed to continue it safely.
  File partFor(String trackId) => _file(trackId, 'audio.part');

  /// The finished file belongs next to its unfinished one.
  File doneFor(String trackId) {
    final part = partFor(trackId).path;
    return File(part.substring(0, part.length - '.part'.length));
  }

  File resumeFor(String trackId) => _file(trackId, 'audio.resume');
  File artworkFor(String trackId) => _file(trackId, 'art');

  @override
  Future<Uri?> complete(String trackId, int bytes) async {
    final file = fileFor(trackId);
    if (!await file.exists() || await file.length() != bytes) return null;
    return file.uri;
  }

  Future<void> removePartial(String trackId) async {
    for (final f in [partFor(trackId), resumeFor(trackId)]) {
      if (await f.exists()) await f.delete();
    }
  }

  @override
  Future<void> remove(String trackId) async {
    await removePartial(trackId);
    for (final f in [fileFor(trackId), artworkFor(trackId)]) {
      if (await f.exists()) await f.delete();
    }
  }
}

/// Why downloads may not use the network right now.
enum DownloadBlock {
  none(''),
  offline('Waiting for a connection'),
  wifi('Waiting for Wi-Fi');

  final String message;
  const DownloadBlock(this.message);
}

/// Reports one entry. [progress] is 0–1 while transferring; [problem] explains
/// a wait or failure; [removed] means the entry is gone.
typedef DownloadListener =
    void Function(
      Download entry, {
      double? progress,
      String problem,
      bool removed,
    });

class _Failure implements Exception {
  final String message;
  final bool retry;
  const _Failure(this.message, {this.retry = true});
  @override
  String toString() => message;
}

/// Offline downloads, one at a time: resolves the stream at the chosen quality,
/// fetches it in ranges (YouTube throttles whole-file requests), verifies it,
/// then marks it complete in Drift.
///
/// An interrupted transfer continues from the bytes already on disk, but only
/// when the server confirms it is still the same file. Failures are retried
/// with growing delays; waiting for a network never uses up a retry.
class DownloadManager {
  final BreezeDb db;
  final Dio http;
  final SourceResolver network;
  final LocalOfflineFiles files;
  final DownloadListener onState;
  final Quality Function() quality;

  /// Asked before and during every transfer (the Wi-Fi-only rule on phones).
  final Future<DownloadBlock> Function() gate;

  /// Told when new work arrives, so a phone can keep it alive in background.
  final void Function()? onQueued;
  final int chunkBytes, maxAttempts, maxBytes;
  final Duration Function(int attempt) backoff;

  final _pending = <Track>[];

  /// Fetched by Smart Downloads, so it may be let go again. Anything the
  /// listener asked for is never in here.
  final _smart = <String>{};
  final _attempts = <String, int>{};
  final _notBefore = <String, DateTime>{};
  ({Track track, CancelToken token})? _active;
  Future<bool>? _draining;
  Completer<void>? _wake;
  bool _suspended = false, _disposed = false;

  DownloadManager({
    required this.db,
    required this.http,
    required this.network,
    required this.files,
    required this.onState,
    required this.quality,
    this.gate = alwaysOpen,
    this.onQueued,
    this.chunkBytes = 1 << 20,
    this.maxAttempts = 5,
    this.maxBytes = 2 << 30,
    this.backoff = _exponential,
  });

  static Future<DownloadBlock> alwaysOpen() async => DownloadBlock.none;
  static Duration _exponential(int attempt) =>
      Duration(seconds: 2 << attempt.clamp(0, 7));

  /// Whether anything is still waiting or transferring.
  bool get busy => _pending.isNotEmpty || _active != null;

  /// Queues unfinished downloads again after a restart, including finished
  /// ones whose file has since gone missing.
  Future<List<Download>> restore({bool start = true}) async {
    final all = <Download>[];
    for (final d in await db.downloads()) {
      var entry = d;
      if (!d.saved) _smart.add(d.track.id);
      if (d.status == DownloadStatus.complete &&
          !files.away &&
          await files.complete(d.track.id, d.bytes) == null) {
        entry = Download(d.track, DownloadStatus.queued, saved: d.saved);
        await db.saveDownload(entry);
      }
      if (entry.status == DownloadStatus.queued ||
          entry.status == DownloadStatus.downloading) {
        _add(entry.track);
      }
      all.add(entry);
    }
    if (start && _pending.isNotEmpty) {
      onQueued?.call();
      unawaited(drain());
    }
    return all;
  }

  bool _add(Track track) {
    if (_active?.track.id == track.id ||
        _pending.any((t) => t.id == track.id)) {
      return false;
    }
    _pending.add(track);
    return true;
  }

  /// Fetches a song on Breeze's own account. One that is there already, in
  /// whatever state, stays as it is.
  Future<void> enqueueSmart(Track track) async {
    if (_disposed || await db.download(track.id) != null) return;
    _smart.add(track.id);
    await enqueue(track, smart: true);
  }

  /// Lets go of a song Smart Downloads fetched; never of one the listener
  /// asked for.
  Future<void> evict(Track track) async {
    final existing = await db.download(track.id);
    if (existing == null || existing.saved || !_smart.contains(track.id)) {
      return;
    }
    await remove(track);
  }

  /// The listener wants to keep this song: from now on it is theirs.
  Future<void> pin(Track track) async {
    _smart.remove(track.id);
    final existing = await db.download(track.id);
    if (existing == null || existing.saved) return;
    final own = Download(existing.track, existing.status, bytes: existing.bytes);
    await db.saveDownload(own);
    onState(own);
  }

  /// Starts, resumes or retries a download.
  Future<void> enqueue(Track track, {bool smart = false}) async {
    if (!smart) await pin(track);
    final existing = await db.download(track.id);
    if (existing?.status == DownloadStatus.complete &&
        await files.complete(track.id, existing!.bytes) != null) {
      onState(existing);
      return;
    }
    if (_disposed || !_add(track)) return;
    _attempts.remove(track.id);
    _notBefore.remove(track.id);
    await _save(track, DownloadStatus.queued, progress: 0);
    onQueued?.call();
    _wakeUp();
    unawaited(drain());
  }

  /// Stops a transfer but keeps what has arrived; [enqueue] continues it.
  Future<void> pause(Track track) async {
    _pending.removeWhere((t) => t.id == track.id);
    if (_active?.track.id == track.id) {
      _active!.token.cancel();
      _active = null;
    }
    await _save(track, DownloadStatus.paused);
    _wakeUp();
  }

  Future<void> remove(Track track) async {
    _pending.removeWhere((t) => t.id == track.id);
    if (_active?.track.id == track.id) {
      _active!.token.cancel();
      _active = null;
    }
    _smart.remove(track.id);
    await db.deleteDownload(track.id);
    await files.remove(track.id);
    onState(Download(track, DownloadStatus.queued), removed: true);
    _wakeUp();
  }

  /// Runs the queue. Completes with true when work is left over, because the
  /// network rule or [suspend] stopped it. Concurrent callers share one run.
  Future<bool> drain() {
    _suspended = false;
    if (_pending.isEmpty || _disposed) return Future.value(_pending.isNotEmpty);
    return _draining ??= _drain();
  }

  /// Interrupts the current transfer without failing it (network lost, or
  /// Android ended the background slot).
  void suspend() {
    _suspended = true;
    _active?.token.cancel();
    _wakeUp();
  }

  Future<void> dispose() async {
    _disposed = true;
    suspend();
    await _draining;
  }

  void _wakeUp() {
    final w = _wake;
    _wake = null;
    w?.complete();
  }

  Future<void> _save(
    Track track,
    DownloadStatus status, {
    int bytes = 0,
    double? progress,
    String problem = '',
  }) async {
    final entry = Download(
      track,
      status,
      bytes: bytes,
      saved: !_smart.contains(track.id),
    );
    await db.saveDownload(entry);
    onState(entry, progress: progress, problem: problem);
  }

  Future<bool> _drain() async {
    try {
      await _run();
      return _pending.isNotEmpty;
    } finally {
      // Cleared in the same step that ends the run, so work added right after
      // always starts a new one.
      _draining = null;
    }
  }

  Future<void> _run() async {
    while (_pending.isNotEmpty && !_suspended && !_disposed) {
      final block = await gate();
      if (block != DownloadBlock.none) {
        for (final track in _pending.toList()) {
          onState(
            Download(
              track,
              DownloadStatus.queued,
              saved: !_smart.contains(track.id),
            ),
            problem: block.message,
          );
        }
        break;
      }
      final now = DateTime.now();
      final ready = _pending
          .where((t) => !(_notBefore[t.id]?.isAfter(now) ?? false))
          .firstOrNull;
      if (ready == null) {
        // Only retries are left: sleep until the first is due or work arrives.
        final due = _pending
            .map((t) => _notBefore[t.id]!)
            .reduce((a, b) => a.isBefore(b) ? a : b);
        final wake = _wake = Completer<void>();
        await Future.any([wake.future, Future<void>.delayed(due.difference(now))]);
        continue;
      }
      _pending.remove(ready);
      await _attempt(ready);
    }
  }

  Future<void> _attempt(Track track) async {
    final token = CancelToken();
    final job = _active = (track: track, token: token);
    try {
      final bytes = await _fetch(track, token);
      if (token.isCancelled) return await _interrupted(job);
      _attempts.remove(track.id);
      await _save(track, DownloadStatus.complete, bytes: bytes);
      unawaited(_artwork(track));
    } catch (error) {
      if (token.isCancelled) return await _interrupted(job);
      final block = await gate();
      if (_active != job) return;
      if (block != DownloadBlock.none) {
        _pending.insert(0, track);
        await _save(track, DownloadStatus.queued, problem: block.message);
        return;
      }
      final attempt = _attempts[track.id] = (_attempts[track.id] ?? 0) + 1;
      final failure = error is _Failure ? error : null;
      final problem = failure?.message ?? 'The connection was interrupted.';
      if (failure?.retry == false || attempt >= maxAttempts) {
        _attempts.remove(track.id);
        await _save(track, DownloadStatus.error, problem: problem);
      } else {
        _notBefore[track.id] = DateTime.now().add(backoff(attempt - 1));
        _pending.add(track);
        await _save(track, DownloadStatus.queued, problem: problem);
      }
    } finally {
      if (_active == job) _active = null;
    }
  }

  /// Paused and removed jobs were already recorded by whoever cancelled them;
  /// a suspended one goes back to the front of the queue.
  Future<void> _interrupted(({Track track, CancelToken token}) job) async {
    if (_active != job) return;
    _pending.insert(0, job.track);
    await _save(job.track, DownloadStatus.queued);
  }

  Future<int> _fetch(Track track, CancelToken token) async {
    final part = files.partFor(track.id), sidecar = files.resumeFor(track.id);
    await part.parent.create(recursive: true);
    await _save(track, DownloadStatus.downloading, progress: 0);
    final source = await network.resolve(
      track,
      quality(),
      token,
      refresh: (_attempts[track.id] ?? 0) > 0,
    );
    if (token.isCancelled) return 0;
    if (source.uri.scheme != 'https') {
      throw const _Failure('This source is not secure.', retry: false);
    }
    if (source.loudness case final loudness?) {
      await db.saveLoudness(track.id, loudness);
    }
    final format = source.cacheKey.isNotEmpty
        ? source.cacheKey
        : track.source == 'podcast'
        ? '${source.uri}'
        : '';

    // Signed links change between runs, so continue only the same encoding,
    // and only with a validator the server can check.
    var received = 0, validator = '';
    int? total;
    if (format.isNotEmpty && await part.exists() && await sidecar.exists()) {
      try {
        final saved = decodeObject(await sidecar.readAsString());
        if (saved['format'] == format && '${saved['validator']}'.isNotEmpty) {
          validator = '${saved['validator']}';
          total = saved['total'] as int?;
          received = await part.length();
        }
      } catch (_) {
        received = 0;
      }
    }
    if (received == 0 || (total != null && received > total)) {
      await files.removePartial(track.id);
      received = 0;
      total = null;
      validator = '';
    }

    var reported = DateTime.fromMillisecondsSinceEpoch(0);
    while (total == null || received < total) {
      final start = received, end = start + chunkBytes - 1;
      final response = await http.get<ResponseBody>(
        source.uri.toString(),
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          headers: {
            ...source.headers,
            'Accept-Encoding': 'identity',
            'Range': 'bytes=$start-$end',
            if (start > 0 && validator.isNotEmpty) 'If-Range': validator,
          },
          receiveTimeout: const Duration(seconds: 60),
          validateStatus: (_) => true,
        ),
      );
      final status = response.statusCode ?? 0;
      final type = (response.headers.value('content-type') ?? '').toLowerCase();
      if (status == 416) {
        await files.removePartial(track.id);
        throw const _Failure('The audio source changed.');
      }
      if (status != 200 && status != 206) {
        throw _Failure('The audio source returned $status.');
      }
      if (type.contains('text/') || type.contains('json')) {
        throw const _Failure('The source did not return an audio file.');
      }
      final int stop;
      if (status == 206) {
        final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
            .firstMatch(response.headers.value('content-range') ?? '');
        final whole = range == null ? null : int.tryParse(range.group(3)!);
        if (range == null ||
            whole == null ||
            int.parse(range.group(1)!) != start ||
            int.parse(range.group(2)!) > end ||
            (total != null && total != whole)) {
          await files.removePartial(track.id);
          throw const _Failure('The source returned a different audio range.');
        }
        stop = int.parse(range.group(2)!) + 1;
        total = whole;
      } else {
        // The server ignored Range, or the file changed: start over with this
        // body, which is the whole file.
        received = 0;
        total = int.tryParse(response.headers.value('content-length') ?? '');
        stop = total ?? maxBytes;
      }
      if (total != null && total > maxBytes) {
        throw const _Failure('This file is too large to download.', retry: false);
      }
      final etag = response.headers.value('etag') ?? '';
      validator = etag.isNotEmpty && !etag.startsWith('W/')
          ? etag
          : response.headers.value('last-modified') ?? '';
      await sidecar.writeAsString(
        jsonEncode({'format': format, 'validator': validator, 'total': total}),
        flush: true,
      );

      final out = await part.open(
        mode: received == 0 ? FileMode.write : FileMode.append,
      );
      try {
        await for (final bytes in response.data!.stream) {
          if (token.isCancelled) return 0;
          if (received + bytes.length > stop) {
            throw const _Failure('The source sent more audio than expected.');
          }
          await out.writeFrom(bytes);
          received += bytes.length;
          final now = DateTime.now();
          if (now.difference(reported) > const Duration(milliseconds: 250)) {
            reported = now;
            onState(
              Download(track, DownloadStatus.downloading, bytes: received),
              progress: total == null || total == 0 ? 0 : received / total,
            );
          }
        }
        await out.flush();
      } finally {
        await out.close();
      }
      if (token.isCancelled) return 0;
      total ??= received;
      if (received == 0 || received != (status == 206 ? stop : total)) {
        throw const _Failure('The connection was interrupted.');
      }
      if (received < total && await gate() != DownloadBlock.none) {
        throw const _Failure('The connection was interrupted.');
      }
    }
    if (await part.length() != total || !await isAudioFile(part)) {
      await files.removePartial(track.id);
      throw const _Failure('The source did not return an audio file.');
    }
    if (token.isCancelled) return 0;
    final done = files.doneFor(track.id);
    await part.rename(done.path);
    if (await sidecar.exists()) await sidecar.delete();
    return total;
  }

  /// Keeps the cover next to the audio, so a downloaded song looks right with
  /// no connection. A missing cover never fails the download.
  Future<void> _artwork(Track track) async {
    // The still of a video comes small and cropped; some old videos have no
    // other one.
    for (final url in {
      ?videoStill(track.thumbnail, small: false),
      largeArt(track.thumbnail, 1080),
    }) {
      if (!url.startsWith('https://')) continue;
      try {
        final response = await http.get<List<int>>(
          url,
          options: Options(responseType: ResponseType.bytes),
        );
        final bytes = response.data ?? const [];
        if (bytes.isEmpty || bytes.length > 8 << 20) continue;
        final entry = await db.download(track.id);
        if (entry == null) return;
        final file = files.artworkFor(track.id);
        final temp = File('${file.path}.tmp');
        await temp.writeAsBytes(bytes, flush: true);
        await temp.rename(file.path);
        onState(entry);
        return;
      } catch (_) {}
    }
  }

  /// Gets the covers that finished downloads lack, as those of Breeze 0.6 do,
  /// and sharp ones for the small stills saved before.
  Future<void> repairArtwork() async {
    try {
      if (files.away || await gate() != DownloadBlock.none) return;
      for (final d in await db.downloads()) {
        if (d.status != DownloadStatus.complete) continue;
        final file = files.artworkFor(d.track.id);
        if (await file.exists()) {
          if (videoStill(d.track.thumbnail, small: false) == null) continue;
          final height = await _pictureHeight(file);
          if (height == null || height >= 360) continue;
        }
        await _artwork(d.track);
      }
    } catch (_) {
      // The app closed meanwhile. The next start goes on.
    }
  }

  static Future<int?> _pictureHeight(File file) async {
    try {
      final buffer = await ImmutableBuffer.fromFilePath(file.path);
      final picture = await ImageDescriptor.encoded(buffer);
      final height = picture.height;
      picture.dispose();
      buffer.dispose();
      return height;
    } catch (_) {
      return null;
    }
  }
}

/// Checks the container signature (WebM, MP4, MP3/AAC, Ogg, WAV), so an error
/// page can never be stored as a song.
Future<bool> isAudioFile(File file) async {
  final input = await file.open();
  try {
    final h = await input.read(12);
    if (h.length < 12) return false;
    bool ascii(int at, String text) => [
      for (var i = 0; i < text.length; i++) h[at + i] == text.codeUnitAt(i),
    ].every((ok) => ok);
    return (h[0] == 0x1a && h[1] == 0x45 && h[2] == 0xdf && h[3] == 0xa3) ||
        (h[0] == 0xff && h[1] & 0xe0 == 0xe0 && h[2] & 0xf0 != 0xf0) ||
        ascii(0, 'ID3') ||
        ascii(4, 'ftyp') ||
        ascii(0, 'OggS') ||
        ascii(0, 'fLaC') ||
        ascii(0, 'RIFF');
  } finally {
    await input.close();
  }
}
