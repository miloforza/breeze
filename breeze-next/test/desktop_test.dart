import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha1;
import 'package:breeze_next/src/search.dart' show searchRefused;
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:breeze_next/ui/i18n/i18n.dart' as i18n;
import 'package:breeze_next/ui/screens/settings_screen.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:riverpod/riverpod.dart';
import 'support.dart';

Json _fixture(String name) =>
    decodeObject(File('test/fixtures/$name.json').readAsStringSync());

/// InnerTube + LRCLIB stand-in serving captured YouTube Music responses.
Dio _youtubeMusic({List<String>? log}) => stub((o) {
  final path = o.uri.path;
  log?.add(path);
  if (o.uri.host == 'lrclib.net') {
    return (
      200,
      [
        {
          'id': 7,
          'trackName': 'How You Remind Me',
          'artistName': 'Nickelback',
          'duration': 224,
          'syncedLyrics': '[00:01.00]Never made it as a wise man\n[00:05.00]Line two',
          'plainLyrics': 'Never made it as a wise man\nLine two',
        },
      ],
    );
  }
  final data = o.data is Map ? o.data as Map : const {};
  if (path.endsWith('/search')) {
    final params = data['params'];
    // An unfiltered search holds some of everything.
    if (params == null) {
      return (
        200,
        <String, Object?>{
          for (final name in ['songs', 'artists', 'albums'])
            name: _fixture('search_$name'),
        },
      );
    }
    final name = filters.entries
        .firstWhere((e) => e.value == params, orElse: () => filters.entries.first)
        .key;
    return (200, _fixture('search_$name'));
  }
  if (path.endsWith('/browse')) {
    final id = '${data['browseId'] ?? ''}';
    if (id.startsWith('MPRE')) return (200, _fixture('album_browse'));
    if (id.startsWith('UC')) return (200, _fixture('artist_browse'));
    return (200, <String, Object?>{});
  }
  if (path.endsWith('/next')) return (200, <String, Object?>{});
  return (404, <String, Object?>{});
});

/// Answers searches with Google's 403 while [refuse] says so.
Dio _refusing(Dio dio, List<String>? log, bool Function() refuse) =>
    dio..interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, handler) {
          if (!o.uri.path.endsWith('/search') || !refuse()) {
            return handler.next(o);
          }
          log?.add(o.uri.path);
          handler.reject(
            DioException.badResponse(
              statusCode: 403,
              requestOptions: o,
              response: Response(requestOptions: o, statusCode: 403),
            ),
          );
        },
      ),
    );

Future<DesktopBreeze> _boot(
  Directory dir,
  Engine engine, {
  List<String>? log,
  bool Function()? refuse,
  Dio? http,
  String cloud = breezeCloudEndpoint,
}) =>
    DesktopBreeze.boot(
      dataDir: dir,
      engine: engine,
      executor: NativeDatabase(File('${dir.path}/breeze.db')),
      http: http ?? _refusing(_youtubeMusic(log: log), log, refuse ?? () => false),
      cloudEndpoint: cloud,
      extract: (id, token) async => [audio(id)],
      mediaControls: false,
    );

