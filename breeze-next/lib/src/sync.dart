import 'dart:convert';
import 'dart:math';
import 'account.dart';
import 'json.dart';
import 'models.dart';
import 'storage.dart';

const _settings = {
  'musicRegion': 'auto',
  'personalization': true,
  'autoplay': true,
  'discovery': 'balanced',
  'allowRepeats': true,
};
const _prefs = <String, Json>{
  'music': {'genres': [], 'artists': []},
  'podcasts': {'topics': [], 'shows': []},
  'quran': {'reciters': [], 'reciter': '', 'surahs': []},
};
const _fields = {
  'reactions': 'value',
  'dismissedTracks': 'at',
  'subscriptions': 'feed',
  'resume': '',
  'completedEpisodes': 'at',
};
const _limits = {
  'playlists': 500,
  'subscriptions': 500,
  'reactions': 20000,
  'resume': 200,
  'completedEpisodes': 2000,
  'dismissedTracks': 2000,
};
Json _plain(Json j) => {...j}..remove('updatedAt');
int _stamp(Json j) => max(integer(j['updatedAt']), integer(j['deletedAt']));
bool _dead(Json j) => integer(j['deletedAt']) > 0;
Json _byId(Object? list) => {for (final e in rows(list)) e['id'] as String: e};
Json _versioned(
  Json current,
  Json before,
  int now, {
  String field = '',
  String section = '',
}) {
  final result = <String, dynamic>{};
  for (final e in current.entries) {
    final prev = object(before[e.key]);
    final item = field.isEmpty
        ? object(e.value)
        : <String, dynamic>{field: e.value};
    final unchanged = !_dead(prev) && same(_plain(prev), _plain(item));
    final stamp = section == 'resume'
        ? integer(item['updatedAt'])
        : section == 'listeningStats'
        ? max(now, integer(item['lastPlayed']))
        : now;
    result[e.key] = {
      ...item,
      'updatedAt': unchanged && integer(prev['updatedAt']) > 0
          ? prev['updatedAt']
          : stamp == 0
          ? now
          : stamp,
    };
  }
  if (_limits.containsKey(section)) {
    for (final e in before.entries) {
      if (result.length >= _limits[section]!) break;
      if (result.containsKey(e.key)) continue;
      final prev = object(e.value),
          at = _dead(prev) ? integer(prev['deletedAt']) : now;
      if (now - at <= 90 * 86400000)
        result[e.key] = {
          if (section == 'playlists') 'id': e.key,
          'deletedAt': at,
          'updatedAt': at,
        };
    }
  }
  return result;
}

Json _known(Json doc, Iterable<Json> sources) {
  final items = [
    for (final p in rows(doc['playlists'])) ...rows(p['tracks']),
    ...rows(doc['history']['items']),
  ];
  final ids = {
    for (final t in items) t['id'],
    for (final k in [
      'reactions',
      'resume',
      'completedEpisodes',
      'listeningStats',
    ])
      for (final e in object(doc[k]).entries)
        if (!_dead(object(e.value))) e.key,
  };
  int score(Json t) =>
      (t['thumbnail'] != '' ? 2 : 0) +
      (rows(t['catalog']?['artists']).isNotEmpty ? 2 : 0) +
      (t['catalog']?['album']?['id'] != null ? 1 : 0) +
      (t['podcast'] != null ? 2 : 0) +
      (integer(t['duration']) > 0 ? 1 : 0);
  final best = <String, Json>{};
  for (final t in [...sources, ...items]) {
    final id = t['id'] as String;
    if (best[id] == null || score(t) > score(best[id]!)) best[id] = t;
  }
  return {
    for (final id in ids.where(best.containsKey).take(5000))
      id as String: best[id],
  };
}

