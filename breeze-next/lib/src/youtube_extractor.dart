import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yte;
import 'catalog.dart';
import 'json.dart';
import 'models.dart';
import 'playback.dart' show NotPlayable;

/// Desktop YouTube audio extraction.
///
/// The WEB_REMIX player endpoint only returns ciphered formats that need a
/// PO token, so [Catalog.streams] cannot play anything on its own. These
/// extractors return the same `adaptiveFormats`-shaped rows that
/// [StreamResolver] already understands (`url`, `mimeType`, `bitrate` and the
/// optional `httpHeaders`), so quality caps, the 10-minute cache, expiry
/// refresh and cancellation keep working unchanged.

/// Finds a usable yt-dlp executable: `BREEZE_YTDLP`, next to the running
/// executable (bundled builds), then `PATH`.
String? locateYtDlp({Map<String, String>? environment}) {
  final env = environment ?? Platform.environment;
  final names = Platform.isWindows ? ['yt-dlp.exe'] : ['yt-dlp'];
  final explicit = env['BREEZE_YTDLP'];
  if (explicit != null && explicit.isNotEmpty && File(explicit).existsSync())
    return explicit;
  final beside = File(Platform.resolvedExecutable).parent.path;
  for (final n in names) {
    final f = File('$beside${Platform.pathSeparator}$n');
    if (f.existsSync()) return f.path;
  }
  final path = env['PATH'] ?? '';
  for (final dir in path.split(Platform.isWindows ? ';' : ':')) {
    if (dir.isEmpty) continue;
    for (final n in names) {
      final f = File('$dir${Platform.pathSeparator}$n');
      if (f.existsSync()) return f.path;
    }
  }
  return null;
}

bool _isDrcFormat(String id, String note, String url, String xtags) {
  final lowerId = id.toLowerCase();
  final lowerNote = note.toLowerCase();
  final lowerXtags = xtags.toLowerCase();
  return lowerId.endsWith('-drc') ||
      lowerNote.contains('drc') ||
      lowerXtags.contains('drc=1') ||
      url.contains('drc=1');
}

/// Converts one yt-dlp `-j` document into audio-only format rows.
/// Prefers original non-DRC streams so YouTube's Stable Volume DRC tracks do
/// not squash dynamics.
List<Json> ytDlpAudioFormats(Json info) {
  final clean = <Json>[];
  final fallback = <Json>[];
  for (final f in rows(info['formats'])) {
    final url = (f['url'] ?? '').toString();
    final acodec = (f['acodec'] ?? 'none').toString();
    final vcodec = (f['vcodec'] ?? 'none').toString();
    final protocol = (f['protocol'] ?? '').toString();
    if (!url.startsWith('https://') ||
        acodec == 'none' ||
        vcodec != 'none' ||
        protocol != 'https')
      continue;
    final ext = (f['audio_ext'] ?? f['ext'] ?? '').toString();
    final abr = f['abr'] ?? f['tbr'];
    final headers = object(f['http_headers']);
    final row = <String, Object?>{
      'url': url,
      'mimeType': ext == 'm4a' || ext == 'mp4' ? 'audio/mp4' : 'audio/$ext',
      'bitrate': abr is num ? (abr * 1000).round() : 0,
      'client': 'yt-dlp',
      'audioSampleRate': ?f['asr'],
      'audioChannels': ?f['audio_channels'],
      if (headers.isNotEmpty)
        'httpHeaders': {
          for (final e in headers.entries)
            if (e.value is String) e.key: e.value,
        },
    };
    final drc = _isDrcFormat(
      (f['format_id'] ?? '').toString(),
      (f['format_note'] ?? '').toString(),
      url,
      '',
    );
    (drc ? fallback : clean).add(row);
  }
  return clean.isNotEmpty ? clean : fallback;
}

/// YouTube gave addresses, but the audio server did not answer in time.
class _Silent implements Exception {
  final String profile;
  final List<Json> formats;
  const _Silent(this.profile, this.formats);
  @override
  String toString() => '$profile: the audio server did not answer';
}

/// Fast pure-Dart InnerTube `/youtubei/v1/player` audio extractor (~150–400 ms,
/// zero subprocess overhead). Uses YouTube's `VISIONOS` and `ANDROID_VR`
/// clients with independent cached `visitorData` sessions and an OS-matched IP
/// family (preferring IPv6 when available, matching `libmpv`/`ffmpeg` so
/// YouTube's IP-bound stream URLs never 403 on dual-stack hosts). Probes each
/// candidate URL with the same `Range: bytes=0-` request that `libmpv` sends
/// so poisoned sessions are refreshed or rotated immediately before playback.
class InnerTubeExtractor {
  static const _visionUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';
  static const _visionVer = '1.02';
  static const _visionId = '101';

