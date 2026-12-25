import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'json.dart';
import 'models.dart';
import 'platform.dart';

enum ScrobbleService {
  lastfm('Last.fm'),
  listenbrainz('ListenBrainz');

  final String label;
  const ScrobbleService(this.label);
}

/// What went wrong, in words for the listener. [again] when it may pass.
class ScrobbleError implements Exception {
  final String message;
  final bool again, signedOut;
  const ScrobbleError(this.message, {this.again = false, this.signedOut = false});
  @override
  String toString() => message;
}

/// One listen, as the services want it.
class Listen {
  final String artist, title, album, id;
  final int seconds;

  /// When it began, in seconds since 1970.
  final int at;
  const Listen({
    required this.artist,
    required this.title,
    this.album = '',
    this.id = '',
    this.seconds = 0,
    required this.at,
  });

  /// Only songs count: not radio, podcasts, recitations or short clips.
  static Listen? of(Track track, int at) {
    if (track.live || track.kind != 'music' || track.source != 'youtube') {
      return null;
    }
    if (track.duration > 0 && track.duration <= 30) return null;
    final data = object(track.toJson()['catalog']);
    final first = rows(data['artists']).firstOrNull?['name'];
    final artist = '${first ?? track.artist}'
        .replaceFirst(RegExp(r' - Topic$'), '')
        .trim();
    if (artist.isEmpty || track.title.trim().isEmpty) return null;
    return Listen(
      artist: artist,
      title: track.title.trim(),
      album: '${object(data['album'])['title'] ?? ''}',
      id: track.id,
      seconds: track.duration.round(),
      at: at,
    );
  }

  static Listen? fromJson(Json j) =>
      integer(j['at']) <= 0 || j['title'] is! String || j['artist'] is! String
      ? null
      : Listen(
          artist: j['artist'] as String,
          title: j['title'] as String,
          album: '${j['album'] ?? ''}',
          id: '${j['id'] ?? ''}',
          seconds: integer(j['seconds']),
          at: integer(j['at']),
        );
  Json toJson() => {
    'artist': artist,
    'title': title,
    if (album.isNotEmpty) 'album': album,
    if (id.isNotEmpty) 'id': id,
    'seconds': seconds,
    'at': at,
  };

  /// Half of the song or four minutes, whichever comes first.
  double get due =>
      seconds <= 0 ? 240 : (seconds / 2).clamp(0, 240).toDouble();
}

/// Tells Last.fm and ListenBrainz what was played, for those who turn it on.
/// Keys live only in the system's password store; what could not be sent
/// waits, without any key, in Breeze's own data.
class Scrobbler {
  final Dio http;
  final SecureStorage vault;
  final Future<Json?> Function() load;
  final Future<void> Function(Json) save;
  final DateTime Function() now;

  /// Breeze's own Last.fm key, when a build was given one:
  /// `--dart-define=LASTFM_KEY=… --dart-define=LASTFM_SECRET=…`.
  final String appKey, appSecret;
  void Function()? onChanged;

  Scrobbler(
    this.http, {
    required this.vault,
    required this.load,
    required this.save,
    DateTime Function()? now,
    this.appKey = const String.fromEnvironment('LASTFM_KEY'),
    this.appSecret = const String.fromEnvironment('LASTFM_SECRET'),
  }) : now = now ?? DateTime.now;

  static const _vaultKey = 'breeze.scrobble';
  static const _most = 200;

  /// Last.fm takes nothing older than two weeks.
  static const _oldest = 13 * 86400;

  final _on = <ScrobbleService>{};
  final _names = <ScrobbleService, String>{};
  final _waiting = {for (final s in ScrobbleService.values) s: <Listen>[]};
  final _trouble = <ScrobbleService, String>{};
  final _sending = <ScrobbleService>{};
  final _pause = <ScrobbleService, int>{};
  final _retry = <ScrobbleService, Timer>{};
  Json? _keys;
  bool _closed = false;

  bool get needsOwnKey => appKey.isEmpty || appSecret.isEmpty;
  bool connected(ScrobbleService s) => _names.containsKey(s);
  bool enabled(ScrobbleService s) => _on.contains(s) && connected(s);

