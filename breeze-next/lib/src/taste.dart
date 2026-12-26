import 'dart:math';
import 'package:dio/dio.dart';
import 'catalog.dart';
import 'interests.dart';
import 'json.dart';
import 'models.dart';

/// What someone listens to, worked out from what their library already keeps.
/// Nothing here needs an account anywhere.

/// Days since a fixed one: what is suggested takes turns by it.
int tasteDay(DateTime now) =>
    DateTime.utc(now.year, now.month, now.day)
        .difference(DateTime.utc(2024))
        .inDays;

/// Half as much after six weeks: taste changes.
double _fade(int last, int now) =>
    pow(0.5, max(0, now - last) / const Duration(days: 45).inMilliseconds)
        .toDouble();

double _weight(Library library, String id, int now) {
  final s = object(library.listening[id]);
  final liked = library.reaction(id) == Reaction.like;
  final heard =
      min(integer(s['seconds']), 3600) / 60 +
      2 * min(integer(s['completions']), 20) -
      3 * integer(s['skips']);
  if (s.isEmpty) return liked ? 5 : 0;
  return (heard + (liked ? 15 : 0)) * _fade(integer(s['lastPlayed']), now);
}

/// A song that keeps being skipped is not wanted, even without a dislike.
bool _unwanted(Library library, String id) {
  final s = object(library.listening[id]);
  return library.excluded(id) ||
      integer(s['skips']) >= 2 && integer(s['completions']) == 0;
}

/// [liked] counts the songs that were chosen or really listened to: one that
/// AutoPlay brought and was half heard is not among them.
typedef TasteArtist = ({String name, List<Track> songs, int liked});

String _lead(Track t) {
  final name = rows(t.catalog?['artists']).firstOrNull?['name'];
  return (name is String && name.trim().isNotEmpty
          ? name
          : t.artist.split(',').first)
      .trim();
}

/// The favourite artists, each with their songs, best first: heard the most
/// lately, liked, or kept in playlists. What [skip] knows is not music.
List<TasteArtist> tasteArtists(
  Library library, {
  required int now,
  bool Function(Track track)? skip,
}) {
  if (!library.personalized) return const [];
  final found = <String, (String, double, List<(double, Track)>)>{};
  final saved = {
    for (final p in library.playlists)
      for (final t in p.tracks) t.id,
  };
  final kept = <String, int>{};
  for (final t in library.tracks) {
    if (t.kind != 'music' || t.source != 'youtube') continue;
    if (_unwanted(library, t.id) || (skip?.call(t) ?? false)) continue;
    final name = _lead(t), key = name.toLowerCase();
    var weight = _weight(library, t.id, now);
    // Kept songs count too, but a long list does not decide everything.
    if (saved.contains(t.id) &&
        kept.update(key, (n) => n + 1, ifAbsent: () => 1) <= 5) {
      weight += 2;
    }
    if (weight <= 0 || const {'', 'youtube', 'unknown'}.contains(key)) continue;
    final (first, sum, songs) = found[key] ?? (name, 0.0, <(double, Track)>[]);
    found[key] = (first, sum + weight, songs..add((weight, t)));
  }
  // One song half heard says little.
  final list = found.values.where((a) => a.$2 >= 5).toList()
    ..sort((a, b) => b.$2.compareTo(a.$2));
  return [
    for (final (name, _, songs) in list)
      (
        name: name,
        songs: [
          for (final s in songs..sort((a, b) => b.$1.compareTo(a.$1))) s.$2,
        ],
        liked: songs
            .where((s) => s.$1 >= 4 || saved.contains(s.$2.id))
            .length,
      ),
  ];
}

/// Loving one song is not loving the artist, nor the genre: "Because you listen
/// to" needs three of theirs.
List<TasteArtist> tasteLoved(List<TasteArtist> artists) => [
  for (final a in artists)
    if (a.liked >= 3) a,
];

/// The songs "For you" goes by: one each of up to eight favourite artists,
/// another one every day. Artists with a single song only count while there are
/// not three others. None before there are three at all: that says too little
/// about what someone likes.
List<Track> tasteSeeds(List<TasteArtist> artists, int day) {
  final more = [
    for (final a in artists)
      if (a.liked > 1) a,
  ];
  final by = more.length < 3 ? artists : more;
  return by.length < 3 ? const [] : [for (final a in by.take(8)) tasteSong(a, day)];
}

/// One of the artist's best few songs, another one each day.
Track tasteSong(TasteArtist a, int day) =>
    a.songs[day % min(4, a.songs.length)];

/// The favourite always, and another one of the next few each day.
List<T> tasteTurns<T>(List<T> best, int day) => best.length < 3
    ? best
    : [best.first, best[1 + day % min(5, best.length - 1)]];

/// One list out of several: what more than one of them suggests comes first,
/// and no artist takes over.
List<Track> tasteMix(List<List<Track>> lists, Library library) {
  final given = lists.where((l) => l.isNotEmpty).toList();
  final score = <String, double>{}, songs = <String, Track>{};
  for (final list in given) {
    for (final (i, t) in list.indexed) {
      if (_unwanted(library, t.id)) continue;
      songs[t.id] ??= t;
      score[t.id] = (score[t.id] ?? 0) + 1 / (i + 8);
    }
  }
  final ids = songs.keys.toList(), at = {for (final (i, x) in ids.indexed) x: i};
  ids.sort((a, b) {
    final by = score[b]!.compareTo(score[a]!);
    return by != 0 ? by : at[a]!.compareTo(at[b]!);
  });
  final seen = <String, int>{};
  return [
    for (final id in ids)
      if (given.length < 2 ||
          seen.update(
                _lead(songs[id]!).toLowerCase(),
                (n) => n + 1,
                ifAbsent: () => 1,
              ) <=
              4)
        songs[id]!,
  ];
}