  static const _vrUa =
      'com.google.android.apps.youtube.vr.oculus/1.65.10 '
      '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';
  static const _vrVer = '1.65.10';
  static const _vrId = '28';

  final HttpClient? _injectedClient;
  HttpClient? _client;
  final Map<String, InternetAddress> _hostAddrs = {};
  final Map<String, String> _visitors = {};
  final Map<String, Future<String?>> _visitorFlights = {};
  bool _preferVrNext = false;

  /// How long an audio server may stay silent before it is tried another way.
  final Duration probeTimeout;

  /// The kind of address to connect from. A stream only plays for the address
  /// it was given to: one meant for another device at home has to be IPv4,
  /// which the router shares. An IPv6 address is this device's own.
  final InternetAddressType family;

  InnerTubeExtractor([
    HttpClient? client,
    this.probeTimeout = const Duration(seconds: 4),
    this.family = InternetAddressType.IPv6,
  ]) : _injectedClient = client;

  /// Clears cached `visitorData` tokens and rotates the preferred client so a
  /// playback recovery (`refresh: true`) never reuses a poisoned session.
  void invalidateSession() {
    _visitors.clear();
    _preferVrNext = !_preferVrNext;
  }

  Future<InternetAddress?> _resolveHost(String host) async {
    final existing = _hostAddrs[host];
    if (existing != null) return existing;
    try {
      final addrs = await InternetAddress.lookup(host);
      if (addrs.isEmpty) return null;
      final picked = addrs.firstWhere(
        (a) => a.type == family,
        orElse: () => addrs.first,
      );
      if (_hostAddrs.length > 32) _hostAddrs.remove(_hostAddrs.keys.first);
      return _hostAddrs[host] = picked;
    } catch (_) {
      return null;
    }
  }

