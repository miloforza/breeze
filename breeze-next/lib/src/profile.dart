import 'dart:convert';
import 'dart:math';
import 'json.dart';
import 'models.dart';

const _bad = {'__proto__', 'constructor', 'prototype'};
final _actor = RegExp(r'^[\w-]{1,80}$');
int compareRecord(Json a, Json b) {
  final x = a['clock'] as List, y = b['clock'] as List;
  final n = (x[0] as int).compareTo(y[0] as int);
  if (n != 0) return n;
  final id = (x[1] as String).compareTo(y[1] as String);
  return id != 0 ? id : jsonEncode(a).compareTo(jsonEncode(b));
}

/// Android profile-sync.json stores a local revision distinct from cloud revisions.
class Profile {
  final int clock, revision;
  final bool enabled;
  final Json _records;
  Profile._(this._records, this.clock, this.revision, this.enabled);
  factory Profile.empty() => Profile._({}, 0, 0, false);
  Json get document => {
    'version': 1,
    'clock': clock,
    'records': copy(_records),
  };
  Json toJson() => {
    'version': 1,
    'enabled': enabled,
    'revision': revision,
    'document': document,
  };
  factory Profile.fromJson(Json input) {
    final wrapped = input.containsKey('document');
    final doc = wrapped ? object(input['document']) : input;
    final rev = wrapped ? input['revision'] : 0;
    final records = doc['records'];
    if (doc['version'] != 1 ||
        records is! Json ||
        records.length > 40000 ||
        rev is! int ||
        rev < 0 ||
        rev > 9007199254740991)
      throw const FormatException('Invalid profile');
    var nodes = 0;
    void check(Object? v, int depth) {
      if (++nodes > 250000 || depth > 64)
        throw const FormatException('Profile too complex');
      if (v is Json) {
        if (v.length > 50000) throw const FormatException('Too many keys');
        for (final e in v.entries) {
          if (_bad.contains(e.key) || e.key.length > 4096)
            throw const FormatException('Invalid key');
          check(e.value, depth + 1);
        }
      } else if (v is List) {
        if (v.length > 50000) throw const FormatException('Too many values');
        for (final item in v) {
          check(item, depth + 1);
        }
      }
    }

    check(doc, 0);
    if (utf8.encode(jsonEncode(doc)).length > 4194304)
      throw const FormatException('Profile too large');
    int clock = 0;
    final clean = <String, dynamic>{};
    for (final key in records.keys.toList()..sort()) {
      final r = object(records[key]), stamp = r['clock'];
      if (stamp is! List ||
          stamp.length != 2 ||
          stamp[0] is! int ||
          stamp[1] is! String ||
          !_actor.hasMatch(stamp[1] as String) ||
          _bad.contains(stamp[1]) ||
          !r.containsKey('value'))
        throw const FormatException('Invalid change');
      final counter = stamp.first as int;
      if (counter < 1 || counter > 1000000000000)
        throw const FormatException('Invalid clock');
      final path = key.split('/').map(Uri.decodeComponent).toList();
      if (path.length < 2 ||
          path.any((s) => s.isEmpty || s.length > 100 || _bad.contains(s)) ||
          path.map(Uri.encodeComponent).join('/') != key)
        throw const FormatException('Invalid record key');
      _validateRecord(path, r['value'], r['deleted'] == true);
      clock = max(clock, counter);
      clean[key] = {
        'clock': stamp,
        'value': r['deleted'] == true ? null : r['value'],
        if (r['deleted'] == true) 'deleted': true,
      };
    }
    return Profile._(copy(clean), clock, rev, input['enabled'] == true);
  }
  Profile merge(Profile incoming) {
    final records = {..._records};
    for (final e in incoming._records.entries) {
      if (!records.containsKey(e.key) ||
          compareRecord(object(e.value), object(records[e.key])) > 0)
        records[e.key] = e.value;
    }
    if (same(records, _records)) return this;
    return Profile.fromJson({
      'revision': revision + 1,
      'enabled': enabled,
      'document': {
        'version': 1,
        'records': records,
        'clock': max(clock, incoming.clock),
      },
    });
  }

  Profile change(String actor, Map<String, Object?> updates) {
    var tick = clock;
    final changes = <String, dynamic>{};
    for (final e in updates.entries) {
      changes[e.key] = {
        'clock': [++tick, actor],
        'value': e.value,
        if (e.value == null) 'deleted': true,
      };
    }
    return merge(
      Profile.fromJson({'version': 1, 'clock': tick, 'records': changes}),
    );
  }

