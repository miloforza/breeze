import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/discord.dart';
import 'package:breeze_next/desktop/downloads.dart';
import 'package:breeze_next/desktop/extras_host.dart' show copyImage;
import 'package:breeze_next/desktop/folders.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

Track video(int i, {String kind = 'music', num duration = 200}) =>
    Track.fromJson({
      'id': 'v$i'.padRight(11, '0'),
      'title': 'Video $i',
      'artist': 'Artist $i',
      'duration': duration,
      'source': 'youtube',
      'kind': kind,
    });

/// A channel id that looks like a real one.
String uc(String n) => 'UC${n.padRight(22, '0')}';

Track by(String id, String name, {int i = 1, String title = ''}) =>
    Track.fromJson({
      'id': 's$i'.padRight(11, '0'),
      'title': title.isEmpty ? 'Song $i' : title,
      'artist': name,
      'duration': 180,
      'catalog': {
        'provider': 'youtube-music',
        'artists': [
          {'id': id.length < 5 ? uc(id.substring(2)) : id, 'name': name},
        ],
        'album': {'id': 'MPREb_${name}_x', 'title': 'Album of $name'},
      },
    });

class _Link implements DiscordLink {
  final sent = <(int, Json)>[];
  final _in = StreamController<List<int>>();
  final bool hangs;
  bool closed = false;
  _Link({this.hangs = false});
  @override
  Stream<List<int>> get input => _in.stream;
  void ready() => _in.add(discordFrame(1, {'evt': 'READY'}));
  @override
  Future<void> send(List<int> bytes) {
    if (hangs && sent.isNotEmpty) return Completer<void>().future;
    sent.addAll(DiscordReader().add(bytes));
    return Future.value();
  }

  @override
  Future<void> close() {
    closed = true;
    return hangs ? Completer<void>().future : Future.value();
  }
}