  Future<HttpClient> _ensureClient() async {
    if (_injectedClient != null) return _injectedClient;
    if (_client != null) return _client!;
    // Resolve hosts preferring IPv6 when available so Dart and libmpv/ffmpeg
    // use the exact same IP family for IP-bound googlevideo URLs.
    final c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 30);
    c.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) async {
      if (proxyHost != null && proxyHost.isNotEmpty) {
        return Socket.startConnect(proxyHost, proxyPort ?? uri.port);
      }
      final target = await _resolveHost(uri.host);
      try {
        final raw = await Socket.startConnect(target ?? uri.host, uri.port);
        if (uri.scheme == 'https') {
          return ConnectionTask.fromSocket(
            raw.socket.then((s) => SecureSocket.secure(s, host: uri.host)),
            raw.cancel,
          );
        }
        return raw;
      } catch (_) {
        _hostAddrs.remove(uri.host);
        final raw = await Socket.startConnect(uri.host, uri.port);
        if (uri.scheme == 'https') {
          return ConnectionTask.fromSocket(
            raw.socket.then((s) => SecureSocket.secure(s, host: uri.host)),
            raw.cancel,
          );
        }
        return raw;
      }
    };
    return _client = c;
  }

  Json _clientContext(String profile, [String? visitorData]) {
    if (profile == 'ANDROID_VR') {
      return {
        'clientName': 'ANDROID_VR',
        'clientVersion': _vrVer,
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'androidSdkVersion': 32,
        'osName': 'Android',
        'osVersion': '12L',
        if (visitorData != null && visitorData.isNotEmpty)
          'visitorData': visitorData,
        'hl': 'en',
        'gl': 'US',
      };
    }
    return {
      'clientName': 'VISIONOS',
      'clientVersion': _visionVer,
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
      'userAgent': _visionUa,
      'osName': 'visionOS',
      'osVersion': '26.5.23O471',
      if (visitorData != null && visitorData.isNotEmpty)
        'visitorData': visitorData,
      'hl': 'en',
      'gl': 'US',
    };
  }

  ({String ua, String id, String ver}) _clientHeaders(String profile) =>
      profile == 'ANDROID_VR'
      ? (ua: _vrUa, id: _vrId, ver: _vrVer)
      : (ua: _visionUa, id: _visionId, ver: _visionVer);

  Future<Json> _postJson(
    HttpClient client,
    String profile,
    String path,
    Json body,
    CancelToken token, {
    String? visitorData,
  }) async {
    if (token.isCancelled) throw token.cancelError!;
    final meta = _clientHeaders(profile);
    final req = await client
        .postUrl(Uri.https('www.youtube.com', path, {'prettyPrint': 'false'}))
        .timeout(const Duration(seconds: 10));
    req.headers.set('Content-Type', 'application/json');
    req.headers.set('User-Agent', meta.ua);
    req.headers.set('X-YouTube-Client-Name', meta.id);
    req.headers.set('X-YouTube-Client-Version', meta.ver);
    if (visitorData != null && visitorData.isNotEmpty) {
      req.headers.set('X-Goog-Visitor-Id', visitorData);
    }
    req.write(jsonEncode(body));
    final res = await req.close().timeout(const Duration(seconds: 10));
    if (token.isCancelled) {
      unawaited(res.drain<void>().catchError((Object _) {}));
      throw token.cancelError!;
    }
    final text = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 10));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('InnerTube $profile HTTP ${res.statusCode}');
    }
    return decodeObject(text);
  }

  Future<String?> _ensureVisitorData(
    HttpClient client,
    String profile,
    CancelToken token, {
    bool refresh = false,
  }) {
    final existing = _visitors[profile];
    if (!refresh && existing != null && existing.isNotEmpty) {
      return Future.value(existing);
    }
    if (!refresh && _visitorFlights.containsKey(profile)) {
      return _visitorFlights[profile]!;
    }
    final flight = () async {
      try {
        final data = await _postJson(
          client,
          profile,
          '/youtubei/v1/visitor_id',
          {'context': {'client': _clientContext(profile)}},
          token,
        );
        final v = (object(data['responseContext'])['visitorData'] ?? '')
            .toString();
        if (v.isNotEmpty) _visitors[profile] = v;
        return _visitors[profile];
      } catch (_) {
        return _visitors[profile];
      } finally {
        unawaited(_visitorFlights.remove(profile));
      }
    }();
    return _visitorFlights[profile] = flight;
  }

  /// Probes the stream with the exact `Range: bytes=0-` + `Icy-MetaData: 1`
  /// headers that `libmpv`/`ffmpeg` sends, then immediately cancels the body
  /// stream once the HTTP status code arrives (~30 ms). This catches 403s that
  /// a tiny `bytes=0-0` probe can miss. Null: no answer, which is not a no.
  Future<bool?> _probePlayable(
    HttpClient client,
    String url,
    String userAgent,
    CancelToken token,
  ) async {
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(probeTimeout);
      req.headers.set('User-Agent', userAgent);
      req.headers.set('Range', 'bytes=0-');
      req.headers.set('Icy-MetaData', '1');
      final res = await req.close().timeout(probeTimeout);
      final sub = res.listen((_) {}, onError: (Object _) {});
      unawaited(sub.cancel().catchError((Object _) {}));
      if (token.isCancelled) throw token.cancelError!;
      return res.statusCode >= 200 && res.statusCode < 400;
    } catch (_) {
      if (token.isCancelled) rethrow;
      _hostAddrs.remove(Uri.parse(url).host);
      return null;
    }
  }

  Future<List<Json>> _extractWithProfile(
    HttpClient client,
    String profile,
    String id,
    CancelToken token,
  ) async {
    final ua = _clientHeaders(profile).ua;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (token.isCancelled) throw token.cancelError!;
      final visitor = await _ensureVisitorData(
        client,
        profile,
        token,
        refresh: attempt > 0,
      );
      final data = await _postJson(
        client,
        profile,
        '/youtubei/v1/player',
        {
          'videoId': id,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {'client': _clientContext(profile, visitor)},
        },
        token,
        visitorData: visitor,
      );
      final status = (object(data['playabilityStatus'])['status'] ?? '')
          .toString();
      if (status == 'OK') {
        final formats = parseAdaptiveAudio(
          rows(object(data['streamingData'])['adaptiveFormats']),
          ua,
          client: profile,
        );
        if (formats.isEmpty) {
          throw StateError('$profile: no direct audio formats');
        }
        final ok = await _probePlayable(
          client,
          '${formats.last['url']}',
          ua,
          token,
        );
        if (ok ?? false) return formats;
        if (ok == null) throw _Silent(profile, formats);
        if (attempt == 0) {
          _visitors.remove(profile);
          continue;
        }
        throw StateError('$profile: stream URL returned HTTP 403');
      }
      if (attempt == 0 && status == 'LOGIN_REQUIRED') {
        _visitors.remove(profile);
        continue;
      }
      if (const {'UNPLAYABLE', 'ERROR', 'LOGIN_REQUIRED'}.contains(status)) {
        throw NotPlayable(
          '$profile: $status',
          forNow: status == 'LOGIN_REQUIRED',
        );
      }
      throw StateError('$profile: $status');
    }
    throw StateError('$profile: failed after visitor refresh');
  }

  Future<List<Json>> call(String id, CancelToken token) async {
    if (!videoId.hasMatch(id)) throw ArgumentError('Invalid YouTube ID');
    if (token.isCancelled) throw token.cancelError!;
    final client = await _ensureClient();
    final order = _preferVrNext
        ? const ['ANDROID_VR', 'VISIONOS']
        : const ['VISIONOS', 'ANDROID_VR'];
    final errors = <String>[];
    var refused = 0;
    var forNow = false;
    List<Json>? silent;
    for (final profile in order) {
      if (token.isCancelled) throw token.cancelError!;
      try {
        return await _extractWithProfile(client, profile, id, token);
      } catch (e) {
        if (token.isCancelled) rethrow;
        if (e is _Silent) silent = e.formats;
        if (e is NotPlayable) {
          refused++;
          forNow |= e.forNow;
        }
        errors.add('$e');
      }
    }
    // Nobody said no. The player waits longer, and looks the song up again.
    if (silent != null) return silent;
    if (refused == order.length) {
      throw NotPlayable(errors.join('; '), forNow: forNow);
    }
    throw StateError('InnerTube failed (${errors.join('; ')})');
  }

  /// Extracts clean, direct HTTPS audio formats from InnerTube
  /// `adaptiveFormats`, preferring original non-DRC audio over DRC/auto-dubbed
  /// tracks.
  static List<Json> parseAdaptiveAudio(
    List<Json> adaptive,
    String userAgent, {
    String? client,
  }) {
    final clean = <Json>[];
    final fallback = <Json>[];
    for (final f in adaptive) {
      final url = (f['url'] ?? '').toString();
      final mime = (f['mimeType'] ?? '').toString();
      if (!url.startsWith('https://') || !mime.startsWith('audio/')) continue;
      final audioTrack = object(f['audioTrack']);
      final trackId = (audioTrack['id'] ?? '').toString();
      final isAutoDub =
          audioTrack.isNotEmpty &&
          audioTrack['audioIsDefault'] != true &&
          !trackId.endsWith('.4');
      final xtags = (f['xtags'] ?? '').toString();
      final drc =
          f['isDrc'] == true ||
          _isDrcFormat(
            (f['itag'] ?? '').toString(),
            (f['audioQuality'] ?? '').toString(),
            url,
            xtags,
          );
      final row = <String, Object?>{
        'url': url,
        'mimeType': mime,
        'bitrate': integer(f['averageBitrate'] ?? f['bitrate']),
        'httpHeaders': {'User-Agent': userAgent},
        'client': ?client,
        'audioSampleRate': ?f['audioSampleRate'],
        'audioChannels': ?f['audioChannels'],
        'loudnessDb': ?f['loudnessDb'],
      };
      if (!drc && !isAutoDub) {
        clean.add(row);
      } else {
        fallback.add(row);
      }
    }
    return clean.isNotEmpty ? clean : fallback;
  }

  void close() {
    _client?.close();
    _client = null;
  }
}