  /// The account's name.
  String name(ScrobbleService s) => _names[s] ?? '';
  int waiting(ScrobbleService s) => _waiting[s]!.length;

  /// Why nothing is being sent, or empty.
  String problem(ScrobbleService s) => _trouble[s] ?? '';

  Future<void> start() async {
    final kept = object(await load());
    for (final s in ScrobbleService.values) {
      final j = object(kept[s.name]);
      if (j['name'] is! String) continue;
      _names[s] = j['name'] as String;
      if (j['on'] == true) _on.add(s);
      _waiting[s]!.addAll(rows(j['waiting']).map(Listen.fromJson).nonNulls);
    }
    for (final s in _on.toList()) {
      unawaited(_flush(s));
    }
  }

  Future<void> _save() => save({
    for (final s in ScrobbleService.values)
      if (connected(s))
        s.name: {
          'name': _names[s],
          'on': _on.contains(s),
          'waiting': [for (final l in _waiting[s]!) l.toJson()],
        },
  });

  void _changed() {
    if (!_closed) onChanged?.call();
  }

  // ---- Keys ----
  Future<Json> _secrets() async {
    if (_keys case final keys?) return keys;
    final raw = await vault.read(_vaultKey);
    return _keys = raw == null ? {} : decodeObject(raw);
  }

  Future<void> _keep(ScrobbleService s, Json? value) async {
    try {
      final all = {...await _secrets()};
      value == null ? all.remove(s.name) : all[s.name] = value;
      await vault.write(_vaultKey, all.isEmpty ? null : jsonEncode(all));
      _keys = all;
    } catch (_) {
      throw const ScrobbleError(
        'This device has no safe place for passwords right now, so Breeze did not save it.',
      );
    }
  }

  Future<void> _joined(ScrobbleService s, Json secret, String name) async {
    await _keep(s, secret);
    _names[s] = name;
    _on.add(s);
    _trouble.remove(s);
    await _save();
    _changed();
  }

  Future<void> setEnabled(ScrobbleService s, bool on) async {
    if (!connected(s)) return;
    if (on) {
      _on.add(s);
      _trouble.remove(s);
    } else {
      _on.remove(s);
      _waiting[s]!.clear();
    }
    await _save();
    _changed();
  }

  Future<void> disconnect(ScrobbleService s) async {
    _on.remove(s);
    _names.remove(s);
    _waiting[s]!.clear();
    _trouble.remove(s);
    _retry.remove(s)?.cancel();
    await _save();
    _changed();
    await _keep(s, null);
  }

  // ---- ListenBrainz ----
  static const listenBrainzTokenPage = 'https://listenbrainz.org/settings/';

  Future<void> connectListenBrainz(String token) async {
    final key = token.trim();
    if (!RegExp(r'^[\w-]{16,64}$').hasMatch(key)) {
      throw const ScrobbleError('That does not look like a token.');
    }
    final answer = await _listenBrainz('validate-token', key);
    if (answer['valid'] != true) {
      throw const ScrobbleError('ListenBrainz does not know that token.');
    }
    await _joined(ScrobbleService.listenbrainz, {
      'token': key,
    }, '${answer['user_name'] ?? ''}');
  }

  Future<Json> _listenBrainz(String path, String token, [Json? body]) async {
    final r = await _ask(
      () => http.requestUri<Object?>(
        Uri.https('api.listenbrainz.org', '/1/$path'),
        data: body,
        options: _options(body == null ? 'GET' : 'POST', {
          'Authorization': 'Token $token',
        }),
      ),
    );
    final code = r.statusCode ?? 0;
    if (code == 401) {
      throw const ScrobbleError(
        'ListenBrainz does not know that token.',
        signedOut: true,
      );
    }
    if (code == 429 || code >= 500) throw _later;
    if (code != 200) throw const ScrobbleError('It was not accepted.');
    return object(r.data);
  }

  static Json _brainz(Listen l, {bool playing = false}) => {
    if (!playing) 'listened_at': l.at,
    'track_metadata': {
      'artist_name': l.artist,
      'track_name': l.title,
      if (l.album.isNotEmpty) 'release_name': l.album,
      'additional_info': {
        'media_player': 'Breeze',
        'submission_client': 'Breeze',
        'music_service': 'music.youtube.com',
        if (l.seconds > 0) 'duration': l.seconds,
      },
    },
  };