  /// Diff only against the last locally applied state. A missing value writes
  /// a tombstone. Stats components belong to the writing actor.
  Profile capture(Library next, String actor, {Library? previous}) {
    final old = previous ?? Library.empty();
    final a = old.toJson(), b = next.toJson();
    final updates = <String, Object?>{};
    String key(List<String> path) => path.map(Uri.encodeComponent).join('/');
    Json indexed(Iterable<Json> items) => {
      for (final item in items) item['id'] as String: item,
    };
    void diff(String kind, Json left, Json right) {
      for (final id in {...left.keys, ...right.keys}) {
        if (!same(left[id], right[id])) updates[key([kind, id])] = right[id];
      }
    }

    final oldTracks = indexed(old.tracks.map((t) => t.toJson()));
    for (final t in next.tracks) {
      final name = key(['track', t.id]);
      if (!_records.containsKey(name) || !same(oldTracks[t.id], t.toJson()))
        updates[name] = t.toJson();
    }
    diff('reaction', object(a['reactions']), object(b['reactions']));
    diff(
      'subscription',
      indexed(rows(a['subscriptions'])),
      indexed(rows(b['subscriptions'])),
    );
    final left = indexed(rows(a['playlists'])),
        right = indexed(rows(b['playlists']));
    for (final id in {...left.keys, ...right.keys}) {
      final before = object(left[id]), after = object(right[id]);
      void put(String field, Object? v) =>
          updates[key(['playlist', id, field])] = v;
      if (after.isEmpty) {
        put('exists', null);
        continue;
      }
      if (before.isEmpty) put('exists', true);
      for (final k in ['name', 'description', 'color']) {
        if (before[k] != after[k]) put(k, after[k]);
      }
      final rank = right.keys.toList().indexOf(id);
      if (left.keys.toList().indexOf(id) != rank) put('rank', rank);
      Map<String, int> positions(Json list) => {
        for (final (i, t) in rows(list['tracks']).indexed) t['id'] as String: i,
      };
      final previousOrder = positions(before), order = positions(after);
      for (final t in {...previousOrder.keys, ...order.keys}) {
        if (previousOrder.containsKey(t) != order.containsKey(t))
          updates[key(['member', id, t])] = order.containsKey(t) ? true : null;
        if (order.containsKey(t) && previousOrder[t] != order[t])
          updates[key(['order', id, t])] = order[t];
      }
    }
    for (final mode in const {
      'music': ['genres', 'artists'],
      'podcasts': ['topics', 'shows'],
      'quran': ['reciters', 'surahs'],
    }.entries) {
      for (final field in mode.value) {
        Set<String> values(Json s) => {
          for (final x in (s['preferences'][mode.key]?[field] as List? ?? []))
            x.toString(),
        };
        final before = values(a), after = values(b);
        for (final x in {...before, ...after}) {
          if (before.contains(x) != after.contains(x))
            updates[key(['preference', mode.key, field, x])] = after.contains(x)
                ? true
                : null;
        }
      }
    }
    for (final e in const {
      'personalization': true,
      'autoplay': true,
      'discovery': 'balanced',
      'allowRepeats': true,
      'quranReciter': '',
    }.entries) {
      Object? field(Json s) => e.key == 'quranReciter'
          ? (object(s['preferences']['quran'])['reciter'] ?? '')
          : (s['settings'][e.key] ?? e.value);
      if (previous == null || field(a) != field(b))
        updates['setting/${e.key}'] = field(b);
    }
    final history = indexed(rows(b['history'])),
        before = indexed(rows(a['history']));
    for (final id in before.keys.where((id) => !history.containsKey(id))) {
      updates['history/$id'] = null;
    }
    for (final id in history.keys.toList().reversed) {
      if (!before.containsKey(id) ||
          id == history.keys.first && id != before.keys.firstOrNull)
        updates['history/$id'] = true;
    }
    diff('resume', object(a['resume']), object(b['resume']));
    diff(
      'completed',
      object(a['completedEpisodes']),
      object(b['completedEpisodes']),
    );
    final x = object(a['listeningStats']), y = object(b['listeningStats']);
    const counters = ['seconds', 'plays', 'skips', 'completions'];
    num count(Json row, String k) => row[k] as num? ?? 0;
    for (final id in {...x.keys, ...y.keys}) {
      final prev = object(x[id]), current = object(y[id]);
      if (same(prev, current)) continue;
      final reset =
          current.isEmpty ||
          counters.any((k) => count(current, k) < count(prev, k));
      if (reset) updates['statsReset/$id'] = true;
      if (current.isEmpty) continue;
      final component = object(_records['stats/$id/$actor']),
          lastReset = object(_records['statsReset/$id']);
      final base =
          !reset &&
              component.isNotEmpty &&
              (lastReset.isEmpty || compareRecord(component, lastReset) > 0)
          ? object(component['value'])
          : <String, dynamic>{};
      updates['stats/$id/$actor'] = {
        for (final k in counters)
          k: min(
            k == 'seconds' ? 100000000 : 1000000,
            count(base, k) +
                max(0, count(current, k) - (reset ? 0 : count(prev, k))),
          ),
        'lastPlayed': current['lastPlayed'],
        'kind': current['kind'],
      };
    }
    return change(actor, updates);
  }

