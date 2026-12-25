import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart'
    show DioException, DioExceptionType, RequestOptions, Response, ResponseBody;
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

const _host = 'https://mvod.itunes.apple.com/a';
const _list = '''
#EXTM3U
#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=1,CODECS="avc1.64001f",RESOLUTION=486x486,URI="x.m3u8"
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=900,VIDEO-RANGE=SDR,CODECS="avc1.64001f",RESOLUTION=360x360
s360.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=2000,VIDEO-RANGE=SDR,CODECS="avc1.64001f",RESOLUTION=486x486
s486b.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=1000,VIDEO-RANGE=SDR,CODECS="avc1.64001f",RESOLUTION=486x486
s486.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=500,VIDEO-RANGE=SDR,CODECS="hvc1.2",RESOLUTION=486x486
h486.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=3000,VIDEO-RANGE=SDR,CODECS="avc1.64001f",RESOLUTION=960x960
s960.m3u8
#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=9,BANDWIDTH=300,VIDEO-RANGE=SDR,CODECS="avc1.64001f",RESOLUTION=480x640
tall.m3u8
''';

/// As Apple writes them: one file, asked for in ranges.
const _one = '''
#EXTM3U
#EXT-X-MAP:URI="clip.mp4",BYTERANGE="897@0"
#EXTINF:2.9,
#EXT-X-BYTERANGE:5000@897
clip.mp4
#EXTINF:2.9,
#EXT-X-BYTERANGE:6000
clip.mp4
#EXT-X-ENDLIST
''';
const _pieces = '''
#EXTM3U
#EXT-X-MAP:URI="init.mp4"
#EXTINF:2.9,
a.m4s
#EXTINF:2.9,
b.m4s
#EXT-X-ENDLIST
''';

Track _track({
  String album = 'Night Bus',
  String title = 'Song',
  String artist = 'Ana',
}) => Track.fromJson({
  ...song(1).toJson(),
  'title': title,
  'artist': artist,
  'catalog': {
    'provider': 'youtube-music',
    'artists': [
      {'name': artist, 'id': ''},
    ],
    'album': {'id': 'MPREb_abcdefgh', 'title': album},
  },
});

Json _found(int id, String title, String artist, String album) => {
  'collectionId': id,
  'trackName': title,
  'artistName': artist,
  'collectionName': album,
};

