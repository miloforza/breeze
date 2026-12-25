import 'dart:math' as math;
import 'json.dart';
import 'models.dart';
import 'platform.dart';
import 'playback.dart';

/// How much room Smart Downloads may take.
const smartCaps = <(int, String)>[
  (500 << 20, '500 MB'),
  (1 << 30, '1 GB'),
  (2 << 30, '2 GB'),
  (5 << 30, '5 GB'),
];

/// What to fetch and what to let go of.
typedef SmartPlan = ({List<Track> add, List<Track> evict});

/// Chooses songs worth having offline: liked lately, or played often. Only
/// ever touches downloads that this feature made ([Download.saved] false);
/// the listener's own never count towards [cap] and are never given up.
///
/// The choice comes from likes and plays alone, so a song that was let go is
/// not fetched again a moment later.
SmartPlan planSmartDownloads({
  required Library library,
  required Iterable<Download> downloads,
  required int cap,
  Quality quality = Quality.high,
  Set<String> skip = const {},
  Set<String> keep = const {},
  int batch = 10,
  int often = 3,
}) {
  final have = {for (final d in downloads) d.track.id: d};
  final stats = object(library.toJson()['listeningStats']);
  int stat(String id, String key) => integer(object(stats[id])[key]);
  bool fits(Track t) =>
      t.source == 'youtube' &&
      t.kind == 'music' &&
      t.duration > 0 &&
      t.duration <= 20 * 60 &&
      !skip.contains(t.id) &&
      !library.excluded(t.id);

  final tracks = library.tracks.where(fits).toList();
  final liked = [
    for (final t in tracks.reversed)
      if (library.reaction(t.id) == Reaction.like) t,
  ].take(60).toList();
  final played =
      [for (final t in tracks) if (stat(t.id, 'plays') >= often) t]
        ..sort((a, b) {
          final more = stat(b.id, 'plays').compareTo(stat(a.id, 'plays'));
          return more != 0
              ? more
              : stat(b.id, 'lastPlayed').compareTo(stat(a.id, 'lastPlayed'));
        });

  final wanted = <String, Track>{};
  for (var i = 0; i < math.max(liked.length, played.length); i++) {
    for (final list in [liked, played]) {
      if (i < list.length) wanted.putIfAbsent(list[i].id, () => list[i]);
    }
  }

  // Generous, so the cap is rarely passed even for a moment.
  final perSecond = switch (quality) {
    Quality.high => 21000,
    _ => 17000,
  };
  int room(Track t) {
    final d = have[t.id];
    return d != null && d.status == DownloadStatus.complete && d.bytes > 0
        ? d.bytes
        : (t.duration * perSecond).round();
  }

  final chosen = <String>{}, add = <Track>[];
  var planned = 0;
  for (final t in wanted.values) {
    final own = have[t.id];
    if (own != null && own.saved) continue;
    final size = room(t);
    if (planned + size > cap) continue;
    planned += size;
    chosen.add(t.id);
    if (own == null) add.add(t);
  }

  final smart = [
    for (final d in downloads)
      if (!d.saved) d,
  ];
  final evict = <Track>[
    // One that failed for good only takes a place.
    for (final d in smart)
      if (d.status == DownloadStatus.error) d.track,
  ];
  final waiting = smart
      .where(
        (d) =>
            d.status == DownloadStatus.queued ||
            d.status == DownloadStatus.downloading,
      )
      .length;
  final next = add.take(math.max(0, batch - waiting)).toList();
  var used = [
    for (final d in smart)
      if (d.status != DownloadStatus.error) room(d.track),
    for (final t in next) room(t),
  ].fold(0, (a, b) => a + b);
  final leaving =
      [
        for (final d in smart)
          if (d.status != DownloadStatus.error &&
              !chosen.contains(d.track.id) &&
              !keep.contains(d.track.id))
            d.track,
      ]..sort(
        (a, b) => stat(a.id, 'lastPlayed').compareTo(stat(b.id, 'lastPlayed')),
      );
  for (final t in leaving) {
    if (used <= cap) break;
    used -= room(t);
    evict.add(t);
  }
  // Still too much, as when what is playing may not go yet: fetch less.
  while (used > cap && next.isNotEmpty) {
    used -= room(next.removeLast());
  }
  return (add: next, evict: evict);
}
