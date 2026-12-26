import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

final _now = DateTime.now().millisecondsSinceEpoch;
const _day = 86400000;

Track _song(String id, String artist, {String kind = 'music'}) =>
    Track.fromJson({
      'id': id.padRight(11, '0'),
      'title': 'Title $id',
      'artist': artist,
      'duration': 200,
      if (kind != 'music') 'kind': kind,
    });

Json _heard(
  int seconds, {
  int ago = 0,
  int skips = 0,
  int completions = 0,
  String kind = 'music',
}) => {
  'seconds': seconds,
  'plays': 1,
  'skips': skips,
  'completions': completions,
  'lastPlayed': _now - ago * _day,
  'kind': kind,
};

Library _library(
  Map<Track, Json> heard, {
  Json reactions = const {},
  Json settings = const {},
  List<Json> subscriptions = const [],
}) => Library.fromJson({
  'version': 1,
  'playlists': <Json>[],
  'knownTracks': [for (final t in heard.keys) t.toJson()],
  'listeningStats': {for (final e in heard.entries) e.key.id: e.value},
  'reactions': reactions,
  'settings': settings,
  'subscriptions': subscriptions,
});

List<String> _artists(Library l) => [
  for (final a in tasteArtists(l, now: _now)) a.name,
];

Json _queued(String id, String artist) => {
  'playlistPanelVideoRenderer': {
    'navigationEndpoint': {
      'watchEndpoint': {
        'videoId': id,
        'watchEndpointMusicSupportedConfigs': {
          'watchEndpointMusicConfig': {
            'musicVideoType': 'MUSIC_VIDEO_TYPE_ATV',
          },
        },
      },
    },
    'title': {
      'runs': [
        {'text': 'Title $id'},
      ],
    },
    'longBylineText': {
      'runs': [
        {'text': artist},
      ],
    },
    'lengthText': {
      'runs': [
        {'text': '3:20'},
      ],
    },
  },
};

Json _apple(int i, {String? name, String? feed}) => {
  'collectionId': i,
  'collectionName': name ?? 'Show $i',
  'artistName': 'Host $i',
  'feedUrl': feed ?? 'https://feeds.example.com/$i',
  'artworkUrl600': 'https://img.example.com/$i.jpg',
  'genreIds': ['26', '1318'],
};

