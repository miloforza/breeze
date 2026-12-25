import 'dart:math';
import 'json.dart';
import 'lyrics.dart' show foldAccents;
import 'models.dart';

/// Shown when YouTube turns searches down for a while, as it does to a
/// connection that sent many.
const searchRefused =
    'YouTube is refusing searches from this connection right now. Try again in a few minutes.';

/// How often a song was played, where the catalogue said so. Beside the track
/// rather than in it: it is not stored or synced.
final _plays = Expando<int>();
int playsOf(Track track) => _plays[track] ?? 0;
void setPlays(Track track, int plays) => _plays[track] = plays;

/// `31m plays`, `2.7bn plays`, `829k views` or `291 plays`.
int parsePlays(String text) {
  final m = RegExp(
    r'(\d[\d.,]*)\s*(bn|b|m|k)?\s+(?:plays?|views?)\b',
    caseSensitive: false,
  ).firstMatch(text);
  if (m == null) return 0;
  final unit = m[2]?.toLowerCase();
  if (unit == null) return int.tryParse(m[1]!.replaceAll(RegExp(r'\D'), '')) ?? 0;
  final n = double.tryParse(m[1]!.replaceAll(',', '.')) ?? 0;
  return (n * switch (unit) { 'k' => 1e3, 'm' => 1e6, _ => 1e9 }).round();
}

/// Lowercase words without accents or punctuation, in any script.
List<String> searchWords(String text) => [
  for (final m in RegExp(
    r'[\p{L}\p{N}]+',
    unicode: true,
  ).allMatches(foldAccents(text.toLowerCase()).replaceAll(RegExp("['’]"), '')))
    m[0]!,
];

/// Another recording of a song rather than the one people look for.
const _versions = {
  'live', 'vivo', 'acoustic', 'acustico', 'cover', 'karaoke', 'instrumental', //
  'remix', 'mtg', 'nightcore', 'sped', 'slowed', 'medley', 'playback',
  'tribute', 'mashup', 'demo', 'rehearsal',
};

/// Additions that leave a title the same.
final _noise = RegExp(
  r'\s*[\[(](?:feat|ft|with|part|from|prod|official|video|audio|lyrics?|visuali[sz]er|music video|clipe|\d{4} remaster|remaster)[^\])]*[\])]'
  r'|\s+[-–]\s+(?:remaster(?:ed)?(?: \d{4})?|\d{4} remaster(?:ed)?|official.*)$'
  r'|\s+(?:feat|ft)\.?\s.*$',
  caseSensitive: false,
);

bool _isVideo(Track track) =>
    track.kind == 'music' && track.catalog?['recordingType'] == 'video';

/// Puts the song someone looks for before its covers. YouTube Music mixes
/// covers, medleys and other songs into its order, differently every time;
/// songs with exactly the title searched for come first, best known first.
/// Everything else keeps its place. A song comes before a video of it: that
/// has intros and noises, and its lyrics do not fit.
List<Track> rankSongs(String query, List<Track> songs, {Track? top}) {
  final asked = searchWords(query), all = asked.toSet();
  final list = [
    ?top,
    for (final s in songs)
      if (s.id != top?.id) s,
  ];
  if (asked.isEmpty || songs.isEmpty) return list;
  // The name of an artist: their songs are in the right order already.
  final by = songs
      .take(8)
      .where((s) => searchWords(s.artist).join(' ') == asked.join(' '));
  if (by.length >= 3) return list;

  bool sings(Track a, Track b) {
    final x = searchWords(a.artist).toSet(), y = searchWords(b.artist).toSet();
    return x.isNotEmpty && y.isNotEmpty && (x.containsAll(y) || y.containsAll(x));
  }

  final video = top != null && _isVideo(top);

  final wantsVersion = all.any(_versions.contains);
  bool version(Track s) =>
      !wantsVersion && searchWords(s.title).any(_versions.contains);
  // The title alone, or the title and who sings it.
  bool exact(Track s) {
    final title = searchWords(s.title.replaceAll(_noise, ''));
    if (title.isEmpty) return false;
    if (title.join(' ') == asked.join(' ')) return true;
    final artist = searchWords(s.artist).toSet();
    final rest = all.difference(title.toSet());
    return rest.isNotEmpty &&
        rest.length < all.length &&
        title.every(all.contains) &&
        artist.containsAll(rest);
  }

  int played(Track s) => max(
    playsOf(s),
    songs.where((o) => o.id == s.id).map(playsOf).fold(0, max),
  );
  final same = list.where((s) => exact(s) && !version(s)).toList();
  if (same.isEmpty) {
    if (!video) return list;
    // Part of a title, say: at least the song of that very video goes first.
    final name = searchWords(top.title.replaceAll(_noise, '')).join(' ');
    final own = list.indexWhere(
      (s) =>
          !_isVideo(s) &&
          sings(s, top) &&
          searchWords(s.title.replaceAll(_noise, '')).join(' ') == name,
    );
    return own < 1 ? list : [list.removeAt(own), ...list];
  }
  double score(Track s) =>
      log(played(s) + 1) / ln10 -
      0.08 * list.indexOf(s) +
      // YouTube's own pick, and the same song by the same singer.
      (top != null && sings(s, top) ? 1 : 0);
  final scores = {for (final s in same) s: score(s)};
  same.sort((a, b) => scores[b]!.compareTo(scores[a]!));
  if (top != null && same.contains(top) && played(top) == 0) {
    final own = same.any((s) => s != top && sings(s, top));
    if (video) {
      // Songs first, then the video. Alone, it is what was asked for: a
      // cover that only exists as a video, found by title and singer.
      if (same.length > 1) {
        same
          ..remove(top)
          ..insert(1, top);
      }
    } else if (!own && played(same.first) < 1000000) {
      // YouTube's pick stays unless something is far better known.
      same
        ..remove(top)
        ..insert(0, top);
    }
  }
  return [...same, ...list.where((s) => !same.contains(s))];
}