Json cloudDocument(Library library, int now, {Json baseline = const {}}) {
  final s = library.toJson(), doc = <String, dynamic>{'schemaVersion': 1};
  doc['playlists'] = _versioned(
    _byId(s['playlists']),
    _byId(baseline['playlists']),
    now,
    section: 'playlists',
  ).values.toList();
  for (final e in _fields.entries) {
    final k = e.key;
    doc[k] = _versioned(
      k == 'subscriptions' ? _byId(s[k]) : object(s[k]),
      object(baseline[k]),
      now,
      field: e.value,
      section: k,
    );
  }
  doc['settings'] = _versioned(
    {for (final e in _settings.entries) e.key: s['settings'][e.key] ?? e.value},
    object(baseline['settings']),
    now,
    field: 'value',
  );
  doc['preferences'] = _versioned(
    {
      for (final e in _prefs.entries)
        e.key: {
          for (final f in e.value.entries)
            f.key: s['preferences'][e.key]?[f.key] ?? f.value,
        },
    },
    object(baseline['preferences']),
    now,
  );
  doc['listeningStats'] = _versioned(
    object(s['listeningStats']),
    object(baseline['listeningStats']),
    now,
    section: 'listeningStats',
  );
  for (final key in ['history', 'searchHistory']) {
    final hist = key == 'history', old = object(baseline[key]);
    final fields = hist ? ['items'] : _prefs.keys;
    final items = <String, dynamic>{
      for (final k in fields) k: hist ? s[key] : s[key][k] ?? [],
    };
    final previous = {for (final k in fields) k: old[k] ?? []};
    final cleared =
        items.values.every((v) => (v as List).isEmpty) &&
        previous.values.any((v) => (v as List).isNotEmpty);
    doc[key] = {
      ...items,
      'clearedAt': max(
        integer(old['clearedAt']),
        cleared
            ? now
            : min(
                now,
                integer(s[hist ? 'historyClearedAt' : 'searchClearedAt']),
              ),
      ),
      'updatedAt': same(items, previous) && integer(old['updatedAt']) != 0
          ? old['updatedAt']
          : now,
    };
  }
  doc['knownTracks'] = _known(doc, rows(s['knownTracks']));
  return doc;
}

Json _winner(Json a, Json b, {bool playlist = false}) {
  if (_stamp(a) != _stamp(b)) return _stamp(a) > _stamp(b) ? a : b;
  if (playlist && _dead(a) && !_dead(b)) return a;
  if (!playlist && _dead(a) != _dead(b)) return _dead(a) ? b : a;
  return jsonEncode(b).compareTo(jsonEncode(a)) > 0 ? b : a;
}

bool _starter(Json p) =>
    !_dead(p) &&
    p['kind'] == null &&
    (p['id'] == 'evening' &&
            p['name'] == 'Evening, unhurried.' &&
            rows(p['tracks']).every((t) => t['source'] == 'local-demo') ||
        p['id'] == 'focus' &&
            p['name'] == 'A place to focus' &&
            rows(p['tracks']).isEmpty);
List<Json> _mergeLists(Json a, Json b, bool initial) {
  bool custom(Json map) =>
      map.values.whereType<Json>().any((p) => !_dead(p) && !_starter(p));
  final out = <Json>[];
  for (final id in {...b.keys, ...a.keys}) {
    final left = object(a[id]), right = object(b[id]);
    if (initial &&
        (_starter(left) && right.isEmpty && custom(b) ||
            _starter(right) && left.isEmpty && custom(a)))
      continue;
    if (left.isEmpty || right.isEmpty) {
      out.add(left.isEmpty ? right : left);
      continue;
    }
    if (initial && !_dead(left) && !_dead(right)) {
      if (_starter(left) != _starter(right)) {
        out.add(_starter(left) ? right : left);
        continue;
      }
      final primary = _stamp(right) >= _stamp(left) ? right : left,
          other = identical(primary, left) ? right : left;
      final tracks = rows(primary['tracks']),
          ids = tracks.map((t) => t['id']).toSet();
      out.add({
        ...primary,
        'tracks': [
          ...tracks,
          ...rows(other['tracks']).where((t) => ids.add(t['id'])),
        ],
      });
    } else {
      out.add(_winner(left, right, playlist: true));
    }
  }
  return out.take(500).toList();
}