/// Apple's directory: everything asked of it is kept in [asked].
(int, Object) _directory(RequestOptions o, List<String> asked) {
  asked.add('${o.uri}');
  final path = o.uri.path;
  return (
    200,
    jsonEncode(
      path == '/search'
          ? {
              'results': o.uri.queryParameters['term'] == 'Lex Talks'
                  ? [_apple(90, name: 'Something else'), _apple(1, name: 'Lex Talks')]
                  : [_apple(91, name: 'Not that one')],
            }
          : path == '/lookup'
          ? {
              'results': [
                _apple(1, name: 'Lex Talks'),
                for (var i = 2; i < 9; i++) _apple(i),
                _apple(9, feed: 'http://127.0.0.1/feed'),
              ],
            }
          : {
              'feed': {
                'entry': [
                  for (var i = 1; i < 10; i++)
                    {
                      'id': {
                        'attributes': {'im:id': '$i'},
                      },
                    },
                ],
              },
            },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('favourites come from what is heard, liked and skipped', () {
    final a = _song('a', 'Alpha'), b = _song('b', 'Beta'), c = _song('c', 'Gamma');
    final old = _song('d', 'Long ago'), skipped = _song('e', 'Skipped');
    final short = _song('f', 'Barely'), pod = _song('g', 'Talk', kind: 'podcasts');
    final heard = {
      a: _heard(1200),
      b: _heard(600),
      c: _heard(3000),
      old: _heard(3000, ago: 300),
      skipped: _heard(2000, skips: 3),
      short: _heard(60),
      pod: _heard(3000, kind: 'podcasts'),
    };
    expect(_artists(_library(heard)), ['Gamma', 'Alpha', 'Beta']);
    // A like counts for a lot, a dislike takes the song out.
    expect(
      _artists(_library(heard, reactions: {b.id: 'like', c.id: 'dislike'})),
      ['Beta', 'Alpha'],
    );
    final off = _library(heard, settings: {'personalization': false});
    expect(_artists(off), isEmpty);
    expect(tasteShows(off, now: _now), isEmpty);
    expect(tasteShows(_library(heard), now: _now), ['Talk']);
  });

  test('For you goes by several artists, never by one song', () {
    TasteArtist artist(int i, [int liked = 3]) => (
      name: 'A$i',
      songs: [for (var s = 0; s < 3; s++) _song('s$i$s', 'A$i')],
      liked: liked,
    );
    expect(tasteSeeds([artist(1), artist(2)], 0), isEmpty);
    final many = [for (var i = 0; i < 12; i++) artist(i)];
    final today = tasteSeeds(many, 0), tomorrow = tasteSeeds(many, 1);
    expect({for (final t in today) t.artist}, hasLength(8));
    expect(today.first.id, isNot(tomorrow.first.id));

    // One loved song is not a loved artist, however often it plays.
    final single = [artist(0, 1), for (var i = 1; i < 5; i++) artist(i)];
    expect(tasteSeeds(single, 0).map((t) => t.artist), isNot(contains('A0')));
    expect(tasteSeeds(single.take(3).toList(), 0), hasLength(3));
    expect(tasteLoved(single).map((a) => a.name), isNot(contains('A0')));
    final hit = tasteArtists(
      _library({
        _song('z1', 'Funk'): _heard(3600, completions: 20),
        _song('z2', 'Funk'): _heard(100),
        _song('z3', 'Funk'): _heard(90),
      }),
      now: _now,
    );
    expect(hit.single.liked, 1);
    expect(tasteLoved(hit), isEmpty);

    // Kept songs count, five of each artist at most.
    final library = Library.fromJson({
      'version': 1,
      'playlists': [
        {
          'id': 'p',
          'name': 'P',
          'tracks': [
            for (var i = 0; i < 40; i++) _song('k$i', 'Kept').toJson(),
            _song('one', 'Just one').toJson(),
          ],
        },
      ],
      'knownTracks': [_song('h', 'Heard').toJson()],
      'listeningStats': {_song('h', 'Heard').id: _heard(900)},
    });
    expect(_artists(library), ['Heard', 'Kept']);
  });

  test('takes turns by the day, and always keeps the favourite', () {
    final best = ['a', 'b', 'c', 'd'];
    final days = [for (var d = 0; d < 6; d++) tasteTurns(best, d)];
    expect(days.every((d) => d.length == 2 && d.first == 'a'), isTrue);
    expect({for (final d in days) d.last}, {'b', 'c', 'd'});
    expect(tasteTurns(['a'], 5), ['a']);
  });

  test('songs that fit several favourites come first', () {
    final x = _song('x', 'X'), y = _song('y', 'Y'), z = _song('z', 'Z');
    final no = _song('n', 'No');
    final library = _library({no: _heard(30, skips: 2)});
    expect(
      [for (final t in tasteMix([[x, y], [no, z, y]], library)) t.title],
      ['Title y', 'Title x', 'Title z'],
    );
    // One list stays as it came.
    final same = [for (var i = 0; i < 9; i++) _song('s$i', 'Same')];
    expect(tasteMix([same, const []], library), same);
    expect(tasteMix([same, [x]], library).where((t) => t.artist == 'Same').length, 4);
  });

  test('similar shows come from the same topic in the same country', () async {
    final asked = <String>[];
    final similar = SimilarShows(
      stub((o) => _directory(o, asked)),
      country: () => 'br',
    );
    final shows = await similar.like('Lex Talks');
    // The unsafe address is left out.
    expect([for (final s in shows) s.title], [
      for (var i = 2; i < 9; i++) 'Show $i',
    ]);
    expect(showAddress(shows.first), 'https://feeds.example.com/2');
    expect(asked[0], contains('country=br'));
    expect(asked[1], contains('/br/rss/toppodcasts/limit=30/genre=1318/json'));
    await similar.like('Lex Talks');
    expect(asked, hasLength(3), reason: 'Asked once');
    expect(await similar.like('Nobody knows it'), isEmpty);
  });

  test('Home and Podcasts say because of what', () async {
    final dir = Directory.systemTemp.createTempSync('breeze-taste');
    addTearDown(() => dir.deleteSync(recursive: true));
    final a = _song('a', 'Alpha'), b = _song('b', 'Beta'), c = _song('c', 'Gamma');
    final talk = _song('g', 'Lex Talks', kind: 'podcasts');
    // Found with an ordinary search, so only its title says what it is.
    final recited = Track.fromJson({
      'id': 'q'.padRight(11, '0'),
      'title': 'Surah Al Baqarah (سورة البقرة)',
      'artist': 'Tilawah',
      'duration': 7000,
    });
    final db = BreezeDb(NativeDatabase(File('${dir.path}/breeze.db')));
    await db.saveLibrary(
      _library({
        recited: _heard(3600, completions: 20),
        _song('o', 'One hit'): _heard(3600, completions: 20),
        for (final (id, artist) in [('a', 'Alpha'), ('b', 'Beta'), ('c', 'Gamma')])
          for (var i = 1; i < 3; i++) _song('$id$i', artist): _heard(300),
        a: _heard(1200),
        b: _heard(900),
        c: _heard(600),
        talk: _heard(1200, kind: 'podcasts'),
      }),
    );
    await db.close();
    final asked = <String>[];
    final app = await DesktopBreeze.boot(
      dataDir: dir,
      engine: Engine(),
      executor: NativeDatabase(File('${dir.path}/breeze.db')),
      http: stub((o) {
        if (o.uri.host == 'itunes.apple.com') {
          return _directory(o, asked);
        }
        if (o.uri.path.endsWith('/next')) {
          // Each favourite's own radio, so none is a copy of another.
          final seed = '${object(o.data)['videoId']}'.substring(0, 1);
          return (
            200,
            <String, Object?>{
              'x': [
                _queued(a.id, 'Alpha'),
                _queued('own00000001', 'Alpha'),
                for (var i = 0; i < 40; i++)
                  _queued('s$seed${'$i'.padLeft(9, '0')}', 'Other $seed$i'),
              ],
            },
          );
        }
        return (404, <String, Object?>{});
      }),
      extract: (id, token) async => [audio(id)],
      mediaControls: false,
    );
    addTearDown(app.dispose);
    await app.ui.refreshHome();
    final home = app.ui.homeSections;
    expect(
      [for (final s in home) s.title],
      ['For you', 'Because you listen to Alpha', startsWith('Because')],
    );
    // Something of all three, right at the start.
    final first = {for (final t in home.first.tracks.take(20)) t.id};
    for (final seed in ['sa', 'sb', 'sc']) {
      expect(first.where((id) => id.startsWith(seed)), isNotEmpty);
    }
    expect(home[1].tracks.length, greaterThan(10));
    expect(home[1].tracks.any((t) => t.artist == 'Alpha'), isFalse);
    expect(home[1].tracks.any((t) => first.contains(t.id)), isFalse);

    await app.ui.loadPodcasts();
    final shows = app.ui.podcastPage.single;
    expect(shows.title, 'Because you listen to Lex Talks');
    expect(shows.entities.first.title, 'Show 2', reason: 'Not the show itself');

    // Kept for a while, but not once something else is the favourite.
    final before = asked.length;
    await app.ui.loadPodcasts();
    expect(asked.length, before);
    app.ui.subscribePodcast({
      'id': 'feed-${mediaHash('https://feeds.example.com/2')}',
      'url': 'https://feeds.example.com/2',
      'title': 'Show 2',
    });
    await app.ui.loadPodcasts();
    expect(asked.length, greaterThan(before));
    expect(app.ui.podcastPage.first.entities.first.title, 'Show 3');
  });
}