  Profile progress(
    Track t,
    String actor,
    num position,
    num duration,
    int now, {
    bool completed = false,
  }) {
    if (t.kind != 'podcasts' || t.podcast == null || !completed && position < 1)
      return this;
    final id = t.id;
    return change(actor, {
      'track/$id': t.toJson(),
      if (completed) 'completed/$id': now,
      'resume/$id': completed
          ? null
          : {
              'position': duration > 0 ? min(position, duration) : position,
              'duration': max(0, duration),
              'updatedAt': now,
            },
    });
  }

  Duration resume(String id) => Duration(
    milliseconds:
        ((object(object(_records['resume/$id'])['value'])['position'] as num? ??
                    0) *
                1000)
            .toInt(),
  );
  Library apply(Library local) {
    if (_records.isEmpty) return local;
    final s = local.toJson();
    final metadata = {for (final t in local.tracks) t.id: t.toJson()};
    final playlists = {for (final p in local.playlists) p.id: p.toJson()};
    final history = rows(s['history']).map((t) => t['id'] as String).toSet();
    final members = <String, Set<String>>{};
    final stats = <String, List<Json>>{};
    final orders = <String>{};
    Object? value(String key) => object(_records[key])['value'];
    for (final entry in _records.entries) {
      final p = entry.key.split('/').map(Uri.decodeComponent).toList(),
          id = p[1],
          v = value(entry.key);
      void patch(Json map, String key) {
        if (v == null) {
          map.remove(key);
        } else {
          map[key] = v;
        }
      }

      switch (p.first) {
        case 'track':
          if (v != null) metadata[id] = Track.fromJson(object(v)).toJson();
        case 'reaction':
          patch(object(s['reactions']), id);
        case 'history':
          if (v == null) {
            history.remove(id);
          } else {
            history.add(id);
          }
        case 'resume':
          patch(object(s['resume']), id);
        case 'completed':
          patch(object(s['completedEpisodes']), id);
        case 'subscription':
          s['subscriptions'] = [
            ...rows(s['subscriptions']).where((f) => f['id'] != id),
            if (v != null) v,
          ];
        case 'setting':
          if (id == 'quranReciter') {
            s['preferences']['quran'] = {
              ...object(s['preferences']['quran']),
              'reciter': v ?? '',
            };
          } else if ([
                'autoplay',
                'personalization',
                'allowRepeats',
                'discovery',
              ].contains(id) &&
              v != null)
            s['settings'][id] = v;
        case 'preference':
          if (p.length != 4) throw const FormatException('Invalid preference');
          final category = object(s['preferences'][id]);
          final list = {
            for (final x in (category[p[2]] as List? ?? [])) x.toString(),
          };
          if (v == true) {
            list.add(p[3]);
          } else {
            list.remove(p[3]);
          }
          s['preferences'][id] = {
            ...category,
            p[2]: [
              for (final x in list.toList()..sort())
                p[2] == 'surahs' ? int.parse(x) : x,
            ],
          };
        case 'playlist':
          if (p.length != 3)
            throw const FormatException('Invalid playlist field');
          if (p[2] == 'exists') {
            if (v == null) {
              playlists.remove(id);
            } else {
              playlists.putIfAbsent(
                id,
                () => {'id': id, 'name': 'Shared playlist', 'tracks': []},
              );
            }
          }
        case 'order':
          orders.add(id);
        case 'member':
          if (p.length == 3) (members[id] ??= {}).add(p[2]);
        case 'statsReset':
          stats.putIfAbsent(id, () => []);
        case 'stats':
          if (v != null) (stats[id] ??= []).add(object(entry.value));
      }
    }
    for (final e in stats.entries) {
      final reset = object(
        _records['statsReset/${Uri.encodeComponent(e.key)}'],
      );
      final parts =
          e.value
              .where((x) => reset.isEmpty || compareRecord(x, reset) > 0)
              .toList()
            ..sort(compareRecord);
      if (parts.isEmpty) {
        object(s['listeningStats']).remove(e.key);
        continue;
      }
      s['listeningStats'][e.key] = {
        for (final k in ['seconds', 'plays', 'skips', 'completions'])
          k: min(
            k == 'seconds' ? 100000000 : 1000000,
            parts.fold<num>(0, (sum, r) => sum + (r['value'][k] as num)),
          ),
        'kind': parts.last['value']['kind'],
        'lastPlayed': parts
            .map((r) => integer(r['value']['lastPlayed']))
            .reduce(max),
      };
    }
    for (final e in playlists.entries) {
      final id = Uri.encodeComponent(e.key), p = e.value;
      for (final k in ['name', 'description', 'color']) {
        p[k] = value('playlist/$id/$k') ?? p[k];
      }
      // A podcast-only import must not collapse duplicate local occurrences.
      if (!members.containsKey(e.key) && !orders.contains(e.key)) continue;
      final old = rows(p['tracks']).map((t) => t['id'] as String).toList();
      final ids = {...old, ...?members[e.key]}
          .where(
            (t) =>
                metadata.containsKey(t) &&
                object(_records['member/$id/$t'])['deleted'] != true,
          )
          .toList();
      num rank(String t) => value('order/$id/$t') as num? ?? old.indexOf(t);
      ids.sort(
        (a, b) =>
            rank(a) == rank(b) ? a.compareTo(b) : rank(a).compareTo(rank(b)),
      );
      p['tracks'] = [for (final t in ids) metadata[t]];
    }
    final order = playlists.keys.toList();
    num rank(String id) =>
        value('playlist/${Uri.encodeComponent(id)}/rank') as num? ??
        order.indexOf(id);
    final sorted = order.toList()
      ..sort(
        (a, b) =>
            rank(a) == rank(b) ? a.compareTo(b) : rank(a).compareTo(rank(b)),
      );
    s['playlists'] = [for (final id in sorted) playlists[id]];
    s['knownTracks'] = metadata.values.toList();
    Json stamp(String id) => object(_records['history/$id']).isEmpty
        ? {
            'clock': [0, ''],
          }
        : object(_records['history/$id']);
    final past = history.toList()
      ..sort((a, b) => compareRecord(stamp(b), stamp(a)));
    s['history'] = [
      for (final id in past)
        if (metadata.containsKey(id)) metadata[id],
    ];
    return Library.fromJson(s);
  }
}