Json mergeCloud(Json local, Json remote, {bool initial = false}) {
  if (local['schemaVersion'] != 1 || remote['schemaVersion'] != 1)
    throw const FormatException('Unsupported library schema');
  final out = <String, dynamic>{
    'schemaVersion': 1,
    'playlists': _mergeLists(
      _byId(local['playlists']),
      _byId(remote['playlists']),
      initial,
    ),
  };
  for (final key in [..._fields.keys, 'settings']) {
    final a = object(local[key]), b = object(remote[key]);
    final map = <String, dynamic>{};
    for (final id in {...a.keys, ...b.keys}) {
      final item = a[id] == null
          ? object(b[id])
          : b[id] == null
          ? object(a[id])
          : _winner(object(a[id]), object(b[id]));
      if (key != 'settings' || _settings.containsKey(id) && !_dead(item))
        map[id] = item;
    }
    out[key] = map;
  }
  for (final e in object(out['completedEpisodes']).entries) {
    final comp = object(e.value), resume = object(out['resume'][e.key]);
    if (!_dead(comp) &&
        resume.isNotEmpty &&
        !_dead(resume) &&
        integer(comp['at']) >= _stamp(resume)) {
      final at = comp['updatedAt'] ?? comp['at'];
      out['resume'][e.key] = {'deletedAt': at, 'updatedAt': at};
    }
  }
  final prefs = <String, dynamic>{};
  for (final m in _prefs.keys) {
    final a = object(local['preferences']?[m]),
        b = object(remote['preferences']?[m]);
    final win = _stamp(b) >= _stamp(a) ? b : a,
        other = identical(win, b) ? a : b;
    prefs[m] = initial
        ? {
            for (final key in _prefs[m]!.keys)
              key: key == 'reciter'
                  ? ((win[key] ?? '') == '' ? other[key] ?? '' : win[key])
                  : {
                      ...?win[key] as List?,
                      ...?other[key] as List?,
                    }.take(key == 'surahs' ? 114 : 20).toList(),
            'updatedAt': _stamp(win),
          }
        : win;
  }
  out['preferences'] = prefs;
  for (final key in ['history', 'searchHistory']) {
    final left = object(local[key]), right = object(remote[key]);
    final clear = max(integer(left['clearedAt']), integer(right['clearedAt']));
    final sources = _stamp(right) >= _stamp(left)
        ? [remote, local]
        : [local, remote];
    final live = sources.where((d) => _stamp(object(d[key])) > clear);
    final result = <String, dynamic>{
      'clearedAt': clear,
      'updatedAt': max(clear, max(_stamp(left), _stamp(right))),
    };
    if (key == 'history') {
      final timed = <String, ({Json t, int played, int at, int order})>{};
      for (final d in live) {
        var previous = 9007199254740991;
        for (final t in rows(d[key]['items'])) {
          final id = t['id'] as String,
              played = integer(d['listeningStats']?[id]?['lastPlayed']);
          if (clear > 0 && played > 0 && played <= clear) break;
          previous = played == 0 ? previous : min(previous, played);
          final old = timed[id];
          if (old == null || played > old.played)
            timed[id] = (
              t: t,
              played: played,
              at: played == 0 ? previous : played,
              order: old?.order ?? timed.length,
            );
        }
      }
      final list = timed.values.toList()
        ..sort(
          (a, b) =>
              a.at == b.at ? a.order.compareTo(b.order) : b.at.compareTo(a.at),
        );
      result['items'] = list.take(100).map((e) => e.t).toList();
    } else {
      for (final m in _prefs.keys) {
        final seen = <String>{};
        result[m] = live
            .expand((d) => (d[key][m] as List? ?? []).whereType<String>())
            .map((q) => clip(q.trim(), 120))
            .where((q) => q.isNotEmpty && seen.add(q.toLowerCase()))
            .take(30)
            .toList();
      }
    }
    out[key] = result;
  }
  final a = object(local['listeningStats']),
      b = object(remote['listeningStats']),
      stats = <String, dynamic>{};
  for (final id in {...a.keys, ...b.keys}) {
    final parts = [a[id], b[id]]
        .whereType<Json>()
        .where(
          (v) =>
              (integer(v['lastPlayed']) == 0
                  ? _stamp(v)
                  : integer(v['lastPlayed'])) >
              integer(out['history']['clearedAt']),
        )
        .toList();
    if (parts.isEmpty) continue;
    stats[id] = parts.length == 1
        ? parts.first
        : {
            for (final k in [
              'seconds',
              'plays',
              'skips',
              'completions',
              'lastPlayed',
              'updatedAt',
            ])
              k: max(parts.first[k] as num, parts.last[k] as num),
            'kind':
                integer(parts.first['lastPlayed']) >
                    integer(parts.last['lastPlayed'])
                ? parts.first['kind']
                : parts.last['kind'],
          };
  }
  out['listeningStats'] = stats;
  out['knownTracks'] = _known(out, [
    for (final d in [local, remote])
      ...object(d['knownTracks']).values.whereType<Json>(),
  ]);
  return copy(out);
}

