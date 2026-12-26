import 'dart:async';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

class _Gapless extends Engine implements GaplessEngine {
  int next = 0;
  @override
  Future<void> prepareNext(AudioSource? source, int generation) async {
    next = source == null ? 0 : generation;
    log.add(source == null ? 'next none' : 'next ${source.uri.pathSegments.last}');
  }

  void at(int seconds) => signals.add(
    AudioEvent(generation, Signal.position, Duration(seconds: seconds)),
  );
  void length(int seconds) => signals.add(
    AudioEvent(generation, Signal.duration, Duration(seconds: seconds)),
  );

  /// The engine moved on to the queued song by itself.
  void moveOn() {
    signals.add(AudioEvent(next, Signal.next));
    generation = next;
  }
}

/// Like [video] in the other tests: a video, so segments may be skipped.
Track video(int i) => Track.fromJson({
  'id': 'v$i'.padRight(11, '0'),
  'title': 'Video $i',
  'artist': 'Artist $i',
  'duration': 200,
  'source': 'youtube',
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _Gapless engine;
  late DesktopBreeze app;
  Object segments = const <Object>[];
  Object? refuse;
  Set<String>? refused;
  var connected = true;
  var looked = 0;
  late List<Uri> asked;

  Future<void> until(bool Function() ok, String what) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue, reason: what);
  }

  Future<void> boot({Json? settings}) async {
    if (settings != null) {
      final db = BreezeDb(NativeDatabase(File('${dir.path}/breeze.db')));
      await db.saveState('settings', settings);
      await db.close();
    }
    app = await DesktopBreeze.boot(
      dataDir: dir,
      engine: engine = _Gapless(),
      executor: NativeDatabase(File('${dir.path}/breeze.db')),
      http: stub((r) {
        asked.add(r.uri);
        return r.uri.host.contains('sponsor') ? (200, segments) : (404, '');
      }),
      extract: (id, token) async {
        looked++;
        if (refuse case final no? when refused?.contains(id) ?? true) throw no;
        return [audio(id)];
      },
      mediaControls: false,
    );
    app.online = () async => connected;
  }

  Future<void> play(List<Track> tracks) async {
    await app.ui.playTrack(tracks.first, contextTracks: tracks);
    await until(() => engine.log.any((l) => l.startsWith('open')), 'opened');
    engine.signals.add(AudioEvent(engine.generation, Signal.ready));
    engine.length(200);
    engine.at(1);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('breeze-gapless-');
    asked = [];
    segments = const <Object>[];
    refuse = refused = null;
    connected = true;
    looked = 0;
  });
  tearDown(() async {
    await app.dispose();
    await dir.delete(recursive: true);
  });

  test('without crossfade the next song is queued early and just goes on', () async {
    await boot();
    app.ui.setCrossfade(0);
    await play([song(1), song(2), song(3)]);
    await pumpEventQueue();
    expect(engine.log.where((l) => l.startsWith('next ')), isEmpty);
    engine.at(180);
    await until(() => engine.next != 0, 'queued');
    expect(engine.log.last, 'next ${song(2).id}');

    engine.log.clear();
    engine.moveOn();
    engine.at(0);
    await until(() => app.ui.localTrack?.id == song(2).id, 'moved on');
    await until(() => app.player.state.phase == Phase.playing, 'playing');
    engine.length(200);
    engine.at(3);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(app.player.state.position, const Duration(seconds: 3));
    expect(engine.log.where((l) => l.startsWith('open')), isEmpty);
    expect(engine.log, isNot(contains('stop')), reason: 'never interrupted');
    engine.at(190);
    await until(() => engine.log.lastOrNull == 'next ${song(3).id}', 'and the one after');
  });

  test('lyrics follow the song on, not the one that still reports', () async {
    await boot();
    // As the cards on Home list them: without a length.
    Track bare(int i) => Track.fromJson({...song(i).toJson(), 'duration': 0});
    await play([bare(1), bare(2)]);
    List<String?> titles() => [
      for (final u in asked)
        if (u.host == 'lrclib.net' && u.path.endsWith('/get'))
          '${u.queryParameters['track_name']} ${u.queryParameters['duration']}',
    ];
    await until(() => titles().contains('Song 1 200'), 'measured');
    // The first length was wrong; the right one is looked up as well.
    engine.length(356);
    engine.at(2);
    await until(() => titles().contains('Song 1 356'), 'measured again');
    asked.clear();
    // The queue moves on; the player still tells about the song before.
    final queue = app.container.read(queueProvider.notifier);
    final list = app.container.read(queueProvider);
    queue.replace(list.select(list.upcoming.first.queueId));
    engine.at(2);
    engine.at(3);
    await pumpEventQueue();
    expect(titles().where((t) => t!.startsWith('Song 1')), isEmpty);
    expect(titles(), contains('Song 2 null'));
  });

  test('a song YouTube keeps from Breeze says so at once', () async {
    await boot();
    refuse = const NotPlayable('UNPLAYABLE');
    unawaited(app.ui.playTrack(song(1)));
    await until(() => app.player.state.phase == Phase.failed, 'failed');
    await pumpEventQueue();
    expect(looked, 2, reason: 'once more, as it was picked');
    expect(app.ui.toast, contains('Try another version'));
    expect(app.ui.statusLabel, 'Not available');
  });

  test('a playlist goes on past songs YouTube keeps from Breeze', () async {
    await boot();
    refuse = const NotPlayable('UNPLAYABLE');
    refused = {song(2).id, song(3).id};
    await play([song(1), song(2), song(3), song(4)]);
    await app.ui.nextTrack();
    await until(() => app.ui.localTrack?.id == song(4).id, 'skipped both');
    await until(() => app.player.state.track?.id == song(4).id, 'loaded');
    expect(app.ui.toast, startsWith('Skipped Song 3'));
    engine.signals.add(AudioEvent(engine.generation, Signal.ready));
    await until(() => app.player.state.phase == Phase.playing, 'plays on');
  });

  test('a skipped song can be tried again at any time', () async {
    await boot();
    refuse = const NotPlayable('UNPLAYABLE');
    refused = {song(2).id};
    await play([song(1), song(2), song(3)]);
    await app.ui.nextTrack();
    await until(() => app.player.state.track?.id == song(3).id, 'skipped');
    // YouTube changed its mind, right after.
    refused = {};
    app.ui.runToastAction();
    await until(() => app.player.state.source != null &&
        app.player.state.track?.id == song(2).id, 'found');
    engine.signals.add(AudioEvent(engine.generation, Signal.ready));
    await until(() => app.player.state.phase == Phase.playing, 'plays');
  });

  test('a picked song that does not play is skipped too', () async {
    await boot();
    // Any reason will do: YouTube being strict, or a dead podcast link.
    for (final error in [
      const NotPlayable('UNPLAYABLE'),
      const NotPlayable('LOGIN_REQUIRED', forNow: true),
      StateError('HTTP 404'),
    ]) {
      refuse = error;
      refused = {song(1).id};
      looked = 0;
      unawaited(
        app.ui.playTrack(song(1), contextTracks: [song(1), song(2)]),
      );
      await until(() => app.player.state.track?.id == song(2).id, '$error');
      expect(app.ui.toast, startsWith('Skipped Song 1'));
    }
  });

  test('YouTube being strict is not asked over and over', () async {
    await boot();
    refuse = const NotPlayable('LOGIN_REQUIRED', forNow: true);
    unawaited(app.ui.playTrack(song(1)));
    await until(() => app.player.state.phase == Phase.failed, 'failed');
    await until(() => app.ui.toast?.contains('right now') ?? false, 'told');
    expect(looked, 1);
  });

  test('it does not run through a whole list that is refused', () async {
    await boot();
    refuse = const NotPlayable('UNPLAYABLE');
    app.ui.setRepeatMode(BreezeRepeatMode.all);
    refused = {for (var i = 1; i < 9; i++) song(i).id};
    await play([song(0), for (var i = 1; i < 9; i++) song(i)]);
    await app.ui.nextTrack();
    await until(
      () => app.ui.toast?.contains('Try another version') ?? false,
      'stopped',
    );
    expect(app.ui.localTrack?.id, song(6).id);
    expect(app.player.state.phase, Phase.failed);
  });

  test('without a connection only a downloaded song is next', () async {
    await boot();
    connected = false;
    refuse = StateError('offline');
    refused = {song(1).id, song(2).id};
    final list = [song(1), song(2), song(3)];
    unawaited(app.ui.playTrack(song(1), contextTracks: list));
    await until(
      () => app.ui.toast?.contains('back online') ?? false,
      'stays, as nothing else would play either',
    );
    expect(app.ui.localTrack?.id, song(1).id);
    app.ui.setDownload(Download(song(3), DownloadStatus.complete));
    unawaited(app.ui.playTrack(song(1), contextTracks: list));
    await until(() => app.player.state.track?.id == song(3).id, 'the download');
    expect(app.ui.toast, contains('next download'));
  });

  test('a changed queue replaces what was queued', () async {
    await boot();
    app.ui.setCrossfade(0);
    await play([song(1), song(2)]);
    engine.at(180);
    await until(() => engine.next != 0, 'queued');
    app.ui.playNext(song(9));
    await until(() => engine.log.last == 'next ${song(9).id}', 'replaced');
  });

  test('crossfade and end-of-song sleep keep their own way', () async {
    await boot();
    app.ui.setCrossfade(4);
    await play([song(1), song(2)]);
    engine.at(185);
    await pumpEventQueue();
    expect(engine.log.where((l) => l.startsWith('next v')), isEmpty);
    expect(engine.next, 0);
    app.ui.setCrossfade(0);
    app.player.sleep(endOfTrack: true);
    engine.at(186);
    await pumpEventQueue();
    expect(engine.next, 0);
  });

  List<Json> skip(num from, num to) => [
    {
      'videoID': video(1).id,
      'segments': [
        {'category': 'music_offtopic', 'actionType': 'skip', 'segment': [from, to]},
      ],
    },
  ];

  test('a part without music is skipped silently, and plays when gone back to', () async {
    segments = skip(50, 70);
    await boot();
    await play([video(1), video(2)]);
    await until(() => asked.any((u) => u.host.contains('sponsor')), 'asked');
    await pumpEventQueue();
    engine.at(49);
    await pumpEventQueue();
    expect(engine.log.where((l) => l.startsWith('seek')), isEmpty);
    engine.at(51);
    await until(() => engine.log.last == 'seek 70', 'skipped');
    // The glass hint may be there since the music started.
    expect(app.ui.toast, anyOf(isNull, contains('see-through glass')));
    engine.at(52);
    await pumpEventQueue();
    expect(engine.log.where((l) => l.startsWith('seek')), hasLength(1), reason: 'not skipped again');
  });

  test('switched off, nothing is asked or skipped', () async {
    segments = skip(50, 70);
    await boot(settings: {'skipSegments': false});
    await play([video(1)]);
    engine.at(51);
    await pumpEventQueue();
    expect(asked.where((u) => u.host.contains('sponsor')), isEmpty);
    expect(engine.log.where((l) => l.startsWith('seek')), isEmpty);
  });

  test('blocking takes suggestions out and moves on from the song', () async {
    await boot();
    final queue = app.container.read(queueProvider.notifier);
    await play([song(1)]);
    queue.replace(
      Timeline([
        ...app.container.read(queueProvider).entries,
        entry(5, origin: Origin.manual),
        entry(6, origin: Origin.autoplay),
        entry(7, origin: Origin.autoplay),
        entry(8),
      ]),
    );
    List<String> next() =>
        app.ui.localTimeline.upcoming.map((e) => e.track.title).toList();
    app.ui.blockArtist(song(6));
    await pumpEventQueue();
    expect(next(), ['Song 5', 'Song 7', 'Song 8']);
    expect(app.extras.allowed([song(6), song(7)]).single.title, 'Song 7');
    app.ui.blockSong(song(5));
    expect(next(), contains('Song 5'), reason: 'added on purpose');
    app.ui.blockSong(song(8));
    expect(next(), isNot(contains('Song 8')), reason: 'came with a list');
    app.ui.blockSong(song(1));
    await until(() => app.ui.localTrack?.id != song(1).id, 'moved on');
    app.ui.runToastAction();
    expect(app.ui.blocks.blocks(song(1)), isFalse);
    expect(app.ui.blocks.artists.single.name, 'Artist 6');
  });

  test('a list comes along without what is blocked', () async {
    await boot();
    app.ui
      ..blockArtist(song(2))
      ..blockSong(song(3));
    List<String> all() =>
        app.ui.localTimeline.entries.map((e) => e.track.title).toList();
    final list = [song(1), song(2), song(3), song(4)];
    await app.ui.playTrack(song(1), contextTracks: list);
    expect(all().take(2), ['Song 1', 'Song 4']);
    expect(all(), isNot(contains('Song 2')));
    await app.ui.playTrack(song(2), contextTracks: list);
    expect(app.ui.localTrack?.title, 'Song 2', reason: 'chosen');
    expect(all(), isNot(contains('Song 3')));
    // All of it blocked, as an artist's own page is.
    await app.ui.playTrack(song(3), contextTracks: [song(2), song(3)]);
    expect(all().take(2), ['Song 2', 'Song 3']);
  });

  test('listening fills Replay, also after a restart', () async {
    await boot();
    await play([song(1)]);
    for (var s = 2; s < 40; s++) {
      engine.at(s);
    }
    await pumpEventQueue();
    await app.dispose();
    await boot();
    final week = app.ui.replay(ReplayRange.week);
    expect(week.songs.single.track.title, 'Song 1');
    expect(week.plays, 1);
  });

  test('the chosen folder is used and remembered', () async {
    final music = Directory('${dir.path}/music')..createSync();
    await boot(settings: {'downloadFolder': music.path});
    expect(app.offline.dir.path, music.path);
    expect(app.ui.activeDownloadFolder, music.path);
    await app.ui.onResetDownloadFolder!();
    expect(app.offline.dir.path, app.defaultDownloads.path);
    expect(app.ui.downloadFolder, isEmpty);
    expect(app.ui.olderDownloadFolders, [music.path], reason: 'still holds songs');
  });

  test('downloads on a missing drive are kept, and stream meanwhile', () async {
    await boot();
    await app.db.saveDownload(Download(song(1), DownloadStatus.complete, bytes: 9));
    app.ui.setDownloadFolder('${dir.path}/usb', older: const []);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await app.dispose();
    await boot();
    expect(app.offline.dir.path, app.defaultDownloads.path);
    expect(app.ui.downloadFolder, '${dir.path}/usb');
    await play([song(1)]);
    final saved = await app.db.downloads();
    expect(saved.single.status, DownloadStatus.complete);
  });
}
