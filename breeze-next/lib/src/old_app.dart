import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'equalizer.dart' as eq;
import 'json.dart';
import 'models.dart';
import 'platform.dart';
import 'queue.dart';
import 'storage.dart';
import 'wire.dart';

/// What Breeze 0.6 kept outside its files, read by Android on the first start
/// after the update.
class OldAppData {
  /// The web page's own storage: the library, and what Cloud Sync last saw.
  final Map<String, String> web;

  /// The signed-in account: `access`, `refresh`, `user` and `device`.
  final Map<String, String> account;

  /// Saved backup codes by the SHA-256 of the account's email.
  final Map<String, List<String>> codes;
  const OldAppData({
    this.web = const {},
    this.account = const {},
    this.codes = const {},
  });
}

/// How an update from Breeze 0.6 went, for the log and the tests.
class OldAppResult {
  final int playlists, songs, downloads, lost;
  const OldAppResult(this.playlists, this.songs, this.downloads, this.lost);
  @override
  String toString() =>
      'playlists=$playlists songs=$songs downloads=$downloads lost=$lost';
}

/// Brings everything from Breeze 0.6 into the new app, once. [files] is the
/// folder both use. Whatever cannot be read is left out, and everything else
/// still comes over. The old library stays where it is.
class OldAppImport {
  static const libraryKey = 'melo.library.v1';
  static const _done = 'oldApp', _defaults = 'oldAppDefaults';

  final BreezeDb db;
  final SecureStorage vault;
  final Directory files;
  final String cloud;
  OldAppImport({
    required this.db,
    required this.vault,
    required this.files,
    required this.cloud,
  });

  int _lost = 0;

  Future<bool> get needed async => await db.state(_done) == null;

  /// After a failed import: remembers the [settings] the app started with, so
  /// the next try can tell them from choices made since.
  static Future<void> startedWithout(BreezeDb db, Json settings) async {
    if (await db.state(_defaults) == null) {
      await db.saveState(_defaults, settings);
    }
  }

  Future<OldAppResult> run(OldAppData old) async {
    _lost = 0;
    final saved = _decode(old.web[libraryKey]);
    final reactions = object(
      (await _file('playback-reactions.json'))['pendingForWeb'],
    );
    final now = await db.library();
    final library = _merge(now, _library(saved, reactions));
    final offline = await _file('offline-audio/library.json');
    final downloads = await _downloads(rows(offline['items']));
    final user = _decode(old.account['user']);
    final id = '${user['id'] ?? ''}';
    final defaults = await db.state(_defaults) ?? {};
    final chosen = {...?await db.state('settings')}
      ..removeWhere(
        (key, value) =>
            defaults.containsKey(key) &&
            jsonEncode(defaults[key]) == jsonEncode(value),
      );
    final settings = {
      ..._settings(object(saved['settings']), object(offline['settings'])),
      ..._names(old.web),
      if (_recent(saved) case final recent when recent.isNotEmpty)
        'recentSearches': recent,
      if (_artists(old.web) case final known when known.isNotEmpty)
        'knownArtists': known,
      // Someone who already used the new app keeps what they set there.
      ...chosen,
    };
    var queue = await db.state('queue');
    if (rows(queue?['entries']).isEmpty) {
      queue = _queue(await _file('playback-state.json')) ?? queue;
    }
    final meta = _decode(old.web['breeze.cloud.meta.v1']);

    if (id.isNotEmpty) await _account(old, user, id);
    await db.transaction(() async {
      await db.saveLibrary(library);
      if (saved.isNotEmpty) await db.saveState('settings', settings);
      if (queue != null) await db.saveState('queue', queue);
      if (old.account['device'] case final String device
          when device.isNotEmpty && await db.state('device') == null) {
        await db.saveState('device', {'id': device});
      }
      if (id.isNotEmpty &&
          object(meta['baselineDoc'])['schemaVersion'] == 1 &&
          await db.baseline(id) == null) {
        await db.saveState('cloud/$id', {
          'baselineDoc': meta['baselineDoc'],
          'serverRevision': integer(meta['serverRevision']),
        });
      }
      for (final d in downloads) {
        if (await db.download(d.track.id) == null) await db.saveDownload(d);
      }
      await db.saveState(_done, {'at': DateTime.now().millisecondsSinceEpoch});
    });
    await _tidy(rows(offline['items']));
    return OldAppResult(
      library.playlists.length,
      library.tracks.length,
      downloads.length,
      _lost,
    );
  }

  // ---- Reading ----
  Json _decode(String? text) {
    if (text == null || text.isEmpty) return {};
    try {
      return object(jsonDecode(text));
    } catch (_) {
      _lost++;
      return {};
    }
  }

