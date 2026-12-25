import 'dart:math';
import 'dart:convert';
import 'json.dart';
import 'models.dart';

enum Origin { context, manual, autoplay }

enum Tail { empty, loading, manual, automatic, mixed }

String _newId() =>
    base64Url.encode(List.generate(15, (_) => _random.nextInt(256)));
final _random = Random.secure();

class QueueEntry {
  final Track track;
  final Origin origin;
  final String queueId, chain, addedBy, addedById;
  QueueEntry(
    this.track, {
    String? id,
    this.origin = Origin.context,
    this.chain = '',
    this.addedBy = '',
    this.addedById = '',
  }) : queueId = id ?? _newId();
  factory QueueEntry.fromJson(Json j) => QueueEntry(
    Track.fromJson(j),
    id: j['queueId'] as String?,
    origin:
        Origin.values.where((o) => o.name == j['queueOrigin']).firstOrNull ??
        Origin.context,
    chain: (j['autoplayChain'] ?? '').toString(),
    addedBy: clip((j['addedBy'] ?? '').toString().trim(), 40),
    addedById: clip((j['addedById'] ?? '').toString().trim(), 80),
  );

  /// An entry another device or a room sent. Radio stations stay on their own
  /// device: nobody else may make this one open an address.
  factory QueueEntry.received(Json j) {
    if (j['source'] == 'radio') throw const FormatException('Not shareable');
    return QueueEntry.fromJson(j);
  }
  QueueEntry change({Origin? origin, String? id, String? chain}) => QueueEntry(
    track,
    id: id ?? queueId,
    origin: origin ?? this.origin,
    chain: chain ?? this.chain,
    addedBy: addedBy,
    addedById: addedById,
  );
  Json toJson() => {
    ...track.toJson(),
    'queueId': queueId,
    'queueOrigin': origin.name,
    if (chain.isNotEmpty) 'autoplayChain': chain,
    if (addedBy.isNotEmpty) 'addedBy': addedBy,
    if (addedById.isNotEmpty) 'addedById': addedById,
  };
}

class Timeline {
  final List<QueueEntry> entries;
  final int index;
  final bool loading, autoplay;
  Timeline._(this.entries, this.index, this.loading, this.autoplay);
  factory Timeline(
    Iterable<QueueEntry> input, {
    int index = 0,
    bool loading = false,
    bool autoplay = true,
  }) {
    final list = input.toList();
    if (list.length > 1000) throw StateError('Queue is full');
    index = index.clamp(-1, list.length - 1);
    final reserved = {
      for (final (i, e) in list.indexed)
        if (i <= index || e.origin != Origin.autoplay) e.track.id,
    };
    final used = <String>{}, out = <QueueEntry>[];
    for (final (i, e) in list.indexed) {
      if (i > index &&
          e.origin == Origin.autoplay &&
          (!autoplay || !reserved.add(e.track.id)))
        continue;
      var id = e.queueId;
      if (!RegExp(r'^[\w-]{1,80}$').hasMatch(id)) id = _newId();
      while (!used.add(id)) {
        id = _newId();
      }
      out.add(id == e.queueId ? e : e.change(id: id));
    }
    return Timeline._(
      List.unmodifiable(out),
      index,
      loading && autoplay,
      autoplay,
    );
  }
  QueueEntry? get current => index < 0 ? null : entries[index];
  Iterable<QueueEntry> get history => entries.take(max(index, 0));
  Iterable<QueueEntry> get upcoming => entries.skip(index + 1);
  Iterable<QueueEntry> get manual =>
      upcoming.where((e) => e.origin != Origin.autoplay);
  Iterable<QueueEntry> get suggestions =>
      upcoming.where((e) => e.origin == Origin.autoplay);
  int? jumpToCurrent() => current == null ? null : index;
  Tail get tail => suggestions.isNotEmpty
      ? (manual.isEmpty ? Tail.automatic : Tail.mixed)
      : loading
      ? Tail.loading
      : manual.isEmpty
      ? Tail.empty
      : Tail.manual;
  String get label => switch (tail) {
    Tail.loading => 'Loading similar music',
    Tail.empty =>
      autoplay
          ? 'No upcoming tracks'
          : 'To keep music playing, turn on ∞ AutoPlay',
    Tail.manual => 'Up Next',
    _ => 'Continue Playing · AutoPlaying similar music',
  };
  Timeline update({
    Iterable<QueueEntry>? entries,
    int? index,
    bool? loading,
    bool? autoplay,
  }) => Timeline(
    entries ?? this.entries,
    index: index ?? this.index,
    loading: loading ?? this.loading,
    autoplay: autoplay ?? this.autoplay,
  );
  /// Without radio stations, which rooms and other devices cannot play. Empty
  /// while one is on.
  Timeline withoutLive() {
    if (!entries.any((e) => e.track.live)) return this;
    if (current?.track.live ?? true) {
      return Timeline(const [], autoplay: autoplay);
    }
    return update(
      entries: entries.where((e) => !e.track.live),
      index: index - history.where((e) => e.track.live).length,
    );
  }

