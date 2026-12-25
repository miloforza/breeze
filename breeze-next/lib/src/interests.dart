import 'dart:math';
import 'json.dart';
import 'models.dart';

/// The styles to pick from, with the ids every Breeze app shares.
typedef InterestGenre = ({String id, String label, String group, String query});

const List<InterestGenre> interestGenres = [
  (id: 'alternative', label: 'Alternative & Indie', group: 'core', query: 'indie alternative music'),
  (id: 'pop', label: 'Pop', group: 'core', query: 'pop hits music'),
  (id: 'rock', label: 'Rock', group: 'core', query: 'rock music'),
  (id: 'jazz', label: 'Jazz', group: 'core', query: 'jazz music'),
  (id: 'electronic', label: 'Electronic & Dance', group: 'core', query: 'electronic dance music'),
  (id: 'classical', label: 'Classical', group: 'core', query: 'classical music'),
  (id: 'hip-hop', label: 'Hip-Hop & Rap', group: 'core', query: 'hip hop rap music'),
  (id: 'rnb', label: 'R&B & Soul', group: 'core', query: 'rnb soul music'),
  (id: 'acoustic', label: 'Acoustic & Folk', group: 'core', query: 'acoustic folk music'),
  (id: 'ambient', label: 'Ambient', group: 'core', query: 'ambient chill music'),
  (id: 'instrumental', label: 'Instrumental', group: 'core', query: 'instrumental music'),
  (id: 'metal', label: 'Metal', group: 'core', query: 'heavy metal rock music'),
  (id: 'blues', label: 'Blues', group: 'core', query: 'blues music'),
  (id: 'country', label: 'Country & Americana', group: 'core', query: 'country americana music'),
  (id: 'k-pop', label: 'K-Pop', group: 'international', query: 'k-pop korean pop music'),
  (id: 'j-pop', label: 'J-Pop', group: 'international', query: 'j-pop japanese music'),
  (id: 'latin', label: 'Latin', group: 'international', query: 'latin music'),
  (id: 'reggae', label: 'Reggae & Caribbean', group: 'international', query: 'reggae caribbean music'),
  (id: 'african', label: 'African', group: 'international', query: 'afrobeats african music'),
  (id: 'arabic', label: 'Arabic', group: 'international', query: 'arabic music'),
  (id: 'indian', label: 'Bollywood & Indian', group: 'international', query: 'bollywood indian music'),
  (id: 'gospel', label: 'Christian & Gospel', group: 'international', query: 'gospel christian music'),
  (id: 'decades', label: 'Decades', group: 'international', query: 'classic hits decades music'),
  (id: 'soundtracks', label: 'Soundtracks & Musicals', group: 'international', query: 'movie soundtrack orchestral music'),
  (id: 'world', label: 'Around the world', group: 'international', query: 'world fusion global music'),
  (id: 'samba', label: 'Samba & pagode', group: 'brazil', query: 'samba pagode brazilian music'),
  (id: 'mpb', label: 'MPB', group: 'brazil', query: 'MPB musica popular brasileira'),
  (id: 'sertanejo', label: 'Sertanejo', group: 'brazil', query: 'sertanejo musica brasileira'),
  (id: 'forro', label: 'Forró', group: 'brazil', query: 'forro piseiro musica brasileira'),
  (id: 'brazilian-funk', label: 'Brazilian funk', group: 'brazil', query: 'funk brasileiro hits'),
  (id: 'bossa-nova', label: 'Bossa nova', group: 'brazil', query: 'bossa nova brazilian jazz'),
  (id: 'axe', label: 'Axé', group: 'brazil', query: 'axe music bahia brazil'),
  (id: 'brazilian-pop', label: 'Brazilian pop', group: 'brazil', query: 'pop brasileiro music'),
  (id: 'brazilian-rap', label: 'Brazilian rap & trap', group: 'brazil', query: 'rap trap brasileiro'),
  (id: 'brazilian-rock', label: 'Brazilian rock', group: 'brazil', query: 'rock nacional brasileiro'),
  (id: 'regional-mexican', label: 'Regional Mexican', group: 'regional', query: 'regional mexican music'),
  (id: 'reggaeton', label: 'Reggaeton & Urbano', group: 'regional', query: 'reggaeton urbano music'),
  (id: 'cumbia', label: 'Cumbia', group: 'regional', query: 'cumbia music'),
  (id: 'tango', label: 'Tango', group: 'regional', query: 'tango argentino music'),
  (id: 'flamenco', label: 'Flamenco', group: 'regional', query: 'flamenco spanish music'),
  (id: 'amapiano', label: 'Amapiano', group: 'regional', query: 'amapiano south african music'),
  (id: 'uk-rap', label: 'UK Rap & Grime', group: 'regional', query: 'uk rap grime music'),
  (id: 'french-pop', label: 'French Pop & Chanson', group: 'regional', query: 'french pop chanson music'),
  (id: 'fado', label: 'Fado', group: 'regional', query: 'fado portuguese music'),
];

/// The answers to "How adventurous?".
const discoveryOptions = [
  ('familiar', 'More familiar'),
  ('balanced', 'Balanced'),
  ('discover', 'More discovery'),
];

/// Who a song is by, for comparing taste.
Iterable<String> artistKeys(Track t) sync* {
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

/// The searches that bring the picked artists and styles onto Home. Another
/// few each day, so that a long list gets its turn.
List<String> interestQueries(Library library, {required int day, int limit = 3}) {
  if (!library.personalized) return const [];
  final wanted = [
    for (final a in library.interests('artists')) '$a official audio',
    for (final id in library.interests('genres'))
      ...interestGenres.where((g) => g.id == id).map((g) => g.query),
  ];
  return [
    for (var i = 0; i < min(limit, wanted.length); i++)
      wanted[(day * limit + i) % wanted.length],
  ];
}

/// Leaves out songs heard before if asked to, and puts familiar or new artists
/// first, as set under "How adventurous?".
List<Track> suggestionOrder(Iterable<Track> tracks, Library library) {
  var list = tracks.toList();
  if (!library.allowRepeats) {
    final heard = {for (final t in library.history) t.id};
    final fresh = list
        .where((t) => !heard.contains(t.id) && !library.played(t.id))
        .toList();
    if (fresh.isNotEmpty) list = fresh;
  }
  if (!library.personalized || library.discovery == 'balanced') return list;
  final known = library.familiarArtists;
  final near = <Track>[], far = <Track>[];
  for (final t in list) {
    (artistKeys(t).any(known.contains) ? near : far).add(t);
  }
  return library.discovery == 'familiar'
      ? [...near, ...far]
      : [...far, ...near];
}
