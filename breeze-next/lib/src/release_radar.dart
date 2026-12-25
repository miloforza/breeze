import 'catalog.dart';
import 'json.dart';

/// New albums and singles from the artists someone listens to most. Works
/// without any account; asks YouTube Music rarely and slowly.
class ReleaseRadar {
  static const refreshAfter = Duration(hours: 12);
  static const maxArtists = 12;

  final Future<ArtistPage> Function(String id) artist;
  final Future<Json?> Function() load;
  final Future<void> Function(Json) save;
  final Duration pause;
  final int Function() _now;
  ReleaseRadar({
    required this.artist,
    required this.load,
    required this.save,
    this.pause = const Duration(milliseconds: 700),
    int Function()? now,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  Future<List<CatalogEntity>>? _running;

  Future<List<CatalogEntity>> releases(
    List<({String id, String name})> artists, {
    bool force = false,
  }) => _running ??= _releases(
    artists.where((a) => a.id.startsWith('UC')).take(maxArtists).toList(),
    force,
  ).whenComplete(() => _running = null);

  Future<List<CatalogEntity>> _releases(
    List<({String id, String name})> artists,
    bool force,
  ) async {
    Json? saved;
    try {
      saved = await load();
    } catch (_) {}
    final ids = [for (final a in artists) a.id];
    final old = [for (final e in rows(saved?['releases'])) CatalogEntity.fromJson(e)];
    final fresh =
        _now() - integer(saved?['savedAt']) < refreshAfter.inMilliseconds;
    if (!force && fresh && same(saved?['artists'], ids)) return old;
    if (artists.isEmpty) return const [];

    final found = <(int, CatalogEntity)>[];
    final year = DateTime.fromMillisecondsSinceEpoch(_now()).year;
    var failed = 0;
    for (final (i, a) in artists.indexed) {
      if (i > 0) await Future<void>.delayed(pause);
      try {
        for (final (place, e) in newest(await artist(a.id), year).indexed) {
          // One new thing from every artist first, then the second ones.
          found.add((place * 100 + i, _by(e, a.name)));
        }
      } catch (_) {
        // Offline or refused: more questions would not help.
        if (++failed == 3) break;
      }
    }
    if (found.isEmpty && failed > 0) return old;
    found.sort((x, y) => x.$1.compareTo(y.$1));
    final seen = <String>{};
    final out = [
      for (final (_, e) in found)
        if (seen.add(e.id)) e,
    ];
    try {
      await save({
        'artists': ids,
        'savedAt': _now(),
        'releases': [for (final e in out) e.toJson()],
      });
    } catch (_) {}
    return out;
  }

  static CatalogEntity _by(CatalogEntity e, String artist) =>
      e.subtitle.contains(artist)
      ? e
      : CatalogEntity(
          e.id,
          e.title,
          subtitle: [artist, if (e.subtitle.isNotEmpty) e.subtitle].join(' • '),
          thumbnail: e.thumbnail,
          kind: e.kind,
          params: e.params,
        );

  /// This year's albums and singles on an artist page, plus last year's in
  /// January to March. YouTube Music only tells the year, newest first.
  static List<CatalogEntity> newest(ArtistPage page, int year, {int each = 2}) {
    final out = <CatalogEntity>[];
    for (final section in page.sections) {
      if (RegExp(
        'featured|playlist|fans|video|live',
        caseSensitive: false,
      ).hasMatch(section.title)) {
        continue;
      }
      final albums = section.entities.where((e) => e.kind == EntityKind.album);
      out.addAll(
        albums
            .where((e) {
              final y = RegExp(r'\b(19|20)\d{2}\b').allMatches(e.subtitle).lastOrNull;
              return y != null && int.parse(y[0]!) >= year - 1;
            })
            .take(each),
      );
    }
    int yearOf(CatalogEntity e) => int.parse(
      RegExp(r'\b(19|20)\d{2}\b').allMatches(e.subtitle).last[0]!,
    );
    final order = out.indexed.toList()
      ..sort((a, b) {
        final c = yearOf(b.$2).compareTo(yearOf(a.$2));
        return c == 0 ? a.$1.compareTo(b.$1) : c;
      });
    return [for (final (_, e) in order) e];
  }
}
