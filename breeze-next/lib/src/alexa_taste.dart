import 'dart:math';
import 'package:dio/dio.dart';
import 'interests.dart';
import 'models.dart';
import 'search.dart';
import 'taste.dart';

/// Songs, and what Alexa calls them: "Tocando ...".
typedef AlexaMix = ({String name, List<Track> songs});

/// Without other recordings of the same song.
List<Track> unlikeSongs(Iterable<Track> tracks) {
  final seen = <String>{};
  return [
    for (final t in tracks)
      if (seen.add(
        searchWords(t.title.split(RegExp(r'(?<=.)[(\[]')).first).join(' '),
      ))
        t,
  ];
}

/// What to play when someone only asks an Echo for music, from what this
/// Breeze knows about their taste. Another mix every time.
class AlexaTaste {
  final Library Function() library;

  /// Similar songs, songs for some words, and what the country listens to.
  final Future<List<Track>> Function(Track seed) radio;
  final Future<List<Track>> Function(String query) search;
  final Future<List<Track>> Function() popular;

  /// Leaves out what the listener blocked.
  final List<Track> Function(List<Track> tracks) allowed;
  final bool Function(Track track)? skip;

  /// Someone waits in front of the Echo: what comes later is left out.
  final Duration patience;
  final Random random;
  AlexaTaste({
    required this.library,
    required this.radio,
    required this.search,
    required this.popular,
    required this.allowed,
    this.skip,
    this.patience = const Duration(milliseconds: 2500),
    Random? random,
  }) : random = random ?? Random();

  Future<AlexaMix> call(CancelToken token) async {
    final mine = await _mine();
    if (mine.length >= 5) return (name: 'músicas do seu gosto', songs: mine);
    final songs = _playable(await _soon(popular()))..shuffle(random);
    return (
      name: 'as músicas mais tocadas',
      songs: [...songs, ...mine].take(40).toList(),
    );
  }

  Future<List<Track>> _mine() async {
    final library = this.library(), now = DateTime.now();
    final artists = tasteArtists(
      library,
      now: now.millisecondsSinceEpoch,
      skip: skip,
    ).take(8).toList()..shuffle(random);
    final some = artists.take(4).toList();
    // Nothing heard yet, but perhaps picked or followed.
    final names = artists.length >= 3 || !library.personalized
        ? const <String>[]
        : ({
            for (final a in library.followedArtists) a.name,
            ...interestQueries(library, day: random.nextInt(1000)),
          }.toList()..shuffle(random)).take(3).toList();
    final found = await Future.wait([
      for (final a in some.take(3))
        _soon(radio(a.songs[random.nextInt(min(4, a.songs.length))])),
      for (final name in names) _soon(search(name)),
    ]);
    final fresh = suggestionOrder(
      tasteMix([for (final list in found) _playable(list)], library),
      library,
    );
    final known = [
      for (final a in some) a.songs.take(6).toList()..shuffle(random),
    ];
    final loved = [
      for (var i = 0; i < 3; i++)
        for (final songs in known)
          if (i < songs.length) songs[i],
    ];
    final own = library.allowRepeats || fresh.isEmpty
        ? _playable(loved)
        : const <Track>[];
    // A song they love, then two that go with it.
    final mix = <String, Track>{};
    for (var i = 0; i < max(own.length, fresh.length); i++) {
      for (final t in [
        if (i < own.length) own[i],
        ...fresh.skip(2 * i).take(2),
      ]) {
        mix[t.id] ??= t;
      }
    }
    return unlikeSongs(mix.values).take(40).toList();
  }

  List<Track> _playable(List<Track> tracks) => [
    for (final t in allowed(tracks))
      if (t.kind == 'music' &&
          t.source == 'youtube' &&
          !library().excluded(t.id) &&
          !(skip?.call(t) ?? false))
        t,
  ];

  Future<List<Track>> _soon(Future<List<Track>> list) =>
      list.timeout(patience).catchError((Object _) => <Track>[]);
}

typedef AlexaHeard =
    void Function(Track track, {double seconds, bool started, bool completed});

/// Turns what the Echo says about playing into listening time. Nothing is ever
/// counted as skipped: the Echo stops songs for many other reasons.
class AlexaPlays {
  final AlexaHeard heard;
  AlexaPlays(this.heard);

  String _id = '';
  double _from = 0;

  void report(Track track, String kind, int offset) {
    final at = offset / 1000;
    switch (kind) {
      case 'PlaybackStarted':
        // Going on after a pause is not another play.
        final again = track.id == _id && at > 1;
        _id = track.id;
        _from = at;
        if (!again) heard(track, started: true);
      case 'PlaybackStopped' || 'PlaybackFinished' when track.id == _id:
        final done = kind == 'PlaybackFinished';
        // One entry takes five minutes at most.
        for (var left = max(0.0, at - _from); left > 300; left -= 300) {
          heard(track, seconds: 300);
          _from += 300;
        }
        heard(track, seconds: max(0, at - _from), completed: done);
        _from = at;
        if (done) _id = '';
    }
  }
}