  Timeline clearHistory() =>
      index <= 0 ? this : update(entries: entries.skip(index), index: 0);
  Timeline clearUpcoming() =>
      update(entries: entries.take(index + 1), loading: false);
  int _find(String id) {
    final i = entries.indexWhere((e) => e.queueId == id);
    if (i < 0) throw StateError('Stale queue occurrence');
    return i;
  }

  int get _boundary =>
      entries.indexWhere((e) => e.origin == Origin.autoplay, index + 1);
  Timeline enqueue(Track t, {bool next = false}) {
    final at = next
        ? index + 1
        : _boundary < 0
        ? entries.length
        : _boundary;
    return update(
      entries: entries.toList()
        ..insert(at, QueueEntry(t, origin: Origin.manual)),
    );
  }

  Timeline select(String id) {
    final from = _find(id);
    if (from == index) return this;
    final next = index + (from < index ? 0 : 1);
    final list = entries.toList(), e = list.removeAt(from);
    return update(entries: list..insert(next, e), index: next);
  }

  Timeline remove(String id) {
    final i = _find(id);
    if (i == index) throw StateError('Cannot remove current');
    return update(
      entries: entries.toList()..removeAt(i),
      index: index - (i < index ? 1 : 0),
    );
  }

  Timeline move(String id, {String? before, bool promote = false}) {
    final i = _find(id), auto = entries[i].origin == Origin.autoplay;
    if (i <= index || promote && !auto) throw StateError('Invalid queue edit');
    var dest = before == null ? entries.length : _find(before);
    if (promote || !auto && before == null && _boundary >= 0) dest = _boundary;
    if (dest <= index ||
        !promote &&
            dest < entries.length &&
            auto != (entries[dest].origin == Origin.autoplay) &&
            dest != _boundary)
      throw StateError('Move within the same section');
    final list = entries.toList(), e = list.removeAt(i);
    list.insert(
      dest > i ? dest - 1 : dest,
      promote ? e.change(origin: Origin.manual) : e,
    );
    return update(entries: list);
  }

  QueueEntry? get anchor {
    final chosen = manual.where((e) => e.chain.isEmpty).lastOrNull ?? current;
    if (chosen == null ||
        chosen.track.kind != 'music' ||
        chosen.track.officialAudio)
      return chosen;
    return entries
            .take(entries.indexOf(chosen))
            .where((e) => e.track.officialAudio)
            .lastOrNull ??
        chosen;
  }
}

typedef Related = Future<List<Track>> Function(Track seed);

class Autoplay {
  /// After a song is added, suggestions wait this long before they follow it,
  /// so a few quick additions become one change.
  static Duration steerDelay = const Duration(seconds: 10);

  /// How many of the next suggestions stay when the rest make room.
  static const steerKeep = 3;

  final Related related;
  const Autoplay(this.related);