void main() {
  group('SponsorBlock', () {
    List<Json> answer(Track t, List<(num, num, String)> parts) => [
      {
        'videoID': 'someone-else',
        'segments': [
          {'category': 'music_offtopic', 'actionType': 'skip', 'segment': [0, 99]},
        ],
      },
      {
        'videoID': t.id,
        'segments': [
          for (final (a, b, c) in parts)
            {'category': c, 'actionType': 'skip', 'segment': [a, b]},
        ],
      },
    ];

    test('asks with four characters of a hash and keeps only this video', () async {
      final asked = <Uri>[];
      final t = video(1);
      final sponsor = SponsorBlock(
        stub((r) {
          asked.add(r.uri);
          return (
            200,
            answer(t, [
              (0, 12.5, 'music_offtopic'),
              (13, 20, 'music_offtopic'),
              (60, 70, 'sponsor'),
            ]),
          );
        }),
      );
      final found = await sponsor.lookup(t);
      expect(found.single.start, Duration.zero);
      expect(found.single.end, const Duration(seconds: 20), reason: 'joined');
      expect(asked.single.pathSegments.last, matches(RegExp(r'^[0-9a-f]{4}$')));
      expect(asked.single.pathSegments.last, SponsorBlock.prefix(t.id));
      expect('${asked.single}', isNot(contains(t.id)));
      await sponsor.lookup(t);
      expect(asked, hasLength(1), reason: 'kept in memory');
    });

    test('music, podcasts and extras ask for their own categories', () {
      expect(SponsorBlock.categoriesFor(video(1)), ['music_offtopic']);
      expect(SponsorBlock.categoriesFor(video(1, kind: 'podcasts')), [
        'sponsor',
        'selfpromo',
      ]);
      expect(SponsorBlock.categoriesFor(video(1), more: true), contains('intro'));
      expect(SponsorBlock.categoriesFor(song(1)), isEmpty);
    });

    test('none, errors and nonsense all mean nothing to skip', () async {
      for (final reply in <(int, Object)>[
        (404, 'Not Found'),
        (500, 'oops'),
        (200, 'not json'),
        (200, {'a': 1}),
      ]) {
        expect(await SponsorBlock(stub((_) => reply)).lookup(video(1)), isEmpty);
      }
    });

    testWidgets('a service that never answers is given up on', (tester) async {
      final http = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (_, _) {}));
      List<SkipSegment>? found;
      unawaited(SponsorBlock(http).lookup(video(1)).then((f) => found = f));
      await tester.pump(SponsorBlock.timeout + const Duration(milliseconds: 1));
      await tester.pump();
      expect(found, isEmpty);
    });
  });

  group('Blocking', () {
    test('an artist is blocked by id, and by name where no id is known', () {
      final list = BlockList().withArtist((id: uc('1'), name: 'Beyoncé'));
      expect(list.blocks(by('UC1', 'Other spelling')), isTrue);
      expect(list.blocks(by('UC2', 'Someone')), isFalse);
      expect(
        list.blocks(Track.fromJson({'id': '01234567890', 'title': 'a', 'artist': 'beyonce'})),
        isTrue,
      );
      expect(
        list.blocks(
          Track.fromJson({'id': '01234567890', 'title': 'a', 'artist': 'Guest, Beyoncé'}),
        ),
        isTrue,
      );
      expect(list.withoutArtist(list.artists.single).isEmpty, isTrue);
    });

    test('a song is blocked in every upload, others by the artist stay', () {
      final list = BlockList().withSong(by('UC1', 'Ana', i: 1, title: 'Same'));
      expect(list.blocks(by('UC1', 'Ana', i: 9, title: 'same')), isTrue);
      expect(list.blocks(by('UC1', 'Ana', i: 8, title: 'Different')), isFalse);
      final again = BlockList.fromJson(decodeObject(jsonEncode(list.toJson())));
      expect(again.blocks(by('UC1', 'Ana', i: 1, title: 'Same')), isTrue);
      expect(again.withoutSong(again.songs.single.id).isEmpty, isTrue);
    });

    test('Home loses blocked songs, artists and emptied shelves', () {
      final list = BlockList().withArtist((id: uc('1'), name: 'Ana'));
      final page = list.filter([
        CatalogSection('A', [by('UC1', 'Ana')], const []),
        CatalogSection('B', [by('UC1', 'Ana'), by('UC2', 'Bia')], [
          CatalogEntity(uc('1'), 'Ana', kind: EntityKind.artist),
          CatalogEntity('MPRE1', 'New', subtitle: 'Album • Ana', kind: EntityKind.album),
          CatalogEntity('MPRE2', 'New', subtitle: 'Album • Bia', kind: EntityKind.album),
        ]),
      ]);
      expect(page.single.title, 'B');
      expect(page.single.tracks.single.artist, 'Bia');
      expect(page.single.entities.single.id, 'MPRE2');
    });
  });

  group('AI music', () {
    final id = 'UC${'a' * 22}', suspect = 'UC${'b' * 22}';
    final list = [
      {'name': 'Robo Singer', 'youtube': id, 'disclosure': 'full'},
      {'name': 'Maybe', 'youtube': suspect, 'disclosure': 'none'},
    ];
    Json label(String title, String body) => {
      'x': [
        {
          'howThisWasMadeSectionViewModel': {
            'bodyHeader': {'content': title},
            'bodyText': {'content': body},
          },
        },
      ],
    };

    test('only artists who say so are listed; the list is kept a week', () async {
      Json? saved;
      var fetched = 0, now = 1000000000000;
      final ai = AiMusic(
        stub((_) {
          fetched++;
          return (200, jsonEncode(list));
        }),
        load: () async => saved,
        save: (j) async => saved = j,
        now: () => now,
      );
      await ai.refresh();
      expect(ai.listed(by(id, 'Robo Singer')), isTrue);
      expect(ai.listed(by(suspect, 'Maybe')), isFalse);
      expect(
        ai.listed(by('UC${'c' * 22}', 'Robo Singer')),
        isFalse,
        reason: 'another artist with the same name',
      );
      await ai.refresh();
      expect(fetched, 1);
      now += const Duration(days: 8).inMilliseconds;
      await ai.refresh();
      expect(fetched, 2);
    });

    test('offline, the saved list still works and nothing breaks', () async {
      final ai = AiMusic(
        stub((_) => throw const SocketException('offline')),
        load: () async => {
          'channels': [id],
          'names': ['robo singer'],
          'savedAt': 1,
        },
        save: (_) async {},
      );
      await ai.refresh();
      expect(ai.listed(by(id, 'Robo Singer')), isTrue);
      expect(await ai.among([video(1)]), isEmpty);
    });

    test("YouTube's own label is read, dubbing is not music by AI", () async {
      expect(
        AiMusic.madeWithAi(label('Made with AI', 'Sounds were fully generated.')),
        isTrue,
      );
      expect(AiMusic.madeWithAi(label('Auto-dubbed', 'Uses AI.')), isFalse);
      expect(AiMusic.madeWithAi({'a': 1}), isFalse);
      final ai = AiMusic(
        stub((r) => (200, label('Made with AI', ''))),
        load: () async => null,
        save: (_) async {},
      );
      expect(await ai.among([video(1)]), {video(1).id});
    });
  });

  group('Discord', () {
    PlaybackState playing(Track t, {Phase phase = Phase.playing, bool intent = true}) =>
        PlaybackState(
          phase,
          t,
          const Duration(seconds: 10),
          null,
          intent,
          null,
          const Duration(seconds: 100),
        );

    test('messages survive any splitting', () {
      final bytes = [
        ...discordFrame(1, {'a': 'é'}),
        ...discordFrame(3, {'b': 2}),
      ];
      expect(bytes.sublist(0, 4), [1, 0, 0, 0]);
      final reader = DiscordReader(), got = <(int, Json)>[];
      for (final b in bytes) {
        got.addAll(reader.add([b]));
      }
      expect(got.map((m) => m.$1), [1, 3]);
      expect(got.first.$2, {'a': 'é'});
    });

    test('the card has title, artist, cover and both times', () {
      final track = Track.fromJson({
        ...by('UC1', 'Ana').toJson(),
        'title': 'X',
        'thumbnail': 'https://i.ytimg.com/a.jpg',
      });
      final card = DiscordPresence.activity(playing(track), 1000000)!;
      expect(card['type'], 2);
      expect('${card['details']}'.length, 2, reason: 'Discord wants two characters');
      expect(card['state'], 'Ana');
      expect(card['timestamps'], {'start': 990000, 'end': 1090000});
      expect(object(card['assets'])['large_image'], 'https://i.ytimg.com/a.jpg');
      expect(object(card['assets'])['large_text'], 'Album of Ana');
      expect(
        DiscordPresence.activity(playing(track, phase: Phase.paused, intent: false), 0),
        isNull,
      );
    });

    test('Breeze brings its own Discord application', () {
      expect(DiscordPresence().clientId, matches(r'^\d{17,20}$'));
    });

    test('shows, clears on pause, and hangs up cleanly', () async {
      final link = _Link();
      final discord = DiscordPresence(
        clientId: '1',
        dial: () async => link,
        spacing: Duration.zero,
        // Two readings of a real clock can fall on either side of a step.
        now: () => 1000000,
      )..setEnabled(true);
      discord.update(playing(song(1)));
      await pumpEventQueue();
      expect(link.sent.single.$1, 0);
      expect(link.sent.single.$2, {'v': 1, 'client_id': '1'});
      link.ready();
      await pumpEventQueue();
      Object? shown() => object(link.sent.last.$2['args'])['activity'];
      expect(object(shown())['details'], 'Song 1');
      final count = link.sent.length;
      discord.update(playing(song(1)));
      expect(link.sent, hasLength(count), reason: 'nothing new to say');
      discord.update(playing(song(1), phase: Phase.paused, intent: false));
      await pumpEventQueue();
      expect(shown(), isNull);
      await discord.close();
      expect(link.closed, isTrue);
    });

    test('no Discord, or a frozen one, never holds up closing', () async {
      final none = DiscordPresence(clientId: '1', dial: () async => null)
        ..setEnabled(true)
        ..update(playing(song(1)));
      await pumpEventQueue();
      expect(none.connected, isFalse);
      await none.close();

      final link = _Link(hangs: true);
      final frozen = DiscordPresence(clientId: '1', dial: () async => link)
        ..setEnabled(true)
        ..update(playing(song(1)));
      await pumpEventQueue();
      link.ready();
      await pumpEventQueue();
      final time = Stopwatch()..start();
      await frozen.close();
      expect(time.elapsedMilliseconds, lessThan(1500));
    });

    test('talks over a real local socket', () async {
      if (!Platform.isLinux) return;
      final dir = await Directory.systemTemp.createTemp('breeze-ipc-');
      addTearDown(() => dir.delete(recursive: true));
      final paths = discordSocketPaths({'XDG_RUNTIME_DIR': '${dir.path}/'});
      expect(paths.first, '${dir.path}/discord-ipc-0');
      expect(paths, contains('${dir.path}/app/com.discordapp.Discord/discord-ipc-9'));
      final server = await ServerSocket.bind(
        InternetAddress(paths.first, type: InternetAddressType.unix),
        0,
      );
      addTearDown(server.close);
      final got = Completer<(int, Json)>();
      server.listen((socket) {
        final reader = DiscordReader();
        socket.listen((chunk) => reader.add(chunk).forEach(got.complete));
      });
      final socket = await Socket.connect(
        InternetAddress(paths.first, type: InternetAddressType.unix),
        0,
      );
      socket.add(discordFrame(0, {'v': 1}));
      await socket.flush();
      final (opcode, body) = await got.future;
      expect(opcode, 0);
      expect(body, {'v': 1});
      socket.destroy();
    });
  });

  group('Replay', () {
    final now = DateTime(2026, 12, 24, 20);
    ReplayLog log() => ReplayLog()
      ..add(by('UC1', 'Ana', i: 1), now, seconds: 100, started: true)
      ..add(by('UC1', 'Ana', i: 2), DateTime(2026, 12, 21), seconds: 50, started: true)
      ..add(by('UC2', 'Bia', i: 3), DateTime(2026, 12, 20), seconds: 500, started: true)
      ..add(by('UC2', 'Bia', i: 3), DateTime(2026, 11, 30), seconds: 1000, started: true)
      ..add(by('UC3', 'Caio', i: 4), DateTime(2025, 12, 24), seconds: 9000, started: true);

    test('each range counts exactly its days', () {
      double seconds(ReplayRange r) => log().summary(r, now: now).seconds;
      expect(seconds(ReplayRange.week), 150, reason: 'since Monday the 21st');
      expect(seconds(ReplayRange.month), 650);
      expect(seconds(ReplayRange.year), 1650);
      expect(seconds(ReplayRange.all), 10650);
      final custom = log().summary(
        ReplayRange.custom,
        now: now,
        from: DateTime(2026, 12, 20),
        to: DateTime(2026, 11, 30),
      );
      expect(custom.seconds, 1500, reason: 'both ends count, in any order');
      expect(log().summary(ReplayRange.week, now: now).days, hasLength(4));
    });

    test('songs, artists and albums are ranked by time', () {
      final month = log().summary(ReplayRange.month, now: now);
      expect(month.artists.map((a) => (a.name, a.seconds)), [('Bia', 500), ('Ana', 150)]);
      expect(month.artists.first.id, uc('2'));
      expect(month.albums.first.name, 'Album of Bia');
      expect(month.songs.first.track.artist, 'Bia');
      expect(month.plays, 3);
    });

    test('is the same after saving, and only for music', () {
      final again = ReplayLog.fromJson(decodeObject(jsonEncode(log().toJson())));
      expect(again.summary(ReplayRange.all, now: now).seconds, 10650);
      again.add(video(1, kind: 'podcasts'), now, seconds: 999, started: true);
      expect(again.summary(ReplayRange.all, now: now).seconds, 10650);
      expect(ReplayLog.fromJson({'days': 3, 'tracks': 'x'}).isEmpty, isTrue);
    });
  });

  group('Release Radar', () {
    ArtistPage page(String id) => ArtistPage(id: id, name: 'Artist $id', sections: [
      CatalogSection('Albums', const [], [
        CatalogEntity('MPREb_new$id', 'New', subtitle: 'Album • 2026', kind: EntityKind.album),
        CatalogEntity('MPREb_old$id', 'Old', subtitle: 'Album • 2003', kind: EntityKind.album),
      ]),
    ]);
    final now = DateTime(2026, 12, 24).millisecondsSinceEpoch;

    test('finds this year, asks once, and keeps it for hours', () async {
      Json? saved;
      final asked = <String>[];
      var time = now;
      final radar = ReleaseRadar(
        artist: (id) async {
          asked.add(id);
          return page(id);
        },
        load: () async => saved,
        save: (j) async => saved = j,
        pause: Duration.zero,
        now: () => time,
      );
      final artists = [
        (id: 'UC1', name: 'Ana'),
        (id: 'UC2', name: 'Bia'),
        (id: '', name: 'Unknown'),
      ];
      final found = await radar.releases(artists);
      expect(found.map((e) => e.id), ['MPREb_newUC1', 'MPREb_newUC2']);
      expect(found.first.subtitle, contains('Ana'));
      await radar.releases(artists);
      expect(asked, ['UC1', 'UC2']);
      time += const Duration(hours: 13).inMilliseconds;
      await radar.releases(artists);
      expect(asked, hasLength(4));
    });

    test('stops asking when offline and shows the last ones', () async {
      var asked = 0;
      final radar = ReleaseRadar(
        artist: (id) async {
          asked++;
          throw const SocketException('offline');
        },
        load: () async => {
          'artists': ['UCx'],
          'savedAt': 0,
          'releases': [
            const CatalogEntity('MPREb_a', 'Saved', kind: EntityKind.album).toJson(),
          ],
        },
        save: (_) async => fail('nothing to save'),
        pause: Duration.zero,
        now: () => now,
      );
      final found = await radar.releases([
        for (var i = 0; i < 9; i++) (id: 'UC$i', name: '$i'),
      ]);
      expect(found.single.title, 'Saved');
      expect(asked, 3);
    });
  });

  group('Following artists', () {
    List<({String id, String name})> some(String of, int count) => [
      for (var i = 0; i < count; i++) (id: 'UC$of$i', name: '$of$i'),
    ];

    test('the radar takes everyone followed, then the most played', () {
      final played = some('p', 20);
      expect(ReleaseRadar.pick(const [], played), played.take(12));
      final both = ReleaseRadar.pick([...some('f', 2), played[1]], played);
      expect(both, hasLength(12));
      expect(both.take(4).map((a) => a.id), ['UCf0', 'UCf1', 'UCp1', 'UCp0']);
      expect(ReleaseRadar.pick(some('f', 30), played), some('f', 30));
      expect(
        ReleaseRadar.pick(some('f', 90), played),
        hasLength(ReleaseRadar.maxFollowed),
      );
      expect(ReleaseRadar.pick([(id: '', name: 'Unknown')], const []), isEmpty);
    });

    test('one more to follow is one more question', () async {
      Json? saved;
      final asked = <String>[];
      final radar = ReleaseRadar(
        artist: (id) async {
          asked.add(id);
          return ArtistPage(id: id, name: id, sections: [
            CatalogSection('Albums', const [], [
              CatalogEntity('MPREb_$id', 'New', subtitle: 'Album • 2026', kind: EntityKind.album),
            ]),
          ]);
        },
        load: () async => saved,
        save: (j) async => saved = decodeObject(jsonEncode(j)),
        pause: Duration.zero,
        now: () => DateTime(2026, 12, 24).millisecondsSinceEpoch,
      );
      final played = some('p', 2);
      await radar.releases(played);
      final found = await radar.releases(played, followed: some('f', 1));
      expect(found.map((e) => e.id), ['MPREb_UCf0', 'MPREb_UCp0', 'MPREb_UCp1']);
      expect(asked, ['UCp0', 'UCp1', 'UCf0']);
      final without = await radar.releases(played);
      expect(without.map((e) => e.id), ['MPREb_UCp0', 'MPREb_UCp1']);
      expect(asked, hasLength(3));
      await radar.releases(played, force: true);
      expect(asked, hasLength(5));
    });

    test('are kept with the library, latest first', () {
      var l = Library.empty();
      expect(l.followedArtists, isEmpty);
      l = l.follow('UC1', ' Ana ').follow('UC2', 'Bia').follow('UC1', 'Ana');
      expect(l.followedArtists, [(id: 'UC1', name: 'Ana'), (id: 'UC2', name: 'Bia')]);
      expect(l.follow('MPRE1', 'An album').follows('MPRE1'), isFalse);
      l = Library.fromJson(decodeObject(jsonEncode(l.toJson())));
      expect(l.follows('UC2'), isTrue);
      l = l.unfollow('UC2');
      expect(l.follows('UC2'), isFalse);
      expect(l.followedArtists.single.name, 'Ana');
    });

    test('a library from before opens, and damage does no harm', () {
      final before = Library.fromJson(object(legacy['state'])).toJson()
        ..remove('followedArtists');
      final now = Library.fromJson(before);
      expect(now.followedArtists, isEmpty);
      expect(now.playlists, hasLength((before['playlists'] as List).length));
      expect({...now.toJson()}..remove('followedArtists'), before);
      final damaged = Library.fromJson({
        ...before,
        'followedArtists': [
          {'id': 'UC1', 'name': 'Ana'},
          {'id': 7, 'name': 'x'},
          {'id': 'UC2'},
          'nonsense',
          {'id': 'UC1', 'name': 'Twice'},
        ],
      });
      expect(damaged.followedArtists, [(id: 'UC1', name: 'Ana')]);
    });

    test('a sync leaves them on this device', () {
      final l = Library.empty().follow('UC1', 'Ana');
      final cloud = cloudDocument(l, 10);
      expect(jsonEncode(cloud), isNot(contains('followedArtists')));
      expect(applyCloud(l, cloud).follows('UC1'), isTrue);
      expect(Profile.empty().capture(l, 'dev').apply(l).follows('UC1'), isTrue);
    });
  });

  group('Playlist folders', () {
    final a = Playlist('a', 'A'), b = Playlist('b', 'B'), c = Playlist('c', 'C');

    test('a playlist is in one folder at most', () {
      var f = PlaylistFolders().add('1', ' Work ').add('2', 'Gym').add('3', '  ');
      expect(f.folders.map((x) => x.name), ['Work', 'Gym']);
      f = f.move('a', '1').move('b', '1').move('a', '2');
      expect(f.inside(f.folders[0], [a, b, c]), [b]);
      expect(f.inside(f.folders[1], [a, b, c]), [a]);
      expect(f.loose([a, b, c]), [c]);
      expect(f.remove('1').loose([a, b, c]), [b, c]);
      f = f.toggle('1').rename('1', 'Office');
      final again = PlaylistFolders.fromJson(f.toJson());
      expect(again.folders.first.name, 'Office');
      expect(again.folders.first.open, isFalse);
      expect(again.of('a')?.id, '2');
    });

    test('damaged settings do not lose playlists', () {
      final f = PlaylistFolders.fromJson([
        {'id': '1', 'name': 'x', 'playlists': ['a', 'gone', 7]},
        {'id': '2', 'name': 'y', 'playlists': ['a']},
        'nonsense',
      ]);
      expect(f.inside(f.folders[0], [a, b]), [a]);
      expect(f.inside(f.folders[1], [a, b]), isEmpty);
      expect(PlaylistFolders.fromJson('x').loose([a]), [a]);
    });
  });

  group('Download folder', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('breeze-dl-'));
    tearDown(() => dir.delete(recursive: true));
    Directory sub(String n) => Directory('${dir.path}/$n')..createSync();

    test('new songs go to the new folder, earlier ones still play', () async {
      final files = LocalOfflineFiles(sub('own'));
      files.fileFor('one').writeAsStringSync('abc');
      files.partFor('half').writeAsStringSync('ab');
      final next = sub('music');
      files.moveTo(next);
      expect(files.fileFor('two').parent.path, next.path);
      expect(await files.complete('one', 3), files.fileFor('one').uri);
      expect(files.fileFor('one').parent.path, '${dir.path}/own');
      expect(files.doneFor('half').parent.path, '${dir.path}/own');

      // The same after a restart, from the settings.
      final again = LocalOfflineFiles.chosen(
        Directory('${dir.path}/own'),
        chosen: next.path,
      );
      expect(again.dir.path, next.path);
      expect(await again.complete('one', 3), isNotNull);
      expect(again.away, isFalse);
      await again.remove('one');
      expect(await again.complete('one', 3), isNull);
    });

    test('an unplugged drive loses nothing', () {
      final files = LocalOfflineFiles.chosen(sub('own'), chosen: '${dir.path}/usb');
      expect(files.dir.path, '${dir.path}/own');
      expect(files.away, isTrue);
      sub('usb');
      expect(files.away, isFalse);
    });

    test('kdialog first, then zenity, and cancelling is not an error', () async {
      final ran = <String>[];
      RunProgram system(Map<String, ProcessResult?> answers) => (p, a) async {
        ran.add(p);
        return answers[p] ?? (throw ProcessException(p, a));
      };
      expect(
        await pickFolder(
          'x',
          windows: false,
          run: system({'zenity': ProcessResult(1, 0, '/music\n', '')}),
        ),
        (path: '/music', missing: false),
      );
      expect(ran, ['kdialog', 'zenity']);
      expect(
        await pickFolder(
          'x',
          windows: false,
          run: system({'kdialog': ProcessResult(1, 1, '', '')}),
        ),
        (path: null, missing: false),
      );
      expect(
        await pickFolder('x', windows: false, run: system({})),
        (path: null, missing: true),
      );
      String? script;
      final picked = await pickFolder(
        "it's",
        start: r"C:\a'b",
        windows: true,
        run: (p, a) async {
          script = a.last;
          return ProcessResult(1, 0, 'D:\\Music\r\n', '');
        },
      );
      expect(picked.path, r'D:\Music');
      expect(script, contains("'it''s'"));
      expect(script, contains(r"'C:\a''b'"));
    });

    test('only folders Breeze can write to are taken', () async {
      expect(await canWriteTo(Directory('${dir.path}/new/deep')), isTrue);
      expect(Directory('${dir.path}/new/deep').listSync(), isEmpty);
      final file = await File('${dir.path}/file').writeAsString('x');
      expect(await canWriteTo(Directory('${file.path}/inside')), isFalse);
    });

    test('a picture is copied with whatever the system has', () async {
      final ran = <String>[];
      Future<ProcessResult> run(String p, List<String> a) async {
        ran.add(a[1]);
        return ProcessResult(1, ran.length == 1 ? 127 : 0, '', '');
      }

      expect(await copyImage(File('/x.png'), run: run, windows: false), isTrue);
      expect(ran.first, contains('wl-copy'));
      expect(ran.last, contains('xclip'));
    });
  });
}