/// Runs yt-dlp as a child process. Cancelling the token kills the process.
class YtDlpExtractor {
  final String executable;
  final Duration timeout;
  YtDlpExtractor(this.executable, {this.timeout = const Duration(seconds: 45)});

  Future<List<Json>> call(String id, CancelToken token) async {
    if (!videoId.hasMatch(id)) throw ArgumentError('Invalid YouTube ID');
    if (token.isCancelled) throw token.cancelError!;
    final process = await Process.start(executable, [
      '-j',
      '--no-playlist',
      '--no-warnings',
      '--no-progress',
      '--skip-download',
      '--',
      id,
    ]);
    final killer = token.whenCancel.then((_) => process.kill());
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    int code;
    try {
      code = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      process.kill();
      throw TimeoutException('yt-dlp timed out', timeout);
    }
    unawaited(killer);
    if (token.isCancelled) throw token.cancelError!;
    final stdout = await out;
    if (code != 0) {
      final message = (await err).trim().split('\n').lastOrNull ?? '';
      throw StateError('yt-dlp failed ($code): $message');
    }
    final formats = ytDlpAudioFormats(decodeObject(stdout));
    if (formats.isEmpty) throw StateError('yt-dlp returned no audio formats');
    return formats;
  }
}

/// Pure-Dart extraction through youtube_explode_dart's mobile clients.
class ExplodeExtractor {
  final yte.YoutubeExplode _yt;
  ExplodeExtractor([yte.YoutubeExplode? yt]) : _yt = yt ?? yte.YoutubeExplode();