  /// The radio that suggestions for [anchor] belong to.
  static String chainOf(QueueEntry anchor) =>
      anchor.chain.isEmpty ? anchor.track.id : anchor.chain;
  Iterable<String> _artists(Track t) sync* {
    for (final a in rows(t.catalog?['artists'])) {
      if (a['id'] != '' && a['id'] != null) yield 'id:${a['id']}';
      if (a['name'] is String) yield (a['name'] as String).toLowerCase();
    }
    // Placeholders for a missing name, not artists anyone likes.
    yield* t.artist
        .toLowerCase()
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != 'youtube' && s != 'unknown');
  }

  List<Track> seeds(Timeline q) {
    final anchor = q.anchor!.track;
    if (anchor.kind != 'music') return [anchor];
    final start = q.entries.lastIndexWhere(
      (e) => e.origin == Origin.context,
      q.index,
    );
    final ids = {anchor.id},
        artists = _artists(anchor).toSet(),
        first = [anchor],
        rest = <Track>[];
    for (
      var i = q.entries.length - 1;
      i >= max(start < 0 ? q.index : start, q.entries.length - 80) && i >= 0;
      i--
    ) {
      final e = q.entries[i], t = e.track;
      if (e.origin == Origin.autoplay ||
          i != start && (e.origin != Origin.manual || e.chain.isNotEmpty) ||
          !t.officialAudio ||
          !ids.add(t.id))
        continue;
      final own = _artists(t);
      if (own.any(artists.contains)) {
        rest.add(t);
      } else {
        first.add(t);
        artists.addAll(own);
      }
    }
    return [...first, ...rest].take(8).toList();
  }

  /// One radio that fails is left out of the mix; all of them failing fails.
  Future<List<List<Track>>> _radios(Timeline q) async {
    Object? error;
    final lists = await Future.wait([
      for (final seed in seeds(q))
        related(seed).then<List<Track>?>((l) => l).catchError((Object e) {
          error = e;
          return null;
        }),
    ]);
    final found = lists.nonNulls.toList();
    if (found.isEmpty && error != null) throw error!;
    return found;
  }

  /// Adds suggestions that follow the anchor. With [steer], the suggestions
  /// already waiting move onto the new radio: the first [steerKeep] stay and
  /// the rest make room, or all stay when nothing new was found.
  Future<Timeline> load(Timeline q, Library library, {bool steer = false}) async {
    final a = q.anchor;
    if (!q.autoplay || a == null) return q.update(loading: false);
    final seed = a.track, chain = chainOf(a);
    final radios = await _radios(q);
    final ids = q.entries.map((e) => e.track.id).toSet();
    final picked = <Track>[];
    for (int i = 0; radios.any((l) => l.length > i) && picked.length < 8; i++) {
      for (final list in radios) {
        if (list.length <= i) continue;
        final t = list[i];
        if (t.kind != seed.kind ||
            library.excluded(t.id) ||
            t.kind == 'music' && !t.officialAudio)
          continue;
        if (t.kind == 'podcasts' &&
            (seed.podcast?['feedId'] != t.podcast?['feedId'] ||
                object(seed.podcast?['show'])['id'] !=
                    object(t.podcast?['show'])['id']))
          continue;
        if (t.kind == 'quran' && t.artist != seed.artist) continue;
        if (ids.add(t.id)) picked.add(t);
        if (picked.length == 8) break;
      }
    }
    final weights = <String, double>{};
    final state = library.toJson();
    if (object(state['settings'])['personalization'] != false) {
      for (final t in library.tracks.where((t) => t.kind == seed.kind)) {
        final stats = object(state['listeningStats'][t.id]);
        final score =
            (library.reaction(t.id) == Reaction.like ? 3 : 0) +
            max(
              0.0,
              log(1 + integer(stats['seconds']) / 60) +
                  .5 *
                      (integer(stats['completions']) - integer(stats['skips'])),
            );
        for (final key in _artists(t).toSet()) {
          weights[key] = (weights[key] ?? 0) + score;
        }
      }
    }
    final top = weights.values.fold(0.0, max);
    double score((int, Track) e) =>
        e.$1 -
        (top == 0
            ? 0
            : 4 *
                  _artists(e.$2).map((k) => weights[k] ?? 0.0).fold(0.0, max) /
                  top);
    final ranked = picked.indexed.toList()
      ..sort((a, b) {
        final c = score(a).compareTo(score(b));
        return c == 0 ? a.$1.compareTo(b.$1) : c;
      });
    final entries = <QueueEntry>[];
    var kept = 0;
    for (final (i, e) in q.entries.indexed) {
      if (!steer || i <= q.index || e.origin != Origin.autoplay) {
        entries.add(e);
      } else if (ranked.isEmpty || kept < steerKeep) {
        kept++;
        entries.add(e.change(chain: chain));
      }
    }
    final int fresh = 8 - min<int>(kept, steerKeep);
    final room = min<int>(fresh, 1000 - entries.length);
    return q.update(
      loading: false,
      entries: [
        ...entries,
        for (final (_, t) in ranked.take(max<int>(0, room)))
          QueueEntry(t, origin: Origin.autoplay, chain: chain),
      ],
    );
  }
}
