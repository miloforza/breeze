import 'catalog.dart' show CatalogEntity, CatalogSection, EntityKind;
import 'json.dart';
import 'lyrics.dart' show foldAccents;
import 'models.dart';

typedef BlockedArtist = ({String id, String name});
typedef BlockedSong = ({String id, String title, String artist});

String _key(String text) => foldAccents(text.trim().toLowerCase());

/// Artists and songs that Breeze must never suggest. Kept on this device.
/// Playing one on purpose stays possible.
class BlockList {
  final List<BlockedArtist> artists;
  final List<BlockedSong> songs;
  final Set<String> _artistIds, _artistNames, _songIds, _songNames;

  BlockList({Iterable<BlockedArtist> artists = const [], Iterable<BlockedSong> songs = const []})
    : artists = List.unmodifiable(artists),
      songs = List.unmodifiable(songs),
      _artistIds = {for (final a in artists) if (a.id.isNotEmpty) a.id},
      _artistNames = {for (final a in artists) _key(a.name)},
      _songIds = {for (final s in songs) s.id},
      // The same song often exists as audio, video and lyric video.
      _songNames = {for (final s in songs) '${_key(s.title)}|${_key(s.artist)}'};

  factory BlockList.fromJson(Json j) => BlockList(
    artists: [
      for (final a in rows(j['artists']))
        if ('${a['name'] ?? ''}'.trim().isNotEmpty)
          (id: '${a['id'] ?? ''}', name: '${a['name']}'),
    ],
    songs: [
      for (final s in rows(j['songs']))
        if ('${s['id'] ?? ''}'.isNotEmpty)
          (
            id: '${s['id']}',
            title: '${s['title'] ?? ''}',
            artist: '${s['artist'] ?? ''}',
          ),
    ],
  );

  Json toJson() => {
    'artists': [for (final a in artists) {'id': a.id, 'name': a.name}],
    'songs': [
      for (final s in songs) {'id': s.id, 'title': s.title, 'artist': s.artist},
    ],
  };

  bool get isEmpty => artists.isEmpty && songs.isEmpty;

  /// Everyone credited on [track], with an id where the catalogue has one.
  static List<BlockedArtist> artistsOf(Track track) {
    final known = [
      for (final a in rows(track.catalog?['artists']))
        if ('${a['name'] ?? ''}'.trim().isNotEmpty)
          (id: '${a['id'] ?? ''}', name: '${a['name']}'.trim()),
    ];
    if (known.isNotEmpty) return known;
    final name = track.artist.trim();
    return name.isEmpty ? const [] : [(id: '', name: name)];
  }

  bool _artist(String id, String name) => id.isNotEmpty && _artistIds.isNotEmpty
      ? _artistIds.contains(id) ||
            // Blocked from a song that did not know the artist's id.
            artists.any((a) => a.id.isEmpty && _key(a.name) == _key(name))
      : _artistNames.contains(_key(name));

  bool blocks(Track track) =>
      _songIds.contains(track.id) ||
      _songNames.contains('${_key(track.title)}|${_key(track.artist)}') ||
      artistsOf(track).any((a) => _artist(a.id, a.name)) ||
      _artistNames.isNotEmpty &&
          track.artist
              .split(RegExp(r',| & | feat\. | ft\. '))
              .any((name) => _artistNames.contains(_key(name)));

  bool blocksEntity(CatalogEntity e) => switch (e.kind) {
    EntityKind.artist => _artist(e.id, e.title),
    EntityKind.album =>
      e.subtitle
          .split(RegExp(r'[•·,]| & '))
          .any((part) => _artistNames.contains(_key(part))),
    _ => false,
  };

  /// A page's shelves without anything blocked; emptied shelves go too.
  /// [ai] recognises music to leave out for another reason.
  List<CatalogSection> filter(
    List<CatalogSection> sections, {
    ({bool Function(Track) track, bool Function(String id) artist})? ai,
  }) => isEmpty && ai == null
      ? sections
      : [
          for (final s in sections)
            CatalogSection(
              s.title,
              [
                for (final t in s.tracks)
                  if (!blocks(t) && !(ai?.track(t) ?? false)) t,
              ],
              [
                for (final e in s.entities)
                  if (!blocksEntity(e) && !(ai?.artist(e.id) ?? false)) e,
              ],
            ),
        ].where((s) => !s.isEmpty).toList();

  BlockList withArtist(BlockedArtist a) => BlockList(
    artists: [a, for (final x in artists) if (_key(x.name) != _key(a.name)) x],
    songs: songs,
  );
  BlockList withSong(Track t) => BlockList(
    artists: artists,
    songs: [
      (id: t.id, title: t.title, artist: t.artist),
      for (final x in songs) if (x.id != t.id) x,
    ],
  );
  BlockList withoutArtist(BlockedArtist a) =>
      BlockList(artists: artists.where((x) => x != a), songs: songs);
  BlockList withoutSong(String id) =>
      BlockList(artists: artists, songs: songs.where((s) => s.id != id));
}