  Future<Json> _file(String name) async {
    final file = File('${files.path}/$name');
    try {
      if (await file.exists()) return _decode(await file.readAsString());
    } catch (_) {
      _lost++;
    }
    return {};
  }

  T? _try<T>(T Function() read) {
    try {
      return read();
    } catch (_) {
      _lost++;
      return null;
    }
  }

  /// The three songs that came with the first versions are not songs anymore.
  List<Json> _tracks(Object? list) => [
    for (final t in rows(list))
      if (t['source'] != 'local-demo')
        if (_try(() => Track.fromJson(t)) != null) t,
  ];

  // ---- The library ----
  Library _library(Json old, Json reactions) {
    if (old.isEmpty) return Library.empty();
    final playlists = [
      for (final p in rows(old['playlists']).take(500))
        if (_try(
              () => Playlist.fromJson({...p, 'tracks': _tracks(p['tracks'])}),
            )
            case final Playlist list)
          list.toJson(),
    ];
    return Library.fromJson({
      ...old,
      'version': 1,
      'playlists': playlists,
      'knownTracks': _tracks(old['knownTracks']),
      'history': _tracks(old['history']),
      // Likes made from the lock screen that the page had not seen yet.
      'reactions': {...object(old['reactions']), ...reactions}
        ..removeWhere((_, v) => v != 'like' && v != 'dislike'),
      'subscriptions': [
        for (final f in rows(old['subscriptions']))
          if (_try(
                () => Library.fromJson({
                  'version': 1,
                  'playlists': const <Json>[],
                  'subscriptions': [f],
                }).subscriptions,
              )
              case final List<Json> kept)
            ...kept,
      ],
    });
  }

  /// Only when the new app was used before the old data could be read: what is
  /// there stays, and the old one adds to it.
  Library _merge(Library now, Library old) {
    final a = now.toJson(), b = old.toJson();
    if (now.playlists.isEmpty && now.tracks.isEmpty) return old;
    List<Json> join(String key) {
      final ids = {for (final t in rows(a[key])) t['id']};
      return [
        ...rows(a[key]),
        for (final t in rows(b[key]))
          if (!ids.contains(t['id'])) t,
      ];
    }

    return Library.fromJson({
      ...b,
      ...a,
      for (final key in [
        'settings',
        'preferences',
        'reactions',
        'resume',
        'completedEpisodes',
        'dismissedTracks',
        'listeningStats',
        'searchHistory',
      ])
        key: {...object(b[key]), ...object(a[key])},
      for (final key in [
        'playlists',
        'knownTracks',
        'history',
        'subscriptions',
      ])
        key: join(key),
    });
  }

  // ---- Settings ----
  Json _settings(Json s, Json offline) {
    if (s.isEmpty) return const {};
    final modes = {
      'music': true,
      'podcasts': true,
      'quran': false,
      ...object(s['enabledModes']),
    };
    final on = [
      for (final m in ['music', 'podcasts', 'quran'])
        if (modes[m] == true) m,
    ];
    final sound = object(s['equalizer']);
    final preset = '${sound['preset'] ?? 'flat'}', bands = sound['bands'];
    final headset = preset.startsWith('autoeq:') ? preset.substring(7) : null;
    return {
      'theme': s['theme'],
      'accent': s['accent'],
      if (s['oledArtworkTint'] == true) 'oledGlow': true,
      'openingAnimation': s['openingAnimation'],
      'quality': s['quality'],
      'normalizeVolume': s['normalization'] != false,
      'autoplay': s['autoplay'] != false,
      'crossfade': integer(s['crossfadeSeconds']),
      'language': s['appLanguage'] ?? 'system',
      'musicRegion': s['musicRegion'],
      'eqEnabled': sound['enabled'] == true,
      if (headset != null && eq.autoEq.containsKey(headset)) ...{
        'eqPreset': 'flat',
        'autoEq': headset,
      } else if (bands is List && bands.length == 10) ...{
        'eqPreset': eq.presets.containsKey(preset) ? preset : 'custom',
        'eqBands': [for (final b in bands) b is num ? b.round() : 0],
      },
      'wifiOnlyDownloads': offline['wifiOnly'] != false,
      'cacheAudio': offline['cacheEnabled'] != false,
      'modes': on.isEmpty ? ['music'] : on,
      if (on.length != 2 || on.contains('quran')) 'modesChosen': true,
    };
  }

  Json _names(Map<String, String> web) {
    final name =
        _decode(web['breeze.username.profile.v1'])['name'] ??
        web['breeze.username.v1'] ??
        web['breeze.together.name.v1'];
    return {
      if (name is String && name.trim().isNotEmpty) 'profileName': name.trim(),
    };
  }