  Future<List<Json>> call(String id, CancelToken token) async {
    if (token.isCancelled) throw token.cancelError!;
    Object? last;
    for (final client in [
      yte.YoutubeApiClient.androidVr,
      yte.YoutubeApiClient.ios,
    ]) {
      try {
        final manifest = await _yt.videos.streams.getManifest(
          id,
          ytClients: [client],
        );
        if (token.isCancelled) throw token.cancelError!;
        final formats = [
          for (final s in manifest.audioOnly)
            {
              'url': s.url.toString(),
              'mimeType': s.codec.mimeType,
              'bitrate': s.bitrate.bitsPerSecond,
              'client': 'youtube_explode',
            },
        ];
        if (formats.isNotEmpty) return formats;
      } on DioException {
        rethrow;
      } catch (e) {
        last = e;
      }
    }
    throw StateError('youtube_explode found no audio: $last');
  }

  void close() => _yt.close();
}

/// Tries each extractor in order and keeps the first that yields formats.
class FallbackExtractor {
  final List<({String name, ExtractAudio extract})> chain;
  final void Function(String name, Object error)? onFailure;
  FallbackExtractor(this.chain, {this.onFailure});

  Future<List<Json>> call(String id, CancelToken token) async {
    final errors = <String>[];
    NotPlayable? refused;
    for (final step in chain) {
      if (token.isCancelled) throw token.cancelError!;
      try {
        final formats = await step.extract(id, token);
        if (formats.isNotEmpty) return formats;
        errors.add('${step.name}: no formats');
      } catch (e) {
        if (token.isCancelled) rethrow;
        onFailure?.call(step.name, e);
        if (e is NotPlayable) refused = e;
        errors.add('${step.name}: $e');
      }
    }
    if (refused != null) {
      throw NotPlayable(errors.join('; '), forNow: refused.forNow);
    }
    throw StateError('No YouTube audio extractor succeeded (${errors.join('; ')})');
  }
}

/// The default Desktop chain: direct InnerTube (`VISIONOS`, ~200–400 ms),
/// then `yt-dlp` when installed or bundled, then `youtube_explode_dart`.
FallbackExtractor desktopExtractor({
  InnerTubeExtractor? innerTube,
  String? ytDlp,
  ExplodeExtractor? explode,
}) {
  final binary = ytDlp ?? locateYtDlp();
  return FallbackExtractor([
    (name: 'innertube', extract: (innerTube ?? InnerTubeExtractor()).call),
    if (binary != null) (name: 'yt-dlp', extract: YtDlpExtractor(binary).call),
    (name: 'youtube_explode', extract: (explode ?? ExplodeExtractor()).call),
  ]);
}

/// Accepts youtube.com / music.youtube.com / youtu.be links and returns the
/// video and playlist IDs they carry.
({String? video, String? playlist}) parseYouTubeUrl(String input) {
  final text = input.trim();
  if (videoId.hasMatch(text)) return (video: text, playlist: null);
  final u = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (u == null || u.host.isEmpty) return (video: null, playlist: null);
  final host = u.host.toLowerCase().replaceFirst(RegExp(r'^(www|m)\.'), '');
  String? video, playlist;
  if (host == 'youtu.be') {
    final seg = u.pathSegments.firstOrNull ?? '';
    if (videoId.hasMatch(seg)) video = seg;
  } else if (host == 'youtube.com' || host == 'music.youtube.com') {
    final v = u.queryParameters['v'] ?? '';
    if (videoId.hasMatch(v)) video = v;
    final segs = u.pathSegments;
    if (video == null &&
        segs.length >= 2 &&
        ['shorts', 'embed', 'live'].contains(segs.first) &&
        videoId.hasMatch(segs[1]))
      video = segs[1];
  } else {
    return (video: null, playlist: null);
  }
  final list = u.queryParameters['list'] ?? '';
  if (RegExp(r'^[\w-]{10,64}$').hasMatch(list)) playlist = list;
  return (video: video, playlist: playlist);
}