  // ---- Last.fm ----
  static const lastFmKeyPage = 'https://www.last.fm/api/account/create';
  ({String key, String secret, String token})? _asked;

  /// The page where the listener lets Breeze in. [finishLastFm] says when.
  Future<String> startLastFm({String key = '', String secret = ''}) async {
    if (needsOwnKey) {
      final hex = RegExp(r'^[a-fA-F0-9]{32}$');
      if (!hex.hasMatch(key.trim()) || !hex.hasMatch(secret.trim())) {
        throw const ScrobbleError(
          'A key and a secret have 32 letters and digits each.',
        );
      }
    }
    final own = needsOwnKey
        ? (key: key.trim(), secret: secret.trim())
        : (key: appKey, secret: appSecret);
    final answer = await _lastFm('auth.getToken', own.key, own.secret);
    final token = '${answer['token'] ?? ''}';
    if (token.isEmpty) throw const ScrobbleError('It was not accepted.');
    _asked = (key: own.key, secret: own.secret, token: token);
    return Uri.https('www.last.fm', '/api/auth/', {
      'api_key': own.key,
      'token': token,
    }).toString();
  }

  /// False while the listener has not said yes on Last.fm.
  Future<bool> finishLastFm() async {
    final asked = _asked;
    if (asked == null) return false;
    final Json answer;
    try {
      answer = await _lastFm('auth.getSession', asked.key, asked.secret, {
        'token': asked.token,
      });
    } on _NotYet {
      return false;
    }
    final session = object(answer['session']);
    if ('${session['key'] ?? ''}'.isEmpty) return false;
    if (!identical(_asked, asked)) return false;
    _asked = null;
    await _joined(ScrobbleService.lastfm, {
      'key': asked.key,
      'secret': asked.secret,
      'session': '${session['key']}',
    }, '${session['name'] ?? ''}');
    return true;
  }

  void cancelLastFm() => _asked = null;

  /// Every value in order of its name, then the secret.
  static String signature(Map<String, String> values, String secret) {
    final names = values.keys.toList()..sort();
    final text = [for (final n in names) '$n${values[n]}'].join() + secret;
    return md5.convert(utf8.encode(text)).toString();
  }

  Future<Json> _lastFm(
    String method,
    String key,
    String secret, [
    Map<String, String> more = const {},
  ]) async {
    final values = {'method': method, 'api_key': key, ...more};
    final r = await _ask(
      () => http.postUri<Object?>(
        Uri.https('ws.audioscrobbler.com', '/2.0/'),
        data: {
          ...values,
          'api_sig': signature(values, secret),
          'format': 'json',
        },
        options: _options('POST', const {})
          ..contentType = Headers.formUrlEncodedContentType,
      ),
    );
    final body = object(r.data);
    switch (integer(body['error'])) {
      case 0:
        if ((r.statusCode ?? 500) >= 400) throw _later;
        return body;
      case 14:
        throw const _NotYet();
      case 4 || 9 || 15 || 17:
        throw const ScrobbleError(
          'Last.fm wants you to connect again.',
          signedOut: true,
        );
      case 10 || 13 || 26:
        throw const ScrobbleError(
          'Last.fm does not accept that key and secret.',
          signedOut: true,
        );
      case 8 || 11 || 16 || 29:
        throw _later;
      default:
        throw const ScrobbleError('It was not accepted.');
    }
  }

  static const _later = ScrobbleError(
    'Could not reach it right now.',
    again: true,
  );

  static Options _options(String method, Map<String, String> headers) =>
      Options(
        method: method,
        headers: headers,
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        validateStatus: (_) => true,
      );

  /// Errors never carry the request, which holds a key.
  static Future<Response<Object?>> _ask(
    Future<Response<Object?>> Function() send,
  ) async {
    try {
      return await send();
    } catch (_) {
      throw _later;
    }
  }

  // ---- What was heard ----
  Track? _track;
  Listen? _listen;
  double _heard = 0;
  bool _counted = false;