/// Something to search for or open while a query is still being typed.
class SearchSuggestion {
  final String text, subtitle, thumbnail;

  /// Opens a page when not empty: `artist` or `album`, with [id].
  final String kind, id;

  /// Searched for before.
  final bool recent;
  const SearchSuggestion(
    this.text, {
    this.subtitle = '',
    this.thumbnail = '',
    this.kind = '',
    this.id = '',
    this.recent = false,
  });
}

String _runs(Object? v) =>
    rows(object(v)['runs']).map((r) => '${r['text'] ?? ''}').join();

/// The answer of `music/get_search_suggestions`: completed queries, then
/// artists, albums and songs with their pictures.
List<SearchSuggestion> parseSuggestions(Object? page) {
  final out = <SearchSuggestion>[];
  void walk(Object? node, int depth) {
    if (depth > 25) return;
    if (node is List) {
      for (final n in node) {
        walk(n, depth + 1);
      }
      return;
    }
    if (node is! Json) return;
    final query = object(node['searchSuggestionRenderer']);
    if (query.isNotEmpty) {
      final text = _runs(query['suggestion']).trim();
      if (text.isNotEmpty) out.add(SearchSuggestion(text));
      return;
    }
    final row = object(node['musicResponsiveListItemRenderer']);
    if (row.isNotEmpty) {
      final flex = [
        for (final c in rows(row['flexColumns']))
          _runs(
            object(c['musicResponsiveListItemFlexColumnRenderer'])['text'],
          ).trim(),
      ];
      if (flex.isEmpty || flex.first.isEmpty) return;
      final id =
          '${object(object(row['navigationEndpoint'])['browseEndpoint'])['browseId'] ?? ''}';
      final kind = id.startsWith('UC')
          ? 'artist'
          : id.startsWith('MPRE')
          ? 'album'
          : '';
      // Podcasts, profiles and playlists are not opened from here.
      if (kind.isEmpty && id.isNotEmpty) return;
      final pictures = rows(
        object(
          object(
            object(row['thumbnail'])['musicThumbnailRenderer'],
          )['thumbnail'],
        )['thumbnails'],
      );
      final about = (flex.elementAtOrNull(1) ?? '')
          .split('•')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      // `Video • Channel • views`: the song is what someone is after.
      if (about.any((s) => RegExp(r'\bviews?$').hasMatch(s))) return;
      out.add(
        SearchSuggestion(
          flex.first,
          kind: kind,
          id: id,
          thumbnail: '${pictures.lastOrNull?['url'] ?? ''}',
          // `Song • Artist • plays`: who made it.
          subtitle: kind == 'artist' ? '' : about.elementAtOrNull(1) ?? '',
        ),
      );
      return;
    }
    for (final v in node.values) {
      walk(v, depth + 1);
    }
  }

  walk(page, 0);
  return out;
}

/// Earlier searches first, then the catalogue's, without repeats.
List<SearchSuggestion> mergeSuggestions(
  String query,
  Iterable<String> recent,
  List<SearchSuggestion> found, {
  int max = 8,
}) {
  final q = searchWords(query).join(' ');
  if (query.trim().isEmpty) {
    return [for (final r in recent.take(max)) SearchSuggestion(r, recent: true)];
  }
  final seen = {'$q|'};
  final out = <SearchSuggestion>[];
  void add(SearchSuggestion s) {
    final by = s.kind == 'artist' ? 'artist' : s.subtitle;
    final words = searchWords(s.text).join(' ');
    if (seen.add('${words.isEmpty ? s.text : words}|$by')) out.add(s);
  }

  for (final r in recent) {
    if (q.isNotEmpty && out.length < 2 && ' ${searchWords(r).join(' ')}'.contains(' $q')) {
      add(SearchSuggestion(r, recent: true));
    }
  }
  // Room for both completed words and pictures.
  final words = found.where((s) => s.kind.isEmpty && s.thumbnail.isEmpty);
  words.take(5).forEach(add);
  found.where((s) => s.kind.isNotEmpty || s.thumbnail.isNotEmpty).forEach(add);
  words.skip(5).forEach(add);
  return out.take(max).toList();
}
