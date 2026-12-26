import 'dart:convert';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'support.dart';

void main() {
  test(
    'Capture matches profile-sync.js and unchanged state does not advance clocks',
    () {
      final state = Library.fromJson(object(legacy['state']));
      final captured = Profile.empty().capture(state, 'dev');
      expect(captured.document, legacy['captured']);
      expect(
        captured.capture(state, 'dev', previous: state).clock,
        captured.clock,
      );
      final removed = captured.capture(Library.empty(), 'dev', previous: state);
      expect(removed.document['records']['playlist/p/exists']['deleted'], true);
      expect(
        removed.document['records']['reaction/abcdefghijk']['deleted'],
        true,
      );
    },
  );
  test(
    'Local profile changes validate field types and preserve unrelated duplicates',
    () {
      final base = Library.fromJson(object(legacy['state']));
      final profile = Profile.empty().change('dev', {
        'setting/autoplay': true,
        'reaction/abcdefghijk': 'dislike',
      });
      final applied = profile.apply(base);
      expect(applied.playlists.single.tracks, hasLength(2));
      expect(applied.reaction('abcdefghijk'), Reaction.dislike);
      expect(
        () => profile.change('dev', {'reaction/x': 'hide'}),
        throwsFormatException,
      );
      expect(
        () => profile.change('dev', {'setting/volume': 1}),
        throwsFormatException,
      );
      final shared = Profile.empty().change('dev', {
        'playlist/a%2Fb/exists': true,
        'playlist/a%2Fb/name': 'Mix',
        'member/a%2Fb/abcdefghijk': true,
        'order/a%2Fb/abcdefghijk': 0,
      });
      expect(
        shared
            .apply(base)
            .playlists
            .firstWhere((p) => p.id == 'a/b')
            .tracks
            .single
            .id,
        'abcdefghijk',
      );
    },
  );
  test('Legacy cloud conversion and initial merge equal the JS reference', () {
    final local = Library.fromJson(object(legacy['state']));
    final left = cloudDocument(local, 1000);
    expect(left, legacy['left']);
    final merged = mergeCloud(left, object(legacy['right']), initial: true);
    expect(merged, legacy['merged']);
    final next = applyCloud(local, merged).toJson();
    expect(next['settings']['theme'], 'oled');
    expect(next['settings']['volume'], .5);
    expect(next['history'], isEmpty);
    expect(next['reactions'], isEmpty);
    expect(next['historyClearedAt'], 2000);
  });
  test(
    'Reactions, dismissals, playlist duplicates and local search round trip',
    () {
      final t = song(1), p = Playlist('id', 'Favorites', tracks: [t, t]);
      final state = Library.empty()
          .savePlaylist(p)
          .react(t, Reaction.like)
          .recordPlay(t);
      expect(state.playlists.single.tracks, hasLength(2));
      expect(state.search('artist 1').single.id, t.id);
      expect(state.reaction(t.id), Reaction.like);
      expect(state.react(t, Reaction.dislike).excluded(t.id), isTrue);
      expect(state.hide(t.id, 42).excluded(t.id), isTrue);
      expect(state.reaction(t.id), Reaction.like);
      final changed = state.react(t, null).removePlaylist('id');
      final doc = cloudDocument(
        changed,
        50,
        baseline: cloudDocument(state, 40),
      );
      expect(doc['playlists'][0]['deletedAt'], 50);
      expect(doc['reactions'][t.id]['deletedAt'], 50);
      expect(doc['history']['updatedAt'], 40);
    },
  );
  test(
    'Drift migrates a v1 profile and preserves local state across transactional import failure',
    () async {
      final sqlite = sqlite3.openInMemory();
      sqlite.execute(
        'CREATE TABLE profiles(name TEXT PRIMARY KEY,data TEXT NOT NULL)',
      );
      sqlite.execute('INSERT INTO profiles VALUES (?,?)', [
        'library',
        jsonEncode(legacy['state']),
      ]);
      sqlite.execute('PRAGMA user_version = 1');
      final db = BreezeDb(NativeDatabase.opened(sqlite));
      addTearDown(db.close);
      expect((await db.library()).playlists.single.tracks, hasLength(2));
      expect(sqlite.userVersion, 2);
      const search = SearchState(
        query: ' Água ',
        selection: 'q',
        scope: Scope.library,
        scroll: 1.25,
        rowOffsets: {'a': 3.0},
      );
      await db.saveSearch(search);
      await db.saveTiming('a', .5, 42);
      final backup = await db.exportBackup();
      await expectLater(
        db.importBackup({
          ...backup,
          'library': Library.empty().toJson(),
          'profileSync': {'version': 99},
        }),
        throwsFormatException,
      );
      expect(await db.exportBackup(), backup);
      await db.saveLibrary(Library.empty());
      await db.importBackup(backup);
      expect(await db.exportBackup(), backup);
      expect((await db.search()).toJson(), search.toJson());
      expect((await db.timing('a'))!['versionId'], 42);
      expect(backup.containsKey('session'), isFalse);
    },
  );
  test(
    'Offline files require completed length, missing files fall back and mark error',
    () async {
      final db = BreezeDb(NativeDatabase.memory());
      addTearDown(db.close);
      final files = Files(), t = song(0);
      final resolver = OfflineFirst(
        files,
        db,
        StreamResolver((id, token) async => [audio(id)]),
      );
      await db.saveDownload(Download(t, DownloadStatus.complete, bytes: 300));
      expect(
        (await resolver.resolve(t, Quality.high, CancelToken())).label,
        'Offline',
      );
      files.missing = true;
      expect(
        (await resolver.resolve(t, Quality.high, CancelToken())).bitrate,
        160,
      );
      expect((await db.download(t.id))!.status, DownloadStatus.error);
      expect(
        Download(t, DownloadStatus.downloading).restart().status,
        DownloadStatus.queued,
      );
    },
  );
  test('Profile clock ties, deletions and idempotence match JS', () {
    final a = Profile.fromJson(object(legacy['p'])),
        b = Profile.fromJson(object(legacy['q']));
    final merged = a.merge(b);
    expect(merged.document, legacy['profile']);
    expect(b.merge(a).document, merged.document);
    expect(merged.merge(a).revision, merged.revision);
    expect(
      () => a.change('bad actor', {'reaction/x': 'like'}),
      throwsFormatException,
    );
    expect(
      () => a.change('dev', {'track/__proto__': true}),
      throwsFormatException,
    );
  });
  test(
    'RSS identities, resume clamp, completion and legacy profile import',
    () async {
      final feed = parseFeed(legacy['url'] as String, rss);
      expect(feed.metadata['id'], legacy['feed']);
      final t = feed.episodes.single;
      expect(t.id, legacy['episode']);
      expect(t.duration, 80);
      final p = Profile.empty().progress(t, 'phone', 85, 80, 100);
      expect(p.resume(t.id).inSeconds, 80);
      final done = p.progress(t, 'phone', 80, 80, 200, completed: true);
      expect(done.resume(t.id), Duration.zero);
      expect(done.document['records']['resume/${t.id}']['deleted'], true);
      final db = BreezeDb(NativeDatabase.memory());
      addTearDown(db.close);
      await db.importBackup(done.toJson());
      expect((await db.library()).toJson()['completedEpisodes'][t.id], 200);
      expect((await db.profile()).document, done.document);
      final merged = mergeCloud(
        cloudDocument(p.apply(Library.empty()), 100),
        cloudDocument(done.apply(Library.empty()), 200),
      );
      expect(merged['resume'][t.id]['deletedAt'], 200);
    },
  );
  test('Atom rejects unsupported enclosures and unsafe feed input', () {
    const url = 'https://radio.example/show.xml';
    final feed = parseFeed(
      url,
      '<feed><entry><link rel="enclosure" href="https://radio.example/a.ogg"/></entry></feed>',
    );
    expect(feed.episodes.single.source, 'podcast');
    expect(() => parseFeed(url, '<!DOCTYPE xml>$rss'), throwsFormatException);
    expect(
      () => parseFeed('https://127.0.0.1/file', rss),
      throwsFormatException,
    );
    expect(
      () => parseFeed(url, rss.replaceAll('.mp3', '.exe')),
      throwsFormatException,
    );
  });
  test('LRC time tags, lead, delay and jump mirror JS', () {
    final lyrics = Lyrics(legacy['lrc'] as String, delay: .5);
    expect([
      for (final l in lyrics.lines) {'time': l.ms / 1000, 'text': l.text},
    ], legacy['lines']);
    expect(lyrics.active(const Duration(milliseconds: 1749)), -1);
    expect(lyrics.active(const Duration(milliseconds: 1750)), 0);
    expect(lyrics.seekTo(0).inMilliseconds, 2000);
    expect(Lyrics('', delay: -40).delayMs, -30000);
  });
  test(
    'LRCLIB falls back to plain text when the sync runs past the track',
    () async {
      final client = LyricsClient(
        stub(
          (r) => r.uri.path.endsWith('/get')
              ? (200, {'syncedLyrics': '[03:06] Late', 'duration': 180})
              : (200, []),
        ),
      );
      final result = await client.lookup(song(0));
      expect(result.lines, isEmpty);
      expect(result.plain.trim(), 'Late');
    },
  );
  test(
    'WEB_REMIX search, continuation, music evidence and radio seed exclusion',
    () async {
      final requests = <RequestOptions>[];
      final catalog = Catalog(
        stub((o) {
          requests.add(o);
          final renderer = {
            'title': {
              'runs': [
                {'text': 'Title'},
              ],
            },
            'navigationEndpoint': {
              'watchEndpoint': {
                'videoId': 'abcdefghijk',
                'musicVideoType': 'MUSIC_VIDEO_TYPE_ATV',
              },
            },
            'shortBylineText': {
              'runs': [
                {'text': 'Artist'},
              ],
            },
            'lengthText': {'simpleText': '3:05'},
          };
          return (
            200,
            {
              'musicResponsiveListItemRenderer': renderer,
              'playlistPanelVideoRenderer': renderer,
              'continuationCommand': {'token': 'a+b'},
            },
          );
        }),
        'fixture',
        region: 'br',
      );
      final page = await catalog.search('artist');
      final t = page.tracks.single;
      expect(t.officialAudio, isTrue);
      expect(t.duration, 185);
      expect(requests.first.data['context']['client']['gl'], 'BR');
      expect(requests.first.data['params'], filters['songs']);
      await catalog.search('artist', continuation: page.continuation);
      expect(requests.last.uri.queryParameters['ctoken'], 'a+b');
      expect(requests.last.data['query'], isNull);
      expect(await catalog.radio(t), isEmpty);
      expect(requests.last.data['playlistId'], 'RDAMVMabcdefghijk');
    },
  );
  test('A music video gets the radio of its song, and a play count is no artist', () async {
    Json row(String id, String title, String by, String type) => {
      'title': {'runs': [{'text': title}]},
      'navigationEndpoint': {
        'watchEndpoint': {'videoId': id, 'musicVideoType': type},
      },
      'shortBylineText': {'runs': [{'text': by}]},
    };
    const video = 'MUSIC_VIDEO_TYPE_OMV', audio = 'MUSIC_VIDEO_TYPE_ATV';
    final asked = <String>[];
    final catalog = Catalog(
      stub((o) {
        final body = o.data as Map;
        if (o.uri.path.endsWith('/search')) {
          asked.add('${body['query']}');
          return (200, {
            'x': [
              for (final r in [
                row('coversong01', 'Song', 'Somebody Else', audio),
                row('remixsong01', 'Song Two', 'Singer', audio),
                row('audiosong01', 'Song (Remastered)', 'Singer', audio),
              ])
                {'musicResponsiveListItemRenderer': r},
            ],
          });
        }
        asked.add('${body['videoId']}');
        return (200, {
          'x': [
            for (final r in body['videoId'] == 'audiosong01'
                ? [
                    row('videosong01', 'Song', 'Singer', audio),
                    row('nextsong001', 'Next', 'Singer', audio),
                  ]
                : [row('othervideo1', 'Other', 'Singer', video)])
              {'playlistPanelVideoRenderer': r},
          ],
        });
      }),
      'fixture',
    );
    final seed = Track.fromJson({
      'id': 'videosong01',
      'title': 'Song (Official Video)',
      'artist': 'Singer',
    });
    expect((await catalog.radio(seed)).map((t) => t.id), ['nextsong001']);
    expect(asked, ['videosong01', 'song Singer', 'audiosong01']);

    final counted = parseCatalog({
      'musicResponsiveListItemRenderer': row('videosong01', 'Song', '101m\u00a0plays', video),
    }, 'browse').tracks.single;
    expect(counted.artist, 'YouTube Music');
    expect(counted.catalog!['artists'], isEmpty);
  });
  test('A video that a fan put up gets the radio of the song it names', () async {
    Json row(String id, String title, String by) => {
      'title': {'runs': [{'text': title}]},
      'navigationEndpoint': {
        'watchEndpoint': {
          'videoId': id,
          'musicVideoType': 'MUSIC_VIDEO_TYPE_ATV',
        },
      },
      'shortBylineText': {'runs': [{'text': by}]},
    };
    final asked = <String>[];
    final catalog = Catalog(
      stub((o) {
        final body = o.data as Map, search = o.uri.path.endsWith('/search');
        asked.add('${body[search ? 'query' : 'videoId']}');
        return (200, {
          'x': [
            if (search) ...[
              for (final r in [
                row('cumbiasong1', 'Space Show (Cumbia)', 'Someone'),
                if (body['query'] == 'power song')
                  row('themesong01', 'Power Song (From "Space Show")', 'Singer'),
              ])
                {'musicResponsiveListItemRenderer': r},
            ] else if (body['videoId'] == 'themesong01')
              {'playlistPanelVideoRenderer': row('nextsong001', 'Next', 'Singer')},
          ],
        });
      }),
      'fixture',
    );
    final seed = Track.fromJson({
      'id': 'fanvideo001',
      'title': 'Space Show - Abertura em Português - Power Song (HD)',
      'artist': 'A Fan',
    });
    expect((await catalog.radio(seed)).map((t) => t.id), ['nextsong001']);
    expect(asked, containsAll(['space show', 'power song']));
    expect(asked.last, 'themesong01');
  });
  test(
    'Quality caps, HTTPS audio-only filtering, expiration and forced refresh',
    () async {
      int now = 0, calls = 0;
      final resolver = StreamResolver((id, token) async {
        calls++;
        return [
          audio(id, 192),
          audio(id, 96),
          audio(id, 0),
          {...audio(id, 160), 'url': 'https://audio.example/a?expire=130'},
          {...audio(id, 64), 'mimeType': 'video/mp4'},
          {...audio(id, 60), 'url': 'http://audio.example/b'},
        ];
      }, now: () => now);
      Future<AudioSource> resolve(Quality q, {bool force = false}) =>
          resolver.resolve(song(1), q, CancelToken(), refresh: force);
      expect((await resolve(Quality.high)).label, 'High · 160 kbps');
      await resolve(Quality.high);
      expect(calls, 1);
      now = 10001;
      await resolve(Quality.high);
      await resolve(Quality.high, force: true);
      expect(calls, 3);
      expect((await resolve(Quality.low)).fallback, isTrue);
      expect((await resolve(Quality.low)).bitrate, 96);
      expect((await resolve(Quality.ultra)).bitrate, 192);
    },
  );
  test('EQ banks and ISO gain limits', () {
    expect(presets, hasLength(19));
    expect(autoEq, hasLength(54));
    expect(presetBands('autoeq:apple-airpods-pro-2'), [
      2,
      1,
      -1,
      -2,
      0,
      1,
      2,
      1,
      -1,
      1,
    ]);
    expect(gains(List.filled(10, -18)), everyElement(-12));
    expect(() => gains([0]), throwsArgumentError);
  });
  test('a video cover is its sharp still, without black bars', () {
    for (final url in [
      'https://i.ytimg.com/vi/BQ0mxQXmLsk/hqdefault.jpg',
      'https://i.ytimg.com/vi/BQ0mxQXmLsk/sddefault.jpg?sqp=-oay&rs=AM',
      'https://i.ytimg.com/vi_webp/BQ0mxQXmLsk/default.webp',
    ]) {
      expect(
        videoStill(url, small: false),
        'https://i.ytimg.com/vi/BQ0mxQXmLsk/hq720.jpg',
      );
      expect(
        videoStill(url, small: true),
        'https://i.ytimg.com/vi/BQ0mxQXmLsk/mqdefault.jpg',
      );
    }
    expect(
      videoStill('https://lh3.googleusercontent.com/abc=w60-h60', small: false),
      isNull,
    );
  });

  test('largeArt upgrades small Google and YouTube thumbnails', () {
    expect(
      largeArt('https://lh3.googleusercontent.com/abc=w60-h60-l90-rj'),
      'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
    );
    expect(
      largeArt('https://yt3.ggpht.com/abc=s60-c-k-c0x00ffffff-no-rj'),
      'https://yt3.ggpht.com/abc=s544-c-k-c0x00ffffff-no-rj',
    );
    expect(
      largeArt('https://i.ytimg.com/vi/ZB0amc1TZ3Y/mqdefault.jpg'),
      'https://i.ytimg.com/vi/ZB0amc1TZ3Y/hqdefault.jpg',
    );
  });
}

class Files implements OfflineFiles {
  bool missing = false;
  @override
  Future<Uri?> complete(String trackId, int bytes) async =>
      missing || bytes != 300 ? null : Uri.file('/audio');
  @override
  Future<void> remove(String trackId) async {}
}
