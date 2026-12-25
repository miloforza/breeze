import 'json.dart';
import 'models.dart';

enum ReplayRange { week, month, year, all, custom }

/// What was heard of one song.
typedef ReplaySong = ({Track track, double seconds, int plays});

/// An artist or album with everything heard of it. [track] is its most-played
/// song, for the cover.
typedef ReplayGroup = ({
  String name,
  String id,
  Track track,
  double seconds,
  int plays,
});

class Replay {
  final List<ReplaySong> songs;
  final List<ReplayGroup> artists, albums;
  final double seconds;
  final int plays;

  /// Seconds listened per day, first day first. Empty for All Time.
  final List<({DateTime day, double seconds})> days;
  const Replay({
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.seconds = 0,
    this.plays = 0,
    this.days = const [],
  });
  bool get isEmpty => songs.isEmpty;
  Duration get time => Duration(seconds: seconds.round());
}

/// Listening per day, kept on this device only. The synced library knows just
/// totals per song, so "This Week" needs its own diary.
class ReplayLog {
  static const maxDays = 800, maxSongs = 4000;

  /// Day (`2026-12-24`) → song id → (seconds, plays).
  final Map<String, Map<String, (double, int)>> _days;
  final Map<String, Track> _tracks;
  ReplayLog._(this._days, this._tracks);
  ReplayLog() : this._({}, {});

  factory ReplayLog.fromJson(Json? saved) {
    final log = ReplayLog();
    for (final MapEntry(:key, :value) in object(saved?['days']).entries) {
      if (DateTime.tryParse(key) == null) continue;
      final day = <String, (double, int)>{};
      for (final song in object(value).entries) {
        final v = song.value;
        if (v is List && v.length == 2 && v[0] is num && v[1] is num) {
          day[song.key] = ((v[0] as num).toDouble(), (v[1] as num).toInt());
        }
      }
      if (day.isNotEmpty) log._days[key] = day;
    }
    for (final t in rows(saved?['tracks'])) {
      try {
        final track = Track.fromJson(t);
        log._tracks[track.id] = track;
      } catch (_) {}
    }
    return log;
  }

  Json toJson() => {
    'version': 1,
    'days': {
      for (final MapEntry(:key, :value) in _days.entries)
        key: {
          for (final e in value.entries)
            e.key: [double.parse(e.value.$1.toStringAsFixed(1)), e.value.$2],
        },
    },
    'tracks': [for (final t in _tracks.values) t.toJson()],
  };

  bool get isEmpty => _days.isEmpty;