void _validateRecord(List<String> path, Object? value, bool deleted) {
  final id = path[1];
  final field = path.length > 2 ? path[2] : '';
  bool finite(Object? n, num cap) =>
      n is num && n.isFinite && n >= 0 && n <= cap;
  const preferences = {
    'music': ['artists', 'genres'],
    'podcasts': ['topics', 'shows'],
    'quran': ['reciters', 'surahs'],
  };
  final record = object(value);
  final valid = switch (path.first) {
    'track' =>
      path.length == 2 &&
          (deleted || record['id'] == id && Track.fromJson(record).id == id),
    'reaction' =>
      path.length == 2 && (deleted || ['like', 'dislike'].contains(value)),
    'subscription' =>
      path.length == 2 &&
          RegExp(r'^feed-[a-f0-9]{32}$').hasMatch(id) &&
          (deleted ||
              record['id'] == id &&
                  record['url'] is String &&
                  id ==
                      'feed-${mediaHash(publicUrl(record['url'] as String))}'),
    'history' || 'statsReset' => path.length == 2 && (deleted || value == true),
    'member' => path.length == 3 && (deleted || value == true),
    'order' => path.length == 3 && (deleted || finite(value, 10000)),
    'completed' => path.length == 2 && (deleted || finite(value, 1e15)),
    'resume' =>
      path.length == 2 &&
          (deleted ||
              finite(record['position'], 1e8) &&
                  finite(record['duration'], 1e8) &&
                  finite(record['updatedAt'], 1e15)),
    'stats' =>
      path.length == 3 &&
          _actor.hasMatch(field) &&
          (deleted ||
              finite(record['seconds'], 1e8) &&
                  [
                    'plays',
                    'skips',
                    'completions',
                  ].every((k) => finite(record[k], 1e6)) &&
                  finite(record['lastPlayed'], 1e15) &&
                  preferences.containsKey(record['kind'])),
    'playlist' =>
      path.length == 3 &&
          switch (field) {
            'exists' => deleted || value == true,
            'name' || 'description' =>
              deleted ||
                  value is String &&
                      value.length <= (field == 'name' ? 100 : 300),
            'color' ||
            'rank' => deleted || finite(value, field == 'color' ? 1e6 : 10000),
            _ => false,
          },
    'preference' =>
      path.length == 4 &&
          preferences[id]?.contains(field) == true &&
          (deleted || value == true) &&
          (field != 'surahs' ||
              finite(int.tryParse(path[3]), 114) && int.parse(path[3]) > 0),
    'setting' =>
      path.length == 2 &&
          switch (id) {
            'autoplay' ||
            'allowRepeats' ||
            'personalization' => deleted || value is bool,
            'discovery' =>
              deleted || ['balanced', 'discover', 'familiar'].contains(value),
            'quranReciter' => deleted || value is String,
            _ => false,
          },
    _ => false,
  };
  if (!valid) throw const FormatException('Unsupported profile record');
}