Future<void> _until(bool Function() ok, String what) async {
  for (var i = 0; i < 200 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue, reason: what);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Album / Artist pages', () {
    test('album browse parses title, artist link, numbered tracks', () async {
      final catalog = Catalog(_youtubeMusic(), '1.20261201.01.00');
      final album = await catalog.album('MPREb_iWdtzQKst5b');
      expect(album.title, isNotEmpty);
      expect(album.artist, isNotEmpty);
      expect(album.artistId, startsWith('UC'));
      expect(album.tracks.length, greaterThanOrEqualTo(10));
      expect(album.tracks.every((t) => t.id.length == 11), isTrue);
      // Its songs lead to the artist too, though their rows do not name one.
      expect(
        album.tracks.expand(artistLinks).map((a) => a.id),
        contains(album.artistId),
      );
      expect(album.tracks.every((t) => artistLinks(t).isNotEmpty), isTrue);
      expect(album.thumbnail, startsWith('https://'));
    });

    test('artist browse parses name, top songs and shelves', () async {
      final catalog = Catalog(_youtubeMusic(), '1.20261201.01.00');
      final artist = await catalog.artist('UCzVb0SIXp9q9PeKCcFjsBtA');
      expect(artist.name, isNotEmpty);
      expect(artist.topSongs, isNotEmpty);
      expect(artist.sections, isNotEmpty);
      expect(
        artist.sections.expand((s) => s.entities).any((e) => e.kind == EntityKind.album),
        isTrue,
      );
    });
  });

  group('DesktopBreeze controller wiring (persisted Drift profile)', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('breeze-desktop-test-');
    });
    tearDown(() async {
      i18n.setLanguage('en');
      await dir.delete(recursive: true);
    });

    test('catalog search fills tracks + album/artist entities; '
        'openEntity → detail → closeDetail round trip', () async {
      final app = await _boot(dir, Engine());
      final ui = app.ui;
      ui.setRoute(BreezeRoute.search);
      ui.updateSearch(query: 'Nickelback', scope: Scope.catalog);
      await _until(
        () => ui.filteredSearchResults().length >= 10 && ui.searchEntities.length >= 4,
        'search results',
      );
      final album = ui.searchEntities.firstWhere((e) => e.kind == EntityKind.album);
      final artist = ui.searchEntities.firstWhere((e) => e.kind == EntityKind.artist);

      ui.openEntity(album);
      expect(ui.route, BreezeRoute.detail);
      expect(ui.detail!.loading, isTrue);
      await _until(() => ui.detail?.page is AlbumPage, 'album page');
      ui.openEntity(artist);
      await _until(() => ui.detail?.page is ArtistPage, 'artist page');
      expect(ui.detailDepth, 2);
      ui.closeDetail();
      expect(ui.detail?.page, isA<AlbumPage>());
      ui.closeDetail();
      expect(ui.route, BreezeRoute.search);
      expect(ui.searchState.query, 'Nickelback');
      await app.dispose();
    });

    test('a followed artist is on the radar, also after a restart', () async {
      const artist = CatalogEntity(
        'UCzVb0SIXp9q9PeKCcFjsBtA',
        'Nickelback',
        kind: EntityKind.artist,
      );
      var app = await _boot(dir, Engine());
      app.ui.openEntity(artist);
      await _until(() => app.ui.detail?.page is ArtistPage, 'artist page');
      app.ui.toggleFollow(artist.id, artist.title);
      await _until(() => !app.ui.releasesLoading, 'the radar');
      expect(object((await app.db.state('releases'))?['by']).keys, [artist.id]);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await app.dispose();

      app = await _boot(dir, Engine());
      expect(app.ui.library.followedArtists.single.name, 'Nickelback');
      // Blocked wins over followed.
      app.ui.setBlocks(BlockList(artists: [(id: artist.id, name: artist.title)]));
      await app.ui.refreshReleases();
      expect(app.ui.releases, isEmpty);
      app.ui.setBlocks(BlockList());
      app.ui.toggleFollow(artist.id, artist.title);
      expect(app.ui.library.followedArtists, isEmpty);
      await _until(() => !app.ui.releasesLoading, 'the radar');
      await app.dispose();
    });

    test('searches are remembered, and stop while YouTube refuses them', () async {
      final log = <String>[];
      var refuse = false;
      final app = await _boot(dir, Engine(), log: log, refuse: () => refuse);
      final ui = app.ui;
      int asked() => log.where((p) => p.endsWith('/search')).length;
      ui.updateSearch(query: 'Nickelback', scope: Scope.catalog);
      await _until(() => ui.filteredSearchResults().isNotEmpty, 'results');
      final once = asked();
      expect(once, 3, reason: 'songs, the overview and videos');
      refuse = true;
      ui.updateSearch(query: 'Nickelbac');
      await _until(() => ui.searchError != null, 'refused');
      expect(ui.searchError, searchRefused);
      final refused = asked();
      expect(refused, greaterThan(once));
      // Typing on sends nothing more.
      ui.updateSearch(query: 'Nickelba');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(ui.searchError, searchRefused);
      expect(asked(), refused);
      // What was found before is still there.
      ui.updateSearch(query: 'Nickelback');
      expect(ui.filteredSearchResults(), isNotEmpty);
      expect(ui.searchError, isNull);
      expect(asked(), refused);
      // The listener's own "try again" asks once more.
      ui.updateSearch(query: 'Nickelba');
      refuse = false;
      ui.updateSearch(query: 'Nickelba');
      await _until(() => ui.filteredSearchResults().isNotEmpty, 'works again');
      await app.dispose();
    });

    test('lyrics of another edition are dropped once the length is known', () async {
      final engine = Engine();
      final app = await _boot(dir, engine);
      final ui = app.ui;
      ui.updateSearch(query: 'Nickelback', scope: Scope.catalog);
      await _until(() => ui.filteredSearchResults().isNotEmpty, 'results');
      await ui.playTrack(ui.filteredSearchResults().first);
      await _until(() => ui.lyrics?.lines.isNotEmpty ?? false, 'timed lyrics');
      // The recording turns out to be a long video: the album timing is off.
      engine.signals.add(AudioEvent(engine.generation, Signal.duration, const Duration(seconds: 300)));
      await _until(() => ui.lyrics != null && ui.lyrics!.lines.isEmpty, 'untimed');
      expect(ui.lyrics!.plain, contains('Never made it'));
      await app.dispose();
    });

    test('library, settings, queue position and lyrics delay persist across restart', () async {
      final engine = Engine();
      var app = await _boot(dir, engine);
      var ui = app.ui;
      ui.updateSearch(query: 'Nickelback', scope: Scope.catalog);
      await _until(() => ui.filteredSearchResults().isNotEmpty, 'results');
      final results = ui.filteredSearchResults();
      final song = results.first;
      await ui.playTrack(song, contextTracks: results.take(5).toList());
      engine.signals.add(AudioEvent(engine.generation, Signal.position, const Duration(seconds: 42)));
      await _until(() => ui.lyrics != null, 'automatic LRCLIB lookup');
      expect(ui.lyrics!.lines.first.text, 'Never made it as a wise man');

      ui.toggleLike(song);
      ui.setCrossfade(6);
      ui.setThemeMode(BreezeThemeMode.oled);
      ui.setQuality(Quality.ultra);
      ui.setBassBoost(6);
      ui.setSpatialMode(SpatialMode.immersive);
      ui.selectAutoEq('logitech-g522');
      ui.setProfileName('Sam');
      ui.adjustLyricsDelay(0.5);
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      await app.dispose();

      app = await _boot(dir, Engine());
      ui = app.ui;
      expect(ui.reactionFor(song.id), Reaction.like);
      expect(ui.crossfadeSeconds, 6);
      expect(ui.themeMode, BreezeThemeMode.oled);
      expect(ui.quality, Quality.ultra);
      expect(ui.bassBoost, 6);
      expect(ui.spatialMode, SpatialMode.immersive);
      expect(ui.autoEqProfileId, 'logitech-g522');
      expect(ui.displayProfileName, 'Sam');
      expect(rows(ui.library.toJson()['history']).first['id'], song.id);
      expect(ui.timeline.current!.track.id, song.id);
      expect(ui.timeline.upcoming.length, 4);
      expect((await app.db.timing(song.id))?['delay'], 0.5);
      // Resume: the restored track starts where it was left.
      expect(ui.startPositionFor!(song), const Duration(seconds: 42));
      await app.dispose();
    });

    test('AutoPlay refill asks Catalog.radio when the queue runs low', () async {
      final log = <String>[];
      final app = await _boot(dir, Engine(), log: log);
      final song = Track.fromJson({
        'id': '9bZkp7q19f0',
        'title': 'How You Remind Me',
        'artist': 'Nickelback',
        'duration': 224,
        'source': 'youtube',
        'kind': 'music',
      });
      await app.ui.playTrack(song);
      await _until(() => log.any((p) => p.endsWith('/next')), 'radio request');
      await app.dispose();
    });

    test('AutoPlay keeps a reopened queue going and tries again if it found nothing', () async {
      final songs = [
        for (var i = 0; i < 3; i++)
          Track.fromJson({
            'id': 'autoplay-0$i',
            'title': 'Song $i',
            'artist': 'Artist $i',
            'duration': 224,
            'source': 'youtube',
            'kind': 'music',
          }),
      ];
      var app = await _boot(dir, Engine());
      await app.ui.playTrack(songs.first, contextTracks: songs);
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      await app.dispose();

      final log = <String>[];
      int asked() => log.where((p) => p.endsWith('/next')).length;
      final engine = Engine();
      app = await _boot(dir, engine, log: log);
      expect(app.ui.timeline.upcoming, hasLength(2));
      await app.ui.togglePlayPause();
      await _until(() => engine.log.any((l) => l.startsWith('open')), 'opened');
      void sound(int s) => engine.signals.add(
        AudioEvent(engine.generation, Signal.position, Duration(seconds: s)),
      );
      sound(1);
      await _until(() => asked() == 1, 'radio request after reopening');
      sound(2);
      sound(3);
      await app.ui.nextTrack();
      await _until(() => asked() == 2, 'another try with the next song');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(asked(), 2, reason: 'one try per song');
      await app.dispose();
    });

    test('Together guest relays controls instead of acting locally', () async {
      final app = await _boot(dir, Engine());
      final relayed = <String>[];
      app.ui.onRemoteCommand = (c, p) async {
        relayed.add(c);
        return true;
      };
      final song = song0();
      await app.ui.playTrack(song);
      await app.ui.nextTrack();
      await app.ui.seekTo(const Duration(seconds: 30));
      expect(relayed, ['play', 'next', 'seek']);
      expect(app.player.state.track, isNull);
      await app.dispose();
    });
  });

  group('Together and the queue', () {
    late Directory dir;
    late HttpServer server;
    late DesktopBreeze app;
    late BreezeUiController ui;
    final sockets = <WebSocket>[], received = <Json>[], created = <Json>[];
    var rev = 0, refuse = false;

    Track pick(String id) => Track.fromJson({
      'id': id,
      'title': id,
      'artist': 'Artist',
      'duration': 200,
      'source': 'youtube',
      'kind': 'music',
    });
    List<String> history() => [
      for (final t in rows(ui.library.toJson()['history'])) '${t['id']}',
    ];
    List<String> queue() => [for (final e in ui.timeline.entries) e.track.id];
    Future<List<String>> saved() async {
      await app.flush();
      return [
        for (final e in rows((await app.db.state('queue'))?['entries']))
          '${e['id'] ?? object(e['track'])['id']}',
      ];
    }

    void welcome({
      required bool host,
      Json? playback,
      Json more = const {},
    }) => sockets.last.add(
      jsonEncode({
        'type': 'welcome',
        'protocol': 2,
        'state': {
          'code': 'ABC234',
          'rev': ++rev,
          'hostId': host ? app.cloud.deviceId : 'tv',
          'guestsCanControl': true,
          'participants': [
            {'id': app.cloud.deviceId, 'displayName': 'Host', 'isHost': host},
            {'id': '${app.cloud.deviceId}-guest', 'displayName': 'Guest'},
          ],
          'playback': ?playback,
          ...more,
        },
      }),
    );

    setUp(() async {
      sockets.clear();
      received.clear();
      created.clear();
      refuse = false;
      dir = await Directory.systemTemp.createTemp('breeze-desktop-test-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final s = await WebSocketTransformer.upgrade(r);
        sockets.add(s);
        s.listen((m) => received.add(decodeObject(m as String)));
      });
      app = await _boot(
        dir,
        Engine(),
        cloud: 'http://127.0.0.1:${server.port}',
        http: stub((o) {
          if (!o.uri.path.contains('/together/rooms')) {
            return (404, <String, Object?>{});
          }
          if (o.method == 'POST') {
            final body = o.data is String
                ? decodeObject(o.data as String)
                : o.data as Json;
            created.add(body);
            if (refuse && body.containsKey('fresh')) {
              return (400, <String, Object?>{'error': 'Unknown field'});
            }
          }
          return (200, <String, Object?>{'code': 'ABC234'});
        }),
      );
      ui = app.ui;
      await ui.playTrack(
        pick('mineSong--0'),
        contextTracks: [for (var i = 0; i < 3; i++) pick('mineSong--$i')],
      );
      await _until(() => app.player.state.phase == Phase.playing, 'playing');
      await app.player.seek(const Duration(seconds: 42));
    });
    tearDown(() async {
      await app.dispose();
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    Future<void> hosting() async {
      ui.startTogetherSession();
      await _until(() => sockets.isNotEmpty, 'connected');
      welcome(host: true);
      await _until(() => received.any((m) => m['type'] == 'sync'), 'sync');
    }

    test('a host can keep what is playing', () async {
      await hosting();
      final sent = object(received.firstWhere((m) => m['type'] == 'sync')['playback']);
      expect(rows(sent['queue']), hasLength(3));
      expect(app.player.state.track!.id, 'mineSong--0');
      await ui.playTrack(pick('shareSong-1'));
      expect(history(), contains('shareSong-1'));
    });

    test('a fresh start is empty and teaches nothing', () async {
      ui.setTogetherFresh(true);
      await hosting();
      final sent = object(received.firstWhere((m) => m['type'] == 'sync')['playback']);
      expect(sent['track'], isNull);
      expect(rows(sent['queue']), isEmpty);
      expect(queue(), isEmpty);
      expect(ui.currentTrack, isNull);
      expect(await saved(), ['mineSong--0', 'mineSong--1', 'mineSong--2']);

      await ui.playTrack(pick('theirSong-1'));
      await _until(() => app.player.state.phase == Phase.playing, 'a pick plays');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(history(), ['mineSong--0']);
      expect(rows(ui.library.toJson()['history']).map((e) => e['id']), isNot(contains('theirSong-1')));
      ui.toggleLike(pick('theirSong-1'));
      expect(ui.reactionFor('theirSong-1'), Reaction.like);

      // Closed right now, the own queue is still the saved one.
      expect(await saved(), ['mineSong--0', 'mineSong--1', 'mineSong--2']);

      // Over: the own queue is back where it stopped, and songs count again.
      ui.leaveTogetherSession();
      await _until(() => app.together == null, 'left');
      expect(queue(), ['mineSong--0', 'mineSong--1', 'mineSong--2']);
      expect(ui.startPositionFor!(pick('mineSong--0')), const Duration(seconds: 42));
      await ui.playTrack(pick('laterSong-1'));
      await _until(() => history().contains('laterSong-1'), 'learning again');
      expect(history(), isNot(contains('theirSong-1')));
    });

    test('a fresh room nobody used gives the queue back', () async {
      ui.setTogetherFresh(true);
      await hosting();
      ui.leaveTogetherSession();
      await _until(() => queue().length == 3, 'own queue');
      expect(app.player.state.track, isNull);
      expect(ui.currentTrack!.id, 'mineSong--0');
      expect(ui.startPositionFor!(pick('mineSong--0')), const Duration(seconds: 42));
    });

    test('a host says that the room is fresh, and only then', () async {
      await hosting();
      expect(created.single.containsKey('fresh'), isFalse);
      ui.leaveTogetherSession();
      await _until(() => app.together == null, 'left');
      created.clear();
      sockets.clear();
      received.clear();
      ui.setTogetherFresh(true);
      await hosting();
      expect(created.single['fresh'], isTrue);
    });

    test('a server that refuses the word still opens the room', () async {
      refuse = true;
      ui.setTogetherFresh(true);
      await hosting();
      expect(created.map((c) => c.containsKey('fresh')), [true, false]);
    });

    for (final fresh in [true, false]) {
      test('a guest ${fresh ? 'learns nothing from a fresh' : 'learns from an ordinary'} room', () async {
        ui.joinTogetherSession('ABC234');
        await _until(() => sockets.isNotEmpty, 'connected');
        final theirs = {...pick('theirSong-1').toJson(), 'queueId': 'room-1'};
        welcome(
          host: false,
          more: fresh ? {'fresh': true} : const {},
          playback: {
            'track': theirs,
            'queue': [theirs],
            'queueIndex': 0,
            'playing': true,
            'positionSec': 0,
          },
        );
        await _until(() => app.player.state.track?.id == 'theirSong-1', 'plays');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(history().contains('theirSong-1'), !fresh);
        ui.toggleLike(pick('theirSong-1'));
        expect(ui.reactionFor('theirSong-1'), Reaction.like);
        ui.leaveTogetherSession();
        await _until(() => queue().length == 3, 'own queue');
        await ui.playTrack(pick('laterSong-1'));
        await _until(() => history().contains('laterSong-1'), 'learning again');
      });
    }

    test('a host takes what guests change in the queue', () async {
      await hosting();
      List<String> order() => [
        for (final e in ui.timeline.upcoming) e.track.id,
      ];
      final shared = [for (final e in ui.timeline.entries) e.toJson()];
      final theirs = {
        ...pick('guestSong-1').toJson(),
        'queueId': 'room-9',
        'queueOrigin': 'manual',
        'addedBy': 'Ana',
        'addedById': 'ana',
      };
      void send(Json m) => sockets.last.add(jsonEncode(m));
      send({
        'type': 'delta',
        'base': rev,
        'rev': ++rev,
        'changes': {
          'queueEdit': {
            'at': 3,
            'remove': <String>[],
            'items': [theirs],
            'beforeId': null,
          },
        },
        'activity': {
          'kind': 'queue_added',
          'actorId': 'ana',
          'actorName': 'Ana',
          'trackTitle': 'guestSong-1',
        },
      });
      send({
        'type': 'command',
        'command': 'queueSync',
        'payload': {
          'op': 'enqueue',
          'tracks': [theirs],
        },
      });
      await _until(() => order().contains('guestSong-1'), 'added');
      final added = ui.timeline.entries.last;
      expect((added.queueId, added.addedBy), ('room-9', 'Ana'));
      expect(ui.toast, 'Ana added guestSong-1.');

      // The guest drags it to the front.
      send({
        'type': 'delta',
        'base': rev,
        'rev': ++rev,
        'changes': {
          'queueEdit': {
            'at': 1,
            'remove': [shared[1]['queueId'], shared[2]['queueId'], 'room-9'],
            'items': [theirs, shared[1], shared[2]],
            'beforeId': null,
          },
        },
      });
      send({
        'type': 'command',
        'command': 'queueSync',
        'payload': {
          'op': 'move',
          'queueId': 'room-9',
          'beforeId': shared[1]['queueId'],
        },
      });
      await _until(() => order().first == 'guestSong-1', 'moved');

      // The host moves it back: only the order changed, and guests hear of it.
      received.clear();
      ui.moveInQueue('room-9');
      await _until(
        () => received.any((m) => m['queueEdit'] != null),
        'the new order is sent',
      );
      expect(order(), ['mineSong--1', 'mineSong--2', 'guestSong-1']);
      // A song of the host carries the host's name.
      ui.addToQueue(pick('mineSong--7'));
      expect(ui.timeline.entries.last.addedBy, 'Host');
    });

    test('a host sends reactions and removes a guest', () async {
      await hosting();
      final seen = <String>[];
      ui.roomReaction.addListener(() {
        if (ui.roomReaction.value case final r?) seen.add('${r.emoji} ${r.name}');
      });
      ui.onReact!('🔥');
      ui.onReact!('🔥');
      await _until(() => received.any((m) => m['type'] == 'react'), 'sent');
      sockets.last.add(
        jsonEncode({
          'type': 'reaction',
          'reaction': {'emoji': '👏', 'actorId': 'ana', 'actorName': 'Ana'},
        }),
      );
      // The room sends everyone their own back.
      sockets.last.add(
        jsonEncode({
          'type': 'reaction',
          'reaction': {
            'emoji': '🔥',
            'actorId': app.cloud.deviceId,
            'actorName': 'Host',
          },
        }),
      );
      sockets.last.add(
        jsonEncode({
          'type': 'reaction',
          'reaction': {'emoji': 'spam', 'actorId': 'ana', 'actorName': 'Ana'},
        }),
      );
      await _until(() => seen.length > 1, 'theirs');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(seen, ['🔥 Host', '👏 Ana']);
      expect(received.where((m) => m['type'] == 'react'), hasLength(1));

      final [me, guest] = ui.togetherMembers;
      expect(ui.canRemoveMember(me), isFalse);
      ui.removeMember(guest);
      await _until(() => received.any((m) => m['type'] == 'kick'), 'removed');
      expect(
        received.lastWhere((m) => m['type'] == 'kick')['targetId'],
        '${app.cloud.deviceId}-guest',
      );
    });

    test('a guest changes the room queue, not their own copy', () async {
      ui.joinTogetherSession('ABC234');
      await _until(() => sockets.isNotEmpty, 'connected');
      final room = [
        for (var i = 1; i < 4; i++)
          {...pick('theirSong-$i').toJson(), 'queueId': 'room-$i'},
      ];
      Json playback() => {
        'track': room.first,
        'queue': room,
        'queueIndex': 0,
        'playing': true,
        'positionSec': 0,
      };
      welcome(host: false, playback: playback());
      await _until(() => queue().first == 'theirSong-1', 'the room queue');
      received.clear();
      ui.addToQueue(pick('guestSong-1'));
      ui.playNext(pick('guestSong-2'));
      ui.moveInQueue('room-3', before: 'room-2');
      ui.removeFromQueue('room-2');
      List<Json> edits() =>
          received.where((m) => m['type'] == 'queue').toList();
      await _until(() => edits().length == 4, 'sent to the host');
      expect(edits().map((m) => m['op']), ['enqueue', 'playNext', 'move', 'remove']);
      expect(rows(edits().first['tracks']).single['id'], 'guestSong-1');
      expect((edits()[2]['queueId'], edits()[2]['beforeId']), ('room-3', 'room-2'));
      expect(queue(), ['theirSong-1', 'theirSong-2', 'theirSong-3']);

      // Without control only adding is left.
      received.clear();
      welcome(
        host: false,
        playback: playback(),
        more: {'guestsCanControl': false},
      );
      await _until(() => !ui.togetherGuestsCanControl, 'control taken');
      ui.moveInQueue('room-3', before: 'room-2');
      expect(ui.toast, 'Playback control is limited to the host.');
      ui.addToQueue(pick('guestSong-3'));
      await _until(() => edits().isNotEmpty, 'added');
      expect(edits().map((m) => m['op']), ['enqueue']);

      sockets.last.add(jsonEncode({'type': 'kicked'}));
      await _until(() => app.together == null, 'removed');
      expect(ui.toast, 'You were removed by the session host.');
      expect(queue(), ['mineSong--0', 'mineSong--1', 'mineSong--2']);
    });

    test('a guest follows the room and gets their own queue back', () async {
      ui.joinTogetherSession('ABC234');
      await _until(() => sockets.isNotEmpty, 'connected');
      welcome(
        host: false,
        playback: {
          'track': null,
          'queue': <Json>[],
          'queueIndex': -1,
          'playing': false,
          'positionSec': 0,
        },
      );
      await _until(() => ui.currentTrack == null, 'silence in an empty room');
      expect(app.player.state.playIntent, isFalse);
      final theirs = {...pick('theirSong-1').toJson(), 'queueId': 'room-1'};
      welcome(
        host: false,
        playback: {
          'track': theirs,
          'queue': [theirs],
          'queueIndex': 0,
          'playing': true,
          'positionSec': 5,
        },
      );
      await _until(() => app.player.state.track?.id == 'theirSong-1', 'the room plays');
      expect(await saved(), ['mineSong--0', 'mineSong--1', 'mineSong--2']);

      ui.leaveTogetherSession();
      await _until(() => queue().length == 3, 'own queue');
      expect(app.player.state.playIntent, isFalse);
      expect(ui.currentTrack!.id, 'mineSong--0');
      expect(history().where((id) => id == 'mineSong--0'), hasLength(1));
      expect(ui.startPositionFor!(pick('mineSong--0')), const Duration(seconds: 42));
    });
  });

  group('Repeat policy', () {
    test('repeat one reloads, repeat all wraps, off stops at the end', () async {
      final engine = Engine();
      final container = ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(engine),
          dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
          clientVersionProvider.overrideWithValue('1'),
          resolverProvider.overrideWithValue(
            StreamResolver((id, token) async => [audio(id)]),
          ),
        ],
      );
      addTearDown(container.dispose);
      final queue = container.read(queueProvider.notifier);
      final player = container.read(playerProvider);
      container.listen(queueProvider, (_, _) {});
      queue.replace(Timeline([entry(1), entry(2)]));
      await player.load(song(1));

      Future<void> end() async {
        engine.signals.add(AudioEvent(engine.generation, Signal.ended));
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }

      queue.repeat = Repeat.one;
      await end();
      expect(container.read(queueProvider).current!.queueId, 'q1');
      expect(engine.log.where((l) => l.startsWith('open')).length, 2);

      queue.repeat = Repeat.off;
      await end();
      expect(container.read(queueProvider).current!.queueId, 'q2');
      await end();
      expect(container.read(queueProvider).current!.queueId, 'q2');

      queue.repeat = Repeat.all;
      await player.load(song(2)); // playing the last entry again
      await end();
      expect(container.read(queueProvider).current!.queueId, 'q1');
    });
  });

  group('EQ filter command generation', () {
    test('flat or disabled EQ with no spatial/bass clears the libmpv af chain', () {
      expect(mpvEqualizerFilter(List.filled(10, 0), enabled: true), '');
      expect(mpvEqualizerFilter([6, 0, 0, 0, 0, 0, 0, 0, 0, 0], enabled: false), '');
    });

    test('boosts add clean headroom, min_phase linlog firequalizer, and transparent limiter', () {
      final f = mpvEqualizerFilter([6, 4, 0, 0, 0, 0, 0, 0, -3, 0], enabled: true);
      expect(
        f,
        "lavfi=[volume=-4dB,firequalizer=min_phase=on:scale=linlog:delay=0.04:accuracy=2:"
        "gain_entry='entry(31,6);entry(62,4);entry(125,0);entry(250,0);"
        "entry(500,0);entry(1000,0);entry(2000,0);entry(4000,0);entry(8000,-3);"
        "entry(16000,0)',"
        'alimiter=limit=0.97:attack=5:release=60:asc=true:level=disabled]',
      );
    });

    test('deep bass shelf and spatial sound use phase-coherent multiband crossover with zero NaN filters', () {
      final bassOnly = mpvEqualizerFilter(
        List.filled(10, 0),
        enabled: false,
        bassBoost: 8,
      );
      expect(bassOnly, contains('acrossover=split=150:order=4th[lo][hi]'));
      expect(bassOnly, contains('lowshelf=f=75:t=q:w=0.707:g=8'));
      expect(bassOnly, isNot(contains('virtualbass')));
      expect(bassOnly, isNot(contains('asoftclip')));
      expect(bassOnly, isNot(contains('firequalizer')));

      final spatial3d = mpvEqualizerFilter(
        List.filled(10, 0),
        enabled: false,
        spatial: SpatialMode.immersive,
      );
      expect(spatial3d, contains('acrossover=split=150:order=4th[lo][hi]'));
      expect(spatial3d, contains('stereowiden=delay=12'));
      expect(spatial3d, contains('stereotools=slev=1.38'));

      final surround = mpvEqualizerFilter(
        autoEq['logitech-g522']!.bands,
        enabled: true,
        bassBoost: 6,
        spatial: SpatialMode.surround,
      );
      expect(surround, contains('firequalizer=min_phase=on:scale=linlog'));
      expect(surround, contains('lowshelf=f=75:t=q:w=0.707:g=6'));
      expect(surround, contains('stereowiden=delay=17'));
      expect(surround, contains('stereotools=slev=1.46'));
      expect(surround, contains('aecho=0.93:0.90:20|33:0.10|0.06'));
    });

    test('headset profile layers additively with EQ without replacing it', () {
      final combined = combineBands(
        presets['bass']!,
        autoEq['sony-wh-1000xm4']!.bands,
      );
      expect(combined.first, 6); // 6 (bass) + 0 (XM4 sub-bass kept full)
      expect(combined[2], 2); // 5 (bass) - 3 (XM4 125 Hz mud cut)
      expect(combined[6], 3); // 0 + 3 (XM4 2 kHz veil lift)

      final g522Combined = combineBands(
        presets['bass']!,
        autoEq['logitech-g522']!.bands,
      );
      expect(g522Combined.first, 9); // 6 (bass) + 3 (G522 sub-bass restore)
      expect(g522Combined[8], 3); // 1 + 2 (G522 upper clarity)
    });

    test('cuts only need no headroom; AutoEq presets resolve including G522 & Apple', () {
      final f = mpvEqualizerFilter([-2, 0, 0, 0, 0, 0, 0, 0, 0, 0], enabled: true);
      expect(
        f,
        "lavfi=[firequalizer=min_phase=on:scale=linlog:delay=0.04:accuracy=2:"
        "gain_entry='entry(31,-2);entry(62,0);entry(125,0);entry(250,0);"
        "entry(500,0);entry(1000,0);entry(2000,0);entry(4000,0);entry(8000,0);"
        "entry(16000,0)',"
        'alimiter=limit=0.97:attack=5:release=60:asc=true:level=disabled]',
      );
      expect(autoEq.length, 54);
      expect(autoEq.containsKey('apple-earpods'), isTrue);
      expect(autoEq.containsKey('apple-airpods-2'), isTrue);
      expect(autoEq.containsKey('logitech-g522'), isTrue);
      expect(autoEq.containsKey('logitech-g-pro-x-2-lightspeed'), isTrue);
      for (final id in autoEq.keys) {
        expect(mpvEqualizerFilter(autoEq[id]!.bands, enabled: true), startsWith('lavfi=['));
      }
    });
  });

  group('Localization (EN / pt-BR)', () {
    tearDown(() => i18n.setLanguage('en'));

    test('t() switches tables and keeps placeholders', () {
      expect(i18n.t('Now playing'), 'Now playing');
      i18n.setLanguage('pt-BR');
      expect(i18n.t('Now playing'), 'Tocando agora');
      expect(i18n.t('Breeze Together'), 'Brisar Juntos');
      expect(i18n.t('Unknown desktop string'), 'Unknown desktop string');
      i18n.setLanguage('system', 'pt_PT');
      expect(i18n.currentLanguage, 'pt-BR');
      i18n.setLanguage('system', 'de-DE');
      expect(i18n.currentLanguage, 'en');
    });

    testWidgets('Settings language switch relabels the sidebar', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ui = _plainController();
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsWidgets);
      ui.setLanguage('pt-BR');
      await tester.pumpAndSettle();
      expect(find.text('Biblioteca'), findsWidgets);
      expect(find.text('Início'), findsWidgets);
      expect(ui.settingsJson['language'], 'pt-BR');
      ui.setLanguage('en');
      await tester.pumpAndSettle();
      expect(find.text('Library'), findsWidgets);
    });
  });

  group('Hidden Categories unlock', () {
    testWidgets('11 taps on the breeze. wordmark unlock Categories in Settings', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ui = _plainController();
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await tester.pumpAndSettle();

      final mark = find.byKey(const ValueKey('sidebar-wordmark'));
      for (var i = 0; i < 10; i++) {
        await tester.tap(mark);
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(ui.categoriesUnlocked, isFalse);
      await tester.tap(mark);
      await tester.pump();
      expect(ui.categoriesUnlocked, isTrue);
      expect(find.text('Category visibility unlocked in Settings.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings-categories')),
        300,
        scrollable: find
            .descendant(
              of: find.byType(BreezeSettingsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('settings-open-categories')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-open-categories')));
      await tester.pumpAndSettle();
      final podcastsSwitch = find.byKey(const ValueKey('settings-mode-podcasts'));
      await tester.ensureVisible(podcastsSwitch);
      await tester.pumpAndSettle();
      await tester.tap(podcastsSwitch);
      await tester.pumpAndSettle();
      expect(ui.modeEnabled('podcasts'), isFalse);
      expect(find.byKey(const ValueKey('nav-podcasts')), findsNothing);
      await tester.pump(const Duration(seconds: 61));
    });

    test('controller unlock fires on the 11th tap only', () {
      fakeAsyncTaps();
    });
  });

  group('Podcasts', () {
    test('oversized feeds are cut after the last complete item', () {
      final items = List.generate(5, (i) => '<item><guid>$i</guid><enclosure url="https://p.example.com/$i.mp3"/></item>').join();
      final xml = '<rss><channel><title>Big</title>$items<item><guid>partial';
      final cut = truncateFeed(xml)!;
      expect(cut, endsWith('</item></channel></rss>'));
      expect(parseFeed('https://p.example.com/feed.xml', cut).episodes.length, 5);
      expect(truncateFeed(xml, maxItems: 2)!.split('<item>').length - 1, 2);
      expect(() => truncateFeed('<!DOCTYPE x><rss/>'), throwsFormatException);
    });

    test('episode progress resumes and completed episodes restart', () {
      final ep = parseFeed('https://radio.example.com/feed.xml', rss).episodes.first;
      var profile = Profile.empty();
      profile = profile.progress(ep, 'desk', 60, 80, 1);
      expect(profile.resume(ep.id), const Duration(seconds: 60));
      profile = profile.progress(ep, 'desk', 80, 80, 2, completed: true);
      expect(profile.resume(ep.id), Duration.zero);
    });

    test('subscriptions round-trip through the library', () {
      final ui = _plainController();
      final feed = parseFeed('https://radio.example.com/feed.xml', rss);
      ui.subscribePodcast(feed.metadata);
      expect(ui.podcastSubscriptions.single['title'], 'Radio');
      ui.unsubscribePodcast('${feed.metadata['id']}');
      expect(ui.podcastSubscriptions, isEmpty);
    });
  });

  test('profile export/import round-trips through a JSON file', () async {
    final dir = await Directory.systemTemp.createTemp('breeze-export-');
    addTearDown(() => dir.delete(recursive: true));
    final app = await _boot(dir, Engine());
    app.ui.savePlaylistCopy('Road trip', [song(1), song(2)]);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final path = await app.ui.cloud!.exportProfile();
    final saved = jsonDecode(File(path).readAsStringSync()) as Map;
    expect(saved, isNotEmpty);
    app.ui.deletePlaylist(app.ui.library.playlists.single.id);
    expect(app.ui.library.playlists, isEmpty);
    await app.ui.cloud!.importProfile(path);
    expect(app.ui.library.playlists.single.name, 'Road trip');
    await app.dispose();
  });

  test('ytDlpAudioFormats prefers clean non-DRC audio over DRC tracks', () {
    final formats = ytDlpAudioFormats({
      'formats': [
        {
          'format_id': '251-drc',
          'format_note': 'medium, DRC',
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&drc=1',
          'acodec': 'opus',
          'vcodec': 'none',
          'protocol': 'https',
          'ext': 'webm',
          'abr': 142.0,
        },
        {
          'format_id': '251',
          'format_note': 'medium',
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=251',
          'acodec': 'opus',
          'vcodec': 'none',
          'protocol': 'https',
          'ext': 'webm',
          'abr': 138.0,
        },
      ],
    });
    expect(formats, hasLength(1));
    expect(formats.single['url'], 'https://rr1.googlevideo.com/videoplayback?itag=251');
  });

  test('closing a connection never waits for a server that does not answer', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    // Accepts the connection, then goes silent: no goodbye, ever.
    server.listen((client) async {
      final head = StringBuffer();
      client.listen((bytes) {
        head.write(String.fromCharCodes(bytes));
        final key = RegExp(r'sec-websocket-key: (\S+)', caseSensitive: false)
            .firstMatch('$head')?[1];
        if (key == null || !'$head'.contains('\r\n\r\n')) return;
        head.clear();
        final accept = base64.encode(
          sha1.convert('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'.codeUnits).bytes,
        );
        client.write(
          'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n'
          'Connection: Upgrade\r\nSec-WebSocket-Accept: $accept\r\n\r\n',
        );
      }, onError: (_) {});
    });
    final socket = await SocketSession.connect(
      Uri.parse('ws://127.0.0.1:${server.port}'),
    );
    final messages = socket.messages.listen((_) {});
    await messages.cancel();
    final watch = Stopwatch()..start();
    await socket.close();
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    await server.close();
  });

  test('cleanAudioDevices deduplicates PipeWire/Pulse/ALSA backends and trims noisy labels', () {
    final cleaned = cleanAudioDevices(const [
      mk.AudioDevice('auto', 'Autoselect device'),
      mk.AudioDevice('pipewire', 'Default (pipewire)'),
      mk.AudioDevice(
        'pipewire/alsa_output.usb-Logitech_G522.analog-stereo',
        'G522 LIGHTSPEED - Wireless Mode Analog Stereo',
      ),
      mk.AudioDevice(
        'pipewire/alsa_output.pci.HiFi__HDMI1__sink',
        'Meteor Lake-P HD Audio Controller HDMI / DisplayPort 1 Output (Stereo)',
      ),
      mk.AudioDevice(
        'pipewire/alsa_output.pci.HiFi__Headphones__sink',
        'Meteor Lake-P HD Audio Controller Headphones',
      ),
      mk.AudioDevice(
        'pulse/alsa_output.usb-Logitech_G522.analog-stereo',
        'G522 LIGHTSPEED - Wireless Mode Analog Stereo',
      ),
      mk.AudioDevice('alsa', 'Default (alsa)'),
      mk.AudioDevice('alsa/front:CARD=Mode,DEV=0', 'G522 Front'),
    ]);
    expect([for (final c in cleaned) c.label], [
      'G522 LIGHTSPEED',
      'HDMI / DisplayPort 1',
      'Headphones',
    ]);
    expect(cleaned.every((c) => c.device.name.startsWith('pipewire/')), isTrue);
  });
}

Track song0() => Track.fromJson({
  'id': 'JGwWNGJdvx8',
  'title': 'Levitating',
  'artist': 'Dua Lipa',
  'duration': 203,
  'source': 'youtube',
  'kind': 'music',
});

BreezeUiController _plainController() {
  final container = ProviderContainer(
    overrides: [
      engineProvider.overrideWithValue(Engine()),
      dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
      clientVersionProvider.overrideWithValue('1'),
    ],
  );
  return BreezeUiController(container);
}

void fakeAsyncTaps() {
  final ui = _plainController();
  // Synchronous taps never cross the 3 s window; ten then a reset path.
  for (var i = 0; i < 10; i++) {
    expect(ui.registerWordmarkTap(), isFalse);
  }
  expect(ui.registerWordmarkTap(), isTrue);
  expect(ui.categoriesUnlocked, isTrue);
  ui.dispose();
}