Library applyCloud(Library local, Json doc) {
  if (doc['schemaVersion'] != 1)
    throw const FormatException('Invalid cloud library');
  final s = local.toJson();
  s['playlists'] = rows(
    doc['playlists'],
  ).where((p) => !_dead(p)).map(_plain).toList();
  for (final f in _fields.entries) {
    final items = <String, dynamic>{};
    for (final e in object(doc[f.key]).entries) {
      final item = object(e.value);
      if (!_dead(item)) items[e.key] = f.value.isEmpty ? item : item[f.value];
    }
    s[f.key] = f.key == 'subscriptions' ? items.values.toList() : items;
  }
  for (final key in _settings.keys) {
    if (doc['settings']?[key]?['value'] != null)
      s['settings'][key] = doc['settings'][key]['value'];
  }
  s['preferences'] = object(
    doc['preferences'],
  ).map((k, v) => MapEntry(k, _plain(object(v))));
  s['listeningStats'] = object(
    doc['listeningStats'],
  ).map((k, v) => MapEntry(k, _plain(object(v))));
  s['history'] = doc['history']?['items'] ?? [];
  s['historyClearedAt'] = max(
    integer(s['historyClearedAt']),
    integer(doc['history']?['clearedAt']),
  );
  s['searchClearedAt'] = max(
    integer(s['searchClearedAt']),
    integer(doc['searchHistory']?['clearedAt']),
  );
  s['searchHistory'] = {
    for (final k in _prefs.keys) k: doc['searchHistory']?[k] ?? [],
  };
  s['knownTracks'] = object(doc['knownTracks']).values.toList();
  return Library.fromJson(s);
}

class LibrarySync {
  final Cloud cloud;
  final BreezeDb db;
  LibrarySync(this.cloud, this.db);
  Future<Library> sync(int now) async {
    final user = (await cloud.user())?['id'] as String?;
    if (user == null) throw const CloudError(401, 'Sign in required');
    final pull = await cloud.pull(),
        meta = await db.baseline(user),
        library = await db.library();
    final initial = meta == null;
    final local = cloudDocument(
      library,
      now,
      baseline: object(meta?['baselineDoc']),
    );
    var revision = integer(pull['revision']), remote = object(pull['document']);
    for (int i = 0; i < 2; i++) {
      final merged = remote.isEmpty
          ? local
          : mergeCloud(local, remote, initial: initial);
      if ((await cloud.user())?['id'] != user)
        throw StateError('Account changed');
      final skip =
          !initial &&
          revision > 0 &&
          remote.isNotEmpty &&
          same(
            applyCloud(library, merged).toJson(),
            applyCloud(library, remote).toJson(),
          );
      final res = skip
          ? <String, dynamic>{'revision': revision, 'document': merged}
          : await cloud.push(revision, merged);
      if (res['conflict'] == true) {
        revision = integer(res['revision']);
        if (res['document'] != null) remote = object(res['document']);
        continue;
      }
      final doc = res['document'] == null ? merged : object(res['document']);
      final next = applyCloud(library, doc);
      if ((await cloud.user())?['id'] != user)
        throw StateError('Account changed');
      await db.transaction(() async {
        if (!same((await db.library()).toJson(), library.toJson()))
          throw StateError('Local library changed during sync');
        await db.applyCloud(
          user,
          next,
          doc,
          res['revision'] as int? ?? revision + 1,
        );
      });
      return next;
    }
    throw StateError('Library changed twice during sync');
  }
}