  /// From the listening recorder: only sound that really played.
  void heard(Track track, {double seconds = 0, bool started = false}) {
    if (_on.isEmpty) return;
    if (started || track.id != _track?.id) {
      _track = track;
      _heard = 0;
      _counted = false;
      _listen = Listen.of(track, now().millisecondsSinceEpoch ~/ 1000);
      if (_listen case final l? when started) {
        for (final s in _on) {
          unawaited(_playing(s, l));
        }
      }
    }
    _heard += seconds;
    final listen = _listen;
    if (_counted || listen == null || _heard < listen.due) return;
    _counted = true;
    for (final s in _on.toList()) {
      final list = _waiting[s]!..add(listen);
      if (list.length > _most) list.removeRange(0, list.length - _most);
      unawaited(_flush(s));
    }
    unawaited(_save());
  }

  Future<void> _playing(ScrobbleService s, Listen l) async {
    try {
      final secret = object((await _secrets())[s.name]);
      if (secret.isEmpty) return;
      if (s == ScrobbleService.listenbrainz) {
        await _listenBrainz('submit-listens', '${secret['token']}', {
          'listen_type': 'playing_now',
          'payload': [_brainz(l, playing: true)],
        });
      } else {
        await _lastFm('track.updateNowPlaying', '${secret['key']}',
            '${secret['secret']}', {
          'sk': '${secret['session']}',
          ..._fields(l),
        });
      }
    } catch (_) {
      // It is only a sign of life; the listen itself is what counts.
    }
  }

  static Map<String, String> _fields(Listen l, [String at = '']) => {
    'artist$at': l.artist,
    'track$at': l.title,
    if (l.album.isNotEmpty) 'album$at': l.album,
    if (l.seconds > 0) 'duration$at': '${l.seconds}',
  };

  Future<void> _submit(ScrobbleService s, List<Listen> batch) async {
    final Json secret;
    try {
      secret = object((await _secrets())[s.name]);
    } catch (_) {
      throw _later;
    }
    if (secret.isEmpty) {
      throw const ScrobbleError('Connect it again.', signedOut: true);
    }
    if (s == ScrobbleService.listenbrainz) {
      await _listenBrainz('submit-listens', '${secret['token']}', {
        'listen_type': batch.length == 1 ? 'single' : 'import',
        'payload': [for (final l in batch) _brainz(l)],
      });
    } else {
      await _lastFm('track.scrobble', '${secret['key']}',
          '${secret['secret']}', {
        'sk': '${secret['session']}',
        for (final (i, l) in batch.indexed) ...{
          ..._fields(l, '[$i]'),
          'timestamp[$i]': '${l.at}',
        },
      });
    }
  }

  /// Sends what waits, oldest first; keeps it when there is no connection.
  Future<void> _flush(ScrobbleService s) async {
    if (!_sending.add(s)) return;
    _retry.remove(s)?.cancel();
    try {
      final list = _waiting[s]!;
      while (!_closed && enabled(s) && list.isNotEmpty) {
        final limit = now().millisecondsSinceEpoch ~/ 1000 - _oldest;
        list.removeWhere((l) => l.at < limit);
        final batch = list.take(50).toList();
        if (batch.isEmpty) {
          await _save();
          break;
        }
        try {
          await _submit(s, batch);
          _pause.remove(s);
        } on ScrobbleError catch (e) {
          if (e.signedOut) {
            if (_trouble[s] != e.message) {
              _trouble[s] = e.message;
              _changed();
            }
            return;
          }
          if (e.again) return _tryLater(s);
          // Refused for good: asking again would change nothing.
        }
        list.removeWhere(batch.contains);
        if (_trouble.remove(s) != null) _changed();
        await _save();
      }
    } finally {
      _sending.remove(s);
    }
  }

  void _tryLater(ScrobbleService s) {
    if (_closed) return;
    final minutes = _pause[s] = ((_pause[s] ?? 0) * 2).clamp(1, 32);
    _retry[s] = Timer(Duration(minutes: minutes), () => unawaited(_flush(s)));
  }

  void close() {
    _closed = true;
    for (final t in _retry.values) {
      t.cancel();
    }
    _retry.clear();
  }
}

class _NotYet implements Exception {
  const _NotYet();
}