  /// Artists opened before, which Search finds without a connection.
  List<Json> _artists(Map<String, String> web) {
    try {
      final saved = jsonDecode(web['breeze.knownArtists.v1'] ?? '[]');
      return [
        for (final a in rows(saved).take(200))
          if (a['id'] is String && a['title'] is String)
            {
              'id': a['id'],
              'title': a['title'],
              'thumbnail': '${a['thumbnail'] ?? ''}',
            },
      ];
    } on FormatException {
      return const [];
    }
  }

  List<String> _recent(Json old) {
    final found = <String>{
      for (final list in object(old['searchHistory']).values)
        if (list is List) ...list.whereType<String>(),
    };
    return found.take(20).toList();
  }

  /// What was playing, paused at the same place.
  Json? _queue(Json old) {
    final entries = <Json>[];
    var index = 0;
    for (final (i, t) in rows(old['queue']).indexed) {
      if (t['source'] == 'local-demo') continue;
      final entry = _try(() => QueueEntry.fromJson(t));
      if (entry == null) continue;
      if (i == integer(old['index'])) index = entries.length;
      entries.add(entry.toJson());
    }
    if (entries.isEmpty) return null;
    final start = index > 50 ? index - 50 : 0;
    return {
      'entries': entries.skip(start).take(300).toList(),
      'index': index - start,
      'position': integer(old['positionMs']),
    };
  }

  // ---- The account ----
  Future<void> _account(OldAppData old, Json user, String id) async {
    final access = old.account['access'] ?? '';
    final refresh = old.account['refresh'] ?? '';
    final key = 'breeze.${cloudBase(cloud)}.session';
    try {
      if (refresh.isNotEmpty && await vault.read(key) == null) {
        await vault.write(
          key,
          jsonEncode({
            'user': user,
            'accessToken': access,
            'refreshToken': refresh,
          }),
        );
      }
      final email = '${user['email'] ?? ''}'.trim().toLowerCase();
      final codes = old.codes['${sha256.convert(utf8.encode(email))}'];
      final kept = 'backup-codes.${sha256.convert(utf8.encode(id))}';
      if (codes != null && codes.isNotEmpty && await vault.read(kept) == null) {
        await vault.write(kept, jsonEncode(codes));
      }
    } catch (_) {
      // They can sign in again; the music must not wait for that.
      _lost++;
    }
  }

  // ---- Downloads ----
  static final _name = RegExp(r'^[\w-]{1,80}$');
  File _old(String id) => File('${files.path}/offline-audio/$id.audio');
  File _new(String id) => File('${files.path}/downloads/$id.audio');

  /// Finished songs only change folders. Everything else starts again.
  Future<List<Download>> _downloads(List<Json> items) async {
    final found = <Download>[];
    for (final item in items) {
      if (item['saved'] != true) continue;
      final track = _try(() => Track.fromJson(object(item['track'])));
      if (track == null || !_name.hasMatch(track.id)) continue;
      var status = switch (item['status']) {
        'complete' => DownloadStatus.complete,
        'paused' => DownloadStatus.paused,
        _ => DownloadStatus.queued,
      };
      var bytes = 0;
      if (status == DownloadStatus.complete) {
        bytes = integer(item['bytes']);
        if (!await _move(track.id, bytes)) {
          status = DownloadStatus.queued;
          bytes = 0;
        }
      }
      found.add(Download(track, status, bytes: bytes));
    }
    return found;
  }

  Future<bool> _move(String id, int bytes) async {
    try {
      final there = _new(id), here = _old(id);
      if (bytes <= 0) return false;
      if (await there.exists()) return await there.length() == bytes;
      if (!await here.exists() || await here.length() != bytes) return false;
      await there.parent.create(recursive: true);
      await here.rename(there.path);
      return true;
    } catch (_) {
      _lost++;
      return false;
    }
  }

  /// Songs 0.6 kept only for a while, and halves of downloads, would sit there
  /// forever.
  Future<void> _tidy(List<Json> items) async {
    for (final item in items) {
      final id = '${item['id']}';
      if (!_name.hasMatch(id)) continue;
      final keep = item['saved'] == true && item['status'] == 'complete';
      for (final f in [
        _old(id),
        File('${files.path}/offline-audio/$id.part'),
      ]) {
        try {
          // A whole song still here could not be moved: that one stays.
          if (!await f.exists() ||
              keep && await f.length() == integer(item['bytes'])) {
            continue;
          }
          await f.delete();
        } catch (_) {}
      }
    }
  }
}
