import 'dart:math';
import 'catalog.dart';
import 'json.dart';

/// New albums and singles from the artists someone follows and those they
/// listen to most. Works without any account; asks YouTube Music rarely and
/// slowly.
class ReleaseRadar {
  static const refreshAfter = Duration(hours: 12);
  static const maxArtists = 12;

  /// Everyone followed is asked about, up to this many of the latest.
  static const maxFollowed = 50;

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

  /// Whose pages to ask for: the followed first, then the most played until
  /// there are [maxArtists].
  static List<({String id, String name})> pick(
    Iterable<({String id, String name})> followed,
    Iterable<({String id, String name})> played,
  ) {
    final seen = <String>{};
    bool fresh(({String id, String name}) a) =>
        a.id.startsWith('UC') && seen.add(a.id);
    final out = followed.where(fresh).take(maxFollowed).toList();
    return [
      ...out,
      ...played.where(fresh).take(max(0, maxArtists - out.length)),
    ];
  }

  Future<List<CatalogEntity>>? _running;

  Future<List<CatalogEntity>> releases(
    List<({String id, String name})> played, {
    List<({String id, String name})> followed = const [],
    bool force = false,
  }) => _running ??= _releases(
    pick(followed, played),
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
    if (artists.isEmpty) return const [];

    // Each artist keeps their own, so one more to follow is one more question.
    final kept = object(saved?['by']), by = <String, dynamic>{};
    final found = <(int, CatalogEntity)>[];
    final year = DateTime.fromMillisecondsSinceEpoch(_now()).year;
    var asked = 0, failed = 0;
    for (final (i, a) in artists.indexed) {
      var own = object(kept[a.id]);
      final fresh = _now() - integer(own['at']) < refreshAfter.inMilliseconds;
      // Offline or refused: more questions would not help.
      if ((force || !fresh) && failed < 3) {
        if (asked++ > 0) await Future<void>.delayed(pause);
        try {
          final page = await artist(a.id);
          own = {
            'at': _now(),
            'releases': [
              for (final e in newest(page, year)) _by(e, a.name).toJson(),
            ],
          };
        } catch (_) {
          failed++;
        }
      }
      if (own.isEmpty) continue;
      by[a.id] = own;
      for (final (place, e) in rows(own['releases']).indexed) {
        // One new thing from every artist first, then the second ones.
        found.add((place * 100 + i, CatalogEntity.fromJson(e)));
      }
    }
    if (found.isEmpty && failed > 0) {
      return [for (final e in rows(saved?['releases'])) CatalogEntity.fromJson(e)];
    }
    found.sort((x, y) => x.$1.compareTo(y.$1));
    final seen = <String>{};
    final out = [
      for (final (_, e) in found)
        if (seen.add(e.id)) e,
    ];
    if (asked > failed) {
      try {
        await save({
          'by': by,
          'releases': [for (final e in out) e.toJson()],
        });
      } catch (_) {}
    }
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