void main() {
  test('takes the largest small H.264 square, as its lightest file', () {
    final sizes = parseCoverSizes(_list, Uri.parse('$_host/m.m3u8'));
    expect(sizes, hasLength(5));
    expect(pickCoverSize(sizes)!.url, '$_host/s486.m3u8');
    expect(pickCoverSize(sizes, most: 400)!.side, 360);
    // Without a small one, the smallest of the others; never a tall one.
    expect(pickCoverSize(sizes, most: 100)!.side, 360);
    expect(pickCoverSize(sizes.where((s) => !s.square).toList()), isNull);
    final large = [
      for (final s in sizes)
        if (s.side > 500) s,
    ];
    expect(pickCoverSize(large)!.url, '$_host/s960.m3u8');
    expect(rankCoverSizes(sizes).map((s) => s.side), [486, 486, 360, 960]);
  });

  test('reads a clip in one file and one in pieces', () {
    final base = Uri.parse('$_host/v.m3u8');
    final one = parseCoverParts(_one, base)!;
    expect(one.files.map((f) => '$f'), ['$_host/clip.mp4']);
    expect(one.bytes, 11897);
    expect(parseCoverParts(_pieces, base)!.files.map((f) => '$f'), [
      '$_host/init.mp4',
      '$_host/a.m4s',
      '$_host/b.m4s',
    ]);
    expect(parseCoverParts('#EXT-X-MAP:URI="init.mp4"', base), isNull);
    expect(parseCoverParts('#EXT-X-KEY:METHOD=AES-128\n$_one', base), isNull);
    expect(parseCoverParts('#EXTM3U\na.ts', base), isNull);
  });

  test('knows an album by its other names, and other recordings apart', () {
    List<int> ids(Track t, List<(String, String, String)> found) =>
        matchAlbums(t, [
          for (final (i, (title, artist, album)) in found.indexed)
            _found(i + 1, title, artist, album),
        ]);
    // Every copy of the very same album, before any other edition.
    expect(
      ids(
        _track(
          title: 'CHIHIRO',
          artist: 'Billie Eilish',
          album: 'HIT ME HARD AND SOFT',
        ),
        [
          ('CHIHIRO', 'Mulú & DUDA BEAT', 'MTG CHIHIRO - EP'),
          ('CHIHIRO', 'Billie Eilish', 'HIT ME HARD AND SOFT (Deluxe)'),
          ('CHIHIRO', 'Billie Eilish', 'HIT ME HARD AND SOFT'),
          ('CHIHIRO', 'Billie Eilish', 'Hit Me Hard and Soft'),
        ],
      ),
      [3, 4],
    );
    for (final (mine, theirs) in [
      ('Night Bus', 'Night Bus (Deluxe Edition)'),
      ('Night Bus', 'Night Bus - Deluxe'),
      ('Night Bus (Explicit)', 'Night Bus'),
      ('Night Bus (2011 Remaster)', 'Night Bus'),
      ('Night Bus - Remastered 2011', 'Night Bus'),
      ('Night Bus: 10th Anniversary Edition', 'Night Bus'),
      ('Night Bus & Day', 'Night Bus and Day'),
      ('Don’t Go', "Don't Go - EP"),
    ]) {
      expect(ids(_track(album: mine), [('Song', 'Ana', theirs)]), [
        1,
      ], reason: '$mine / $theirs');
    }
    for (final (mine, theirs) in [
      ('Night Bus', 'Club Night Bus'),
      ('Night Bus', "Night Bus (Ana's Version)"),
      ('Night Bus', 'Night Bus (Remixes)'),
      ('Night Bus', 'Live at the Night Bus'),
      ('Deluxe', 'Complete'),
    ]) {
      expect(
        ids(_track(album: mine), [('Song', 'Ana', theirs)]),
        isEmpty,
        reason: '$mine / $theirs',
      );
    }
    for (final title in [
      'Song (feat. Bo)', 'Song feat. Bo', 'Song [with Bo]', 'Song ft. Bo', //
      'Song (Official Video)',
      'Song (Remastered 2011)',
      'Song (feat. Bo) - Single',
    ]) {
      expect(
        ids(_track(title: title, album: ''), [('Song', 'Ana', 'Night Bus')]),
        [1],
        reason: title,
      );
    }
    for (final title in ['Song (Live)', 'Song (Remix)', 'Song Two']) {
      expect(
        ids(_track(title: title), [('Song', 'Ana', 'Night Bus (Deluxe)')]),
        isEmpty,
        reason: title,
      );
    }
    // Part of a name is not the name.
    expect(ids(_track(), [('Song', 'Mariana', 'Night Bus')]), isEmpty);
    expect(ids(_track(), [('Song', 'Bo & Ana', 'Night Bus')]), [1]);
    // Nothing to compare with: the first album only.
    expect(
      ids(_track(album: ''), [
        ('Song', 'Ana', 'Night Bus'),
        ('Song', 'Ana', 'The Hits'),
      ]),
      [1],
    );
  });

  test('only the same song on the same album counts', () {
    final results = [
      _found(1, 'Song', 'Someone Else', 'Night Bus'),
      _found(2, 'Song (Remix)', 'Ana', 'Remixes'),
      _found(3, 'Other', 'Ana', 'Night Bus'),
      _found(4, 'Song', 'Ana & Bo', 'Night Bus (Deluxe Edition)'),
    ];
    expect(matchAlbums(_track(), results), [3]);
    expect(matchAlbums(_track(album: 'Live 2020'), results), isEmpty);
    expect(matchAlbums(_track(title: 'Nothing'), results), [
      3,
    ], reason: 'the album is the same, whichever song it came with');
    expect(matchAlbums(_track(), [results.first, results[1], results.last]), [
      4,
    ]);
    expect(
      matchAlbums(_track(album: 'Song - Single'), [
        _found(9, 'Song', 'Ana', 'Song'),
      ]),
      [9],
    );
  });

  group('Finding', () {
    late Directory dir;
    late List<Uri> asked;
    Json? stored;
    var page = '', time = DateTime(2026, 12, 24), broken = false;
    var parts = _one, albums = [77], failing = '', gone = '';
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('breeze-covers-');
      asked = [];
      stored = null;
      broken = false;
      parts = _one;
      albums = [77];
      failing = gone = '';
      page = '<amp-ambient-video src="$_host/m.m3u8">';
    });
    tearDown(() => dir.delete(recursive: true));

    (int, Object) answer(RequestOptions o) {
      asked.add(o.uri);
      if (broken || (failing.isNotEmpty && '${o.uri}'.contains(failing))) {
        throw StateError('offline');
      }
      if (gone.isNotEmpty && '${o.uri}'.contains(gone)) {
        throw DioException(
          requestOptions: o,
          type: DioExceptionType.badResponse,
          response: Response<Object>(requestOptions: o, statusCode: 404),
        );
      }
      if (o.uri.host == 'itunes.apple.com') {
        return (
          200,
          jsonEncode({
            'results': [
              for (final id in albums) _found(id, 'Song', 'Ana', 'Night Bus'),
            ],
          }),
        );
      }
      if (o.uri.host == 'music.apple.com') return (200, page);
      if (o.uri.path.endsWith('m.m3u8')) return (200, _list);
      if (o.uri.path.endsWith('.m3u8')) {
        return (200, parts);
      }
      return (200, ResponseBody.fromString('a made-up clip', 200));
    }

    MovingCovers make() => MovingCovers(
      stub(answer),
      dir: Directory('${dir.path}/covers'),
      load: () async => stored,
      save: (j) async => stored = j,
      now: () => time,
    );

    test('once per album, then from this device', () async {
      final covers = make();
      final both = await Future.wait([
        covers.find(_track()),
        covers.find(_track()),
      ]);
      expect(both.first!.path, endsWith('77.mp4'));
      expect(both.first!.existsSync(), isTrue);
      expect(asked, hasLength(5));
      expect(asked.last.toString(), '$_host/clip.mp4');
      expect(await make().find(_track()), isNotNull);
      expect(asked, hasLength(5), reason: 'nothing new is asked');
    });

    test('a clip in pieces becomes one file', () async {
      parts = _pieces;
      final file = await make().find(_track());
      expect(await file!.readAsString(), 'a made-up clip' * 3);
      expect(asked.skip(4).map((u) => u.pathSegments.last), [
        'init.mp4',
        'a.m4s',
        'b.m4s',
      ]);
      expect(File('${file.path}.part').existsSync(), isFalse);
    });

    test('nothing too large, and nothing from elsewhere', () async {
      parts = _one.replaceAll('6000', '90000000');
      expect(await make().find(_track()), isNull);
      expect(asked.where((u) => u.path.endsWith('.mp4')), isEmpty);
      stored = null;
      parts = _one.replaceAll('clip.mp4', 'https://example.com/clip.mp4');
      expect(await make().find(_track()), isNull);
      expect(asked.where((u) => u.host == 'example.com'), isEmpty);
    });

    test('another copy of the album may have it', () async {
      albums = [76, 77];
      gone = '/album/76';
      final covers = make();
      expect(covers.kept(_track()), isNull);
      final file = await covers.find(_track());
      expect(file!.path, endsWith('77.mp4'));
      // From now on it is there at once.
      expect(covers.kept(_track())!.path, file.path);
      // Known already: only the clip is fetched again once it was cleared.
      await file.delete();
      expect(covers.kept(_track()), isNull);
      asked.clear();
      expect(await covers.find(_track()), isNotNull);
      expect(asked.where((u) => u.host == 'itunes.apple.com'), isEmpty);
    });

    test('a failure on the way is not remembered', () async {
      for (final at in ['/album/', 'm.m3u8', 's486', 'clip.mp4']) {
        failing = at;
        expect(await make().find(_track()), isNull, reason: at);
        expect(stored, isNull, reason: at);
      }
      failing = '';
      expect(await make().find(_track()), isNotNull);
    });

    test('what an older version did not find is looked for again', () async {
      stored = {
        'MPREb_abcdefgh': {'album': 0, 'at': time.millisecondsSinceEpoch},
      };
      expect(await make().find(_track()), isNotNull);
    });

    test('an album without one is remembered for a week', () async {
      page = '<html>';
      expect(await make().find(_track()), isNull);
      expect(await make().find(_track()), isNull);
      expect(asked, hasLength(2));
      time = time.add(const Duration(days: 8));
      expect(await make().find(_track()), isNull);
      expect(asked, hasLength(4));
    });

    test(
      'no connection is not remembered, radio and podcasts not asked',
      () async {
        broken = true;
        expect(await make().find(_track()), isNull);
        expect(stored, isNull);
        asked.clear();
        expect(
          await make().find(customStation('https://radio.example/live')),
          isNull,
        );
        expect(asked, isEmpty);
      },
    );
  });
}
