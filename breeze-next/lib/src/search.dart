import 'dart:math';
import 'catalog.dart' show CatalogEntity, EntityKind;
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

/// Marked as explicit by the catalogue. Kept like the play counts.
final _explicit = Expando<bool>();
bool isExplicit(Track track) =>
    _explicit[track] ?? track.catalog?['explicit'] == true;
void setExplicit(Track track) => _explicit[track] = true;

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

/// A clip or a filmed performance rather than the song itself.
bool isMusicVideo(Track track) =>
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

  final video = top != null && isMusicVideo(top);

  final wantsVersion = all.any(_versions.contains);
  bool version(Track s) =>
      !wantsVersion && searchWords(s.title).any(_versions.contains);
  // The title alone, or the title and who sings it.
  // A title often carries its name in two scripts, such as 深い森 - Fukai Mori.
  // Someone who typed Latin letters meant the Latin half.
  final latin = RegExp('[a-z0-9]');
  final typedLatin = asked.every(latin.hasMatch);
  bool exact(Track s) {
    var title = searchWords(s.title.replaceAll(_noise, ''));
    if (typedLatin) title = title.where(latin.hasMatch).toList();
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
  var same = list.where((s) => exact(s) && !version(s)).toList();
  // With a real hit among them, a namesake hardly anyone has played is not
  // what was meant: it gets no lift, and goes to the end.
  final hit = same.map(played).fold(0, max);
  bool obscure(Track s) =>
      hit >= 100000 && s.id != top?.id && played(s) > 0 && played(s) < 1000;
  final unheard = list.where(obscure).toList();
  list.removeWhere(obscure);
  same = same.where((s) => !obscure(s)).toList();
  if (same.isEmpty) {
    if (!video) return list;
    // Part of a title, say: at least the song of that very video goes first.
    final name = searchWords(top.title.replaceAll(_noise, '')).join(' ');
    final own = list.indexWhere(
      (s) =>
          !isMusicVideo(s) &&
          sings(s, top) &&
          searchWords(s.title.replaceAll(_noise, '')).join(' ') == name,
    );
    if (own >= 1) list.insert(0, list.removeAt(own));
    return [...list, ...unheard];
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
  return [...same, ...list.where((s) => !same.contains(s)), ...unheard];
}

/// Adds the much watched videos named after the search, which the songs leave
/// out: an opening in another language, say, is often only there. They follow
/// the first few well known songs.
List<Track> withPopularVideos(
  String query,
  List<Track> songs,
  List<Track> videos,
) {
  final asked = searchWords(query).toSet(), have = {for (final s in songs) s.id};
  if (asked.isEmpty) return songs;
  final popular = videos
      .where(
        (v) =>
            !have.contains(v.id) &&
            playsOf(v) >= 100000 &&
            searchWords(v.title).toSet().containsAll(asked),
      )
      .take(5)
      .toList();
  if (popular.isEmpty) return songs;
  var at = 0;
  while (at < 3 && at < songs.length && playsOf(songs[at]) >= 100000) {
    at++;
  }
  if (at == 0 && songs.isNotEmpty) at = 1;
  return [...songs.take(at), ...popular, ...songs.skip(at)];
}

/// One filter of the Search page: what was found so far.
typedef SearchPage = ({
  List<Object> items,
  bool loading,
  bool hasMore,
  String? error,
});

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

/// Artists first, with their photo; then a few completed words, the earlier
/// searches among them; then albums and songs. [known] are artists opened
/// before: they show at once, also without a connection.
List<SearchSuggestion> mergeSuggestions(
  String query,
  Iterable<String> recent,
  List<SearchSuggestion> found, {
  Iterable<CatalogEntity> known = const [],
  int max = 8,
}) {
  final q = searchWords(query).join(' ');
  if (query.trim().isEmpty) {
    return [for (final r in recent.take(max)) SearchSuggestion(r, recent: true)];
  }
  bool fits(String text) =>
      q.isNotEmpty && ' ${searchWords(text).join(' ')}'.contains(' $q');
  final seen = {'$q|'};
  final out = <SearchSuggestion>[];
  void add(SearchSuggestion s) {
    final by = s.kind == 'artist' ? 'artist' : s.subtitle;
    final words = searchWords(s.text).join(' ');
    if (seen.add('${words.isEmpty ? s.text : words}|$by')) out.add(s);
  }

  final artists = [
    for (final a in known)
      if (fits(a.title))
        SearchSuggestion(
          a.title,
          kind: 'artist',
          id: a.id,
          thumbnail: a.thumbnail,
        ),
    ...found.where((s) => s.kind == 'artist' && fits(s.text)),
  ];
  // The whole name before a longer one that starts the same.
  final whole = artists.where((s) => searchWords(s.text).join(' ') == q);
  for (final s in [...whole, ...artists]) {
    if (out.length < 3) add(s);
  }
  final names = out.length;
  for (final r in recent) {
    if (out.length < names + 2 && fits(r)) add(SearchSuggestion(r, recent: true));
  }
  final words = found.where((s) => s.kind.isEmpty && s.thumbnail.isEmpty);
  for (final s in words) {
    if (out.length < names + 3) add(s);
  }
  // An artist left over is one whose name does not match, as after a typo.
  found.where((s) => s.kind.isNotEmpty || s.thumbnail.isNotEmpty).forEach(add);
  words.forEach(add);
  return out.take(max).toList();
}

/// One list of songs, artists and albums, the best match first. [best] is the
/// id of the artist or album the catalogue highlights, if it does. An artist
/// is only listed when meant: channels that merely share a word are left out.
List<Object> mixResults(
  String query,
  List<Track> tracks,
  List<CatalogEntity> entities, {
  String best = '',
}) {
  final asked = searchWords(query), all = asked.toSet(), q = asked.join(' ');
  String name(String text) => searchWords(text).join(' ');
  final singers = [for (final t in tracks.take(8)) ' ${name(t.artist)} '];
  final artists = [
    for (final e in entities)
      if (e.kind == EntityKind.artist)
        if (name(e.title) case final n
            when e.id == best ||
                n == q ||
                n.isNotEmpty &&
                    (searchWords(e.title).every(all.contains) ||
                        singers.any((s) => s.contains(' $n '))))
          e,
  ];
  final exact = artists.where((e) => name(e.title) == q).toList();
  final albums = [
    for (final e in entities)
      if (e.kind == EntityKind.album)
        if (searchWords(e.title) case final title
            when e.id == best ||
                title.isNotEmpty && title.every(all.contains) ||
                all.isNotEmpty && all.every(title.contains) ||
                exact.any((a) => ' ${name(e.subtitle)} '.contains(' ${name(a.title)} ')))
          e,
  ];
  final pick =
      artists.where((e) => e.id == best).firstOrNull ??
      exact.firstOrNull ??
      albums.where((e) => e.id == best).firstOrNull;
  // A song called exactly that wins over an album the same name.
  final song = tracks.firstOrNull;
  final lead =
      pick != null &&
          pick.kind == EntityKind.album &&
          song != null &&
          name(song.title.replaceAll(_noise, '')) == q
      ? null
      : pick;
  final others = artists.where((e) => e != lead).take(2).toList();
  final named = albums.where((e) => name(e.title) == q);
  final records = {
    ...named,
    ...albums,
  }.where((e) => e != lead).take(4).toList();
  return [
    ?lead,
    if (lead == null) ...tracks.take(1),
    if (lead?.kind != EntityKind.artist) ...others,
    ...tracks.skip(lead == null ? 1 : 0).take(lead == null ? 3 : 4),
    ...records,
    if (lead?.kind == EntityKind.artist) ...others,
    ...tracks.skip(4),
  ];
}