/// [tracks] by anyone but [artist], without those in [shown].
List<Track> tasteOthers(
  List<Track> tracks,
  String artist,
  Library library,
  Set<String> shown,
) => [
  for (final t in tracks)
    if (!artistKeys(t).contains(artist.toLowerCase()) &&
        _lead(t).toLowerCase() != artist.toLowerCase() &&
        !_unwanted(library, t.id) &&
        !shown.contains(t.id))
      t,
];

String _showOf(Track t) {
  final show = object(t.podcast?['show'])['title'];
  return '${t.podcast?['feedTitle'] ?? show ?? t.artist}'.trim();
}

/// The podcasts heard the most lately and the ones followed, best first.
List<String> tasteShows(Library library, {required int now}) {
  if (!library.personalized) return const [];
  final weights = <String, double>{}, names = <String, String>{};
  void add(String name, double weight) {
    final key = name.toLowerCase();
    if (weight == 0 || key.isEmpty || key == 'youtube') return;
    names[key] ??= name;
    weights[key] = (weights[key] ?? 0) + weight;
  }

  for (final t in library.tracks) {
    if (t.kind != 'podcasts') continue;
    if (library.excluded(t.id)) {
      add(_showOf(t), -30);
    } else {
      add(_showOf(t), _weight(library, t.id, now));
    }
  }
  for (final s in library.subscriptions) {
    add('${s['title'] ?? ''}'.trim(), 10);
  }
  final keys = [
    for (final k in weights.keys)
      if (weights[k]! >= 2) k,
  ]..sort((a, b) => weights[b]!.compareTo(weights[a]!));
  return [for (final k in keys) names[k]!];
}

String _plain(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();

/// Shows like another one, from Apple's public podcast directory: it knows what
/// each show is about, and which ones are loved in each country.
class SimilarShows {
  final Dio http;

  /// Two small letters.
  final String Function() country;
  SimilarShows(this.http, {required this.country});

  final _kept = <String, List<CatalogEntity>>{};

  Future<Json> _ask(String path, [Map<String, String>? query]) async {
    final r = await http.getUri<String>(
      Uri.https('itunes.apple.com', path, query),
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: const Duration(seconds: 12),
      ),
    );
    return decodeObject(r.data ?? '{}');
  }

  /// Best known first, without [show]. A show's address is its id. Empty for
  /// an unknown show.
  Future<List<CatalogEntity>> like(String show) async {
    final here = country(), key = '$here ${_plain(show)}';
    if (_kept[key] case final kept?) return kept;
    final name = _plain(show);
    if (name.isEmpty) return const [];
    final found = await _ask('/search', {
      'term': clip(show, 200),
      'media': 'podcast',
      'entity': 'podcast',
      'limit': '10',
      'country': here,
    });
    bool same(Json r, bool exactly) {
      final other = _plain('${r['collectionName'] ?? ''}');
      if (other.isEmpty) return false;
      return exactly
          ? other == name
          : ' $other '.contains(' $name ') || ' $name '.contains(' $other ');
    }

    final results = rows(found['results']);
    final match =
        results.where((r) => same(r, true)).firstOrNull ??
        results.where((r) => same(r, false)).firstOrNull;
    // 26 is "Podcasts", which says nothing.
    final genres = [
      for (final g in match?['genreIds'] as List? ?? const [])
        if ('$g' != '26' && RegExp(r'^\d{1,6}$').hasMatch('$g')) '$g',
    ];
    if (genres.isEmpty) return _kept[key] = const [];
    final top = await _ask(
      '/$here/rss/toppodcasts/limit=30/genre=${genres.first}/json',
    );
    final entries = object(top['feed'])['entry'];
    final ids = [
      for (final e in entries is List ? rows(entries) : [object(entries)])
        '${object(object(e['id'])['attributes'])['im:id'] ?? ''}',
    ].where(RegExp(r'^\d{1,15}$').hasMatch).toList();
    if (ids.isEmpty) return _kept[key] = const [];
    final shows = await _ask('/lookup', {
      'id': ids.join(','),
      'entity': 'podcast',
      'country': here,
    });
    final seen = <String>{};
    return _kept[key] = [
      for (final r in rows(shows['results']))
        // Its name can be longer there than elsewhere.
        if (r['collectionId'] != match!['collectionId'])
          if (_feedOf(r) case final url? when seen.add(url))
          CatalogEntity(
            url,
            clip('${r['collectionName'] ?? ''}', 300),
            subtitle: clip('${r['artistName'] ?? ''}', 200),
            thumbnail: _coverOf(r),
            kind: EntityKind.playlist,
          ),
    ];
  }

  String? _feedOf(Json r) {
    try {
      return '${r['collectionName'] ?? ''}'.trim().isEmpty
          ? null
          : publicUrl('${r['feedUrl'] ?? ''}');
    } on FormatException {
      return null;
    }
  }

  String _coverOf(Json r) {
    try {
      return publicUrl('${r['artworkUrl600'] ?? ''}');
    } on FormatException {
      return '';
    }
  }
}

/// Whether [show] is one of [known], by name.
bool tasteKnows(Iterable<String> known, String show) {
  final name = _plain(show);
  return known.any((k) => _plain(k) == name);
}