  /// The first day anything was written down.
  DateTime? get since => _days.isEmpty
      ? null
      : DateTime.parse(_days.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b));

  static String dayOf(DateTime at) =>
      '${at.year.toString().padLeft(4, '0')}-'
      '${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  void add(Track track, DateTime at, {double seconds = 0, bool started = false}) {
    if (track.kind != 'music' || seconds <= 0 && !started) return;
    final day = _days.putIfAbsent(dayOf(at), () => {});
    final (s, n) = day[track.id] ?? (0.0, 0);
    day[track.id] = (s + seconds, n + (started ? 1 : 0));
    _tracks[track.id] = track;
    _trim();
  }

  void _trim() {
    while (_days.length > maxDays) {
      _days.remove(_days.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b));
    }
    if (_tracks.length <= maxSongs) return;
    final used = {for (final d in _days.values) ...d.keys};
    _tracks.removeWhere((id, _) => !used.contains(id));
  }

  /// First and last day of [range], both included. Weeks start on Monday.
  static (DateTime, DateTime) span(
    ReplayRange range,
    DateTime now, {
    DateTime? from,
    DateTime? to,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    return switch (range) {
      ReplayRange.week => (
        DateTime(today.year, today.month, today.day - today.weekday + 1),
        today,
      ),
      ReplayRange.month => (DateTime(today.year, today.month), today),
      ReplayRange.year => (DateTime(today.year), today),
      ReplayRange.all => (DateTime(1970), today),
      ReplayRange.custom => () {
        final a = from ?? today, b = to ?? today;
        return a.isAfter(b) ? (b, a) : (a, b);
      }(),
    };
  }

  /// Adds up a range. All Time also uses the totals in [library], which go
  /// back to before the diary and include synced devices.
  Replay summary(
    ReplayRange range, {
    required DateTime now,
    DateTime? from,
    DateTime? to,
    Library? library,
    bool Function(Track)? hidden,
  }) {
    final (first, last) = span(range, now, from: from, to: to);
    final a = dayOf(first), b = dayOf(last);
    final total = <String, (double, int)>{};
    for (final MapEntry(:key, :value) in _days.entries) {
      if (key.compareTo(a) < 0 || key.compareTo(b) > 0) continue;
      for (final MapEntry(key: id, value: (s, n)) in value.entries) {
        final (s0, n0) = total[id] ?? (0.0, 0);
        total[id] = (s0 + s, n0 + n);
      }
    }
    final tracks = {..._tracks};
    if (range == ReplayRange.all && library != null) {
      final stats = object(library.toJson()['listeningStats']);
      for (final t in library.tracks.where((t) => t.kind == 'music')) {
        final j = object(stats[t.id]);
        final heard = j['seconds'] is num ? (j['seconds'] as num).toDouble() : 0.0;
        final plays = integer(j['plays']);
        if (heard <= 0 && plays <= 0) continue;
        final (s0, n0) = total[t.id] ?? (0.0, 0);
        total[t.id] = (heard > s0 ? heard : s0, plays > n0 ? plays : n0);
        tracks.putIfAbsent(t.id, () => t);
      }
    }
    final songs = <ReplaySong>[
      for (final MapEntry(key: id, value: (s, n)) in total.entries)
        if (tracks[id] case final t? when !(hidden?.call(t) ?? false))
          (track: t, seconds: s, plays: n),
    ]..sort(
      (x, y) => _rank(x.plays, x.seconds, y.plays, y.seconds, x.track.title, y.track.title),
    );
    return Replay(
      songs: songs,
      artists: _group(songs, _artistOf),
      albums: _group(songs, _albumOf),
      seconds: songs.fold(0, (sum, s) => sum + s.seconds),
      plays: songs.fold(0, (sum, s) => sum + s.plays),
      days: range == ReplayRange.all
          ? const []
          : [
              for (
                var d = first;
                !d.isAfter(last);
                d = DateTime(d.year, d.month, d.day + 1)
              )
                (
                  day: d,
                  seconds: (_days[dayOf(d)] ?? const {}).values.fold(
                    0.0,
                    (sum, v) => sum + v.$1,
                  ),
                ),
            ],
    );
  }

  /// Time listened decides, so one skipped song does not beat a long one.
  static int _rank(int n1, double s1, int n2, double s2, String a, String b) {
    var c = s2.compareTo(s1);
    if (c == 0) c = n2.compareTo(n1);
    return c == 0 ? a.compareTo(b) : c;
  }

  static ({String key, String name, String id})? _artistOf(Track t) {
    final first = rows(t.catalog?['artists']).firstOrNull;
    final name = '${first?['name'] ?? t.artist.split(',').first}'.trim();
    if (name.isEmpty || name == 'YouTube' || name == 'YouTube Music') return null;
    final id = '${first?['id'] ?? ''}';
    return (key: name.toLowerCase(), name: name, id: id);
  }

  static ({String key, String name, String id})? _albumOf(Track t) {
    final album = object(t.catalog?['album']);
    final name = '${album['title'] ?? ''}'.trim(), id = '${album['id'] ?? ''}';
    if (name.isEmpty) return null;
    return (key: id.isEmpty ? '$name|${t.artist}' : id, name: name, id: id);
  }

  static List<ReplayGroup> _group(
    List<ReplaySong> songs,
    ({String key, String name, String id})? Function(Track) of,
  ) {
    final out = <String, ReplayGroup>{};
    for (final s in songs) {
      final g = of(s.track);
      if (g == null) continue;
      final old = out[g.key];
      out[g.key] = (
        name: old?.name ?? g.name,
        id: old != null && old.id.isNotEmpty ? old.id : g.id,
        track: old?.track ?? s.track,
        seconds: (old?.seconds ?? 0) + s.seconds,
        plays: (old?.plays ?? 0) + s.plays,
      );
    }
    return out.values.toList()..sort(
      (x, y) => _rank(x.plays, x.seconds, y.plays, y.seconds, x.name, y.name),
    );
  }
}
