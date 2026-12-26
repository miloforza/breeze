import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

Json _stats(Library l, Track t) => object(l.toJson()['listeningStats'][t.id]);

/// A cloud that keeps one document, and can be told to answer slowly.
class _Cloud implements Cloud {
  Json document = {};
  int revision = 0;
  Completer<void>? wait;
  @override
  Future<Json?> user() async => {'id': 'gus'};
  @override
  Future<Json> pull() async {
    await wait?.future;
    return {'revision': revision, 'document': document};
  }

  @override
  Future<Json> push(int revision, Json document) async {
    this.document = decodeObject(jsonEncode(document));
    return {'revision': ++this.revision};
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _SignedIn extends Vault {
  @override
  Future<String?> read(String key) async => key.endsWith('.session')
      ? jsonEncode({
          'user': {'id': 'gus'},
          'accessToken': 'test',
          'refreshToken': 'test',
        })
      : null;
}

void main() {
  group('Listening counts', () {
    test('match v0.6.89: fields, limits and the personalization switch', () {
      var l = Library.empty().recordListening(song(1), started: true, now: 10);
      expect(_stats(l, song(1)), {
        'seconds': 0,
        'plays': 1,
        'skips': 0,
        'completions': 0,
        'lastPlayed': 10,
        'kind': 'music',
      });
      l = l
          .recordListening(song(1), seconds: 5.5, now: 20)
          .recordListening(song(1), seconds: 9999, skipped: true, now: 30)
          .recordListening(song(1), completed: true, now: 40);
      expect(_stats(l, song(1)), {
        'seconds': 305.5,
        'plays': 1,
        'skips': 1,
        'completions': 1,
        'lastPlayed': 40,
        'kind': 'music',
      });
      // Time heard without a noted start still counts as one play.
      expect(_stats(l.recordListening(song(2), seconds: 3, now: 1), song(2))['plays'], 1);
      expect(identical(l.recordListening(song(1), now: 50), l), isTrue);
      final off = Library.fromJson({
        ...l.toJson(),
        'settings': {'personalization': false},
      });
      expect(identical(off.recordListening(song(1), seconds: 5, now: 50), off), isTrue);
    });

    test('5,000 songs at most, forgetting the one heard longest ago', () {
      final full = Library.fromJson({
        'version': 1,
        'playlists': <Json>[],
        'listeningStats': {
          for (var i = 0; i < 5000; i++)
            song(i).id: {'seconds': 1, 'plays': 1, 'skips': 0, 'completions': 0, 'lastPlayed': 100 + i, 'kind': 'music'},
        },
      });
      final next = full.recordListening(song(7000), seconds: 5, now: 9000);
      expect(object(next.toJson()['listeningStats']), hasLength(5000));
      expect(_stats(next, song(0)), isEmpty);
      expect(_stats(next, song(7000))['seconds'], 5);
    });
  });

  group('Recorder', () {
    late int now;
    late Library library;
    late ListeningRecorder recorder;
    setUp(() {
      now = 1000000;
      library = Library.empty();
      recorder = ListeningRecorder(
        (t, {seconds = 0, started = false, skipped = false, completed = false}) =>
            library = library.recordListening(
              t,
              seconds: seconds,
              started: started,
              skipped: skipped,
              completed: completed,
              now: now,
            ),
        now: () => now,
      );
    });
    void at(Track t, Phase phase, num seconds) => recorder.observe(
      PlaybackState(phase, t, Duration(milliseconds: (seconds * 1000).round()), null, true),
    );
    void play(Track t, int from, int to) {
      for (var s = from; s <= to; s++) {
        at(t, Phase.playing, s);
        if (s < to) now += 1000;
      }
    }

    test('counts sound, not loading, pauses or seeks', () {
      at(song(1), Phase.resolving, 0);
      now += 4000;
      play(song(1), 0, 7);
      at(song(1), Phase.paused, 7);
      now += 600000;
      at(song(1), Phase.paused, 100);
      play(song(1), 100, 103);
      at(song(1), Phase.playing, 160);
      play(song(1), 160, 162);
      now += 100;
      at(song(1), Phase.playing, 20);
      play(song(1), 20, 21);
      recorder.sample();
      final s = _stats(library, song(1));
      expect(s['seconds'], closeTo(7 + 3 + 2 + 1, .3));
      expect(s['plays'], 1);
    });

    test('Next is a skip, the end a completion, another song neither', () {
      play(song(1), 0, 8);
      recorder.finish(skipped: true);
      // Late news about the song that was left.
      at(song(1), Phase.playing, 8);
      at(song(2), Phase.resolving, 0);
      play(song(2), 0, 6);
      at(song(3), Phase.resolving, 0);
      play(song(3), 0, 180);
      at(song(3), Phase.ended, 180);
      at(song(3), Phase.ended, 180);
      // Repeating the song is a new play.
      at(song(3), Phase.resolving, 0);
      play(song(3), 0, 2);
      recorder.sample();
      expect(_stats(library, song(1)), containsPair('skips', 1));
      expect(_stats(library, song(1)), containsPair('plays', 1));
      expect(_stats(library, song(2))['seconds'], 6);
      expect(_stats(library, song(2))['skips'], 0);
      expect(_stats(library, song(2))['completions'], 0);
      expect(_stats(library, song(3))['completions'], 1);
      expect(_stats(library, song(3))['plays'], 2);
      expect(_stats(library, song(3))['seconds'], 182);
    });
  });

  group('AutoPlay taste', () {
    test('what is really heard moves an artist up, and skips take it back', () async {
      final q = Timeline([QueueEntry(song(1), id: 'now')]);
      final picker = Autoplay((_) async => [song(2), song(3), song(4), song(5)]);
      Future<String> first(Library l) async =>
          (await picker.load(q, l)).suggestions.first.track.id;
      expect(await first(Library.empty()), song(2).id);
      var heard = Library.empty();
      for (var i = 0; i < 6; i++) {
        heard = heard.recordListening(
          song(5), seconds: 180, started: true, completed: true, now: i + 1);
      }
      // Nothing was liked or synced: listening alone does it.
      expect(await first(heard), song(5).id);
      var skipped = heard;
      for (var i = 0; i < 30; i++) {
        skipped = skipped.recordListening(song(5), skipped: true, now: 10 + i);
      }
      expect(await first(skipped), song(2).id);
      final off = Library.fromJson({
        ...heard.toJson(),
        'settings': {'personalization': false},
      });
      expect(await first(off), song(2).id);
    });

    test('added songs steer: three suggestions stay, the rest follow anew', () async {
      QueueEntry old(int i) =>
          QueueEntry(song(i), id: 's$i', origin: Origin.autoplay, chain: song(1).id);
      final q = Timeline([
        entry(1),
        for (var i = 10; i < 18; i++) old(i),
      ]).enqueue(song(2));
      expect(q.anchor!.track.id, song(2).id);
      final seeds = <String>[];
      final next = await Autoplay((t) async {
        seeds.add(t.id);
        if (t.id == song(1).id) throw StateError('One radio may fail');
        return [for (var i = 14; i < 40; i++) song(i)];
      }).load(q, Library.empty(), steer: true);
      expect(seeds, containsAll([song(1).id, song(2).id]));
      expect(next.manual.single.track.id, song(2).id);
      expect(next.suggestions, hasLength(8));
      expect(next.suggestions.take(3).map((e) => e.queueId), ['s10', 's11', 's12']);
      expect(next.suggestions.skip(3).map((e) => e.track.id), [
        for (var i = 18; i < 23; i++) song(i).id,
      ]);
      expect(next.suggestions.every((e) => e.chain == song(2).id), isTrue);
      final none = await Autoplay((_) async => []).load(q, Library.empty(), steer: true);
      expect(none.suggestions, hasLength(8));
      expect(none.suggestions.every((e) => e.chain == song(2).id), isTrue);
    });
  });

  group('In the app', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('breeze-listen'));
    tearDown(() => dir.delete(recursive: true));

    /// Radio answers: 12 songs numbered from ten times the seed's number.
    final asked = <String>[];
    Object radio(Object? body) {
      final seed = '${object(body)['videoId']}';
      asked.add(seed);
      final from = int.parse(seed) * 10;
      return <String, Object?>{
        'contents': [
          for (var i = 0; i < 12; i++)
            {
              'playlistPanelVideoRenderer': {
                'title': {'runs': [{'text': 'Song ${from + i}'}]},
                'longBylineText': {'runs': [{'text': 'Artist ${from + i}'}]},
                'navigationEndpoint': {
                  'videoId': song(from + i).id,
                  'musicVideoType': 'MUSIC_VIDEO_TYPE_ATV',
                },
              },
            },
        ],
      };
    }

    void Function()? onPull;
    Json saved = {};
    (int, Object) sync(RequestOptions o) {
      if (o.method == 'GET') {
        onPull?.call();
        return (200, <String, Object?>{'revision': 0, 'document': <String, dynamic>{}});
      }
      saved = decodeObject(jsonEncode(object(o.data)['document']));
      return (200, <String, Object?>{'revision': 1, 'document': saved});
    }

    Future<DesktopBreeze> boot(Engine engine, {Vault? vault}) => DesktopBreeze.boot(
      dataDir: dir,
      engine: engine,
      executor: NativeDatabase(File('${dir.path}/breeze.db')),
      http: stub(
        (o) => o.uri.path.endsWith('/next')
            ? (200, radio(o.data))
            : o.uri.path.endsWith('sync/library')
            ? sync(o)
            : (404, <String, Object?>{}),
      ),
      extract: (id, token) async => [audio(id)],
      mediaControls: false,
      vault: vault ?? Vault(),
    );
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 200 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ok(), isTrue);
    }

    test('plays, skips and completions are saved and survive a restart', () async {
      final engine = Engine();
      var app = await boot(engine);
      await app.ui.playTrack(song(1), contextTracks: [song(1), song(2), song(3)]);
      await until(() => _stats(app.ui.library, song(1))['plays'] == 1);
      await app.ui.nextTrack();
      await until(() => _stats(app.ui.library, song(2))['plays'] == 1);
      engine.signals.add(AudioEvent(engine.generation, Signal.ended));
      await until(() => _stats(app.ui.library, song(3))['plays'] == 1);
      await app.ui.previousTrack();
      await app.dispose();
      app = await boot(Engine());
      final l = app.ui.library;
      expect(_stats(l, song(1))['skips'], 1);
      expect(_stats(l, song(1))['completions'], 0);
      expect(_stats(l, song(2))['skips'], 0);
      expect(_stats(l, song(2))['completions'], 1);
      expect(_stats(l, song(3))['skips'], 0);
      await app.dispose();
    });

    test('adding songs moves the suggestions on once, after a pause', () async {
      expect(Autoplay.steerDelay, const Duration(seconds: 10));
      Autoplay.steerDelay = const Duration(milliseconds: 250);
      addTearDown(() => Autoplay.steerDelay = const Duration(seconds: 10));
      final app = await boot(Engine()), ui = app.ui;
      List<String> suggested() => [for (final e in ui.timeline.suggestions) e.track.id];
      await ui.playTrack(song(5));
      await until(() => suggested().length == 8);
      final before = suggested();
      expect(before.first, song(50).id);
      asked.clear();
      ui.addToQueue(song(6));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      ui.addToQueue(song(7));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(asked, isEmpty, reason: 'each addition restarts the wait');
      expect(suggested(), before);
      await until(() => asked.isNotEmpty && !ui.timeline.loading);
      expect(asked.first, song(7).id);
      expect(asked, contains(song(6).id));
      expect(suggested(), hasLength(8));
      expect(suggested().take(3), before.take(3));
      expect(suggested().skip(3), isNot(contains(before[4])));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(asked.toSet(), hasLength(asked.length), reason: 'one change');

      // Reaching the suggestions sooner than that does not wait at all.
      Autoplay.steerDelay = const Duration(minutes: 1);
      asked.clear();
      ui.removeFromQueue(ui.timeline.manual.last.queueId);
      ui.removeFromQueue(ui.timeline.manual.last.queueId);
      ui.playNext(song(8));
      final kept = suggested().take(3).toList();
      await ui.nextTrack();
      await until(() => asked.contains(song(8).id) && !ui.timeline.loading);
      expect(suggested().take(3), kept);

      // Turning AutoPlay off forgets it.
      ui.toggleAutoplay();
      expect(suggested(), isEmpty);
      await app.dispose();
    });

    test('a song that ends during a sync is counted, and the sync works', () async {
      final engine = Engine(), app = await boot(engine, vault: _SignedIn());
      await app.ui.playTrack(song(1), contextTracks: [song(1), song(2)]);
      await until(() => _stats(app.ui.library, song(1))['plays'] == 1);
      onPull = () => engine.signals.add(AudioEvent(engine.generation, Signal.ended));
      await app.syncLibrary();
      expect(object(saved['listeningStats'])[song(1).id], containsPair('plays', 1));
      await until(() => _stats(app.ui.library, song(2))['plays'] == 1);
      expect(_stats(app.ui.library, song(1))['completions'], 1);
      expect(rows(app.ui.library.toJson()['history']).first['id'], song(2).id);
      await app.dispose();
    });

    test('songs an Echo played reach the account by themselves', () async {
      DesktopBreeze.elsewhereSyncDelay = const Duration(milliseconds: 50);
      addTearDown(
        () => DesktopBreeze.elsewhereSyncDelay = const Duration(minutes: 1),
      );
      saved = {};
      onPull = null;
      final app = await boot(Engine(), vault: _SignedIn());
      app.heardElsewhere(song(3), started: true);
      app.ui.setCloudUser({'id': 'u'});
      app.ui.setCloudUser({'id': 'gus'});
      app
        ..heardElsewhere(song(4), started: true)
        ..heardElsewhere(song(4), seconds: 90, completed: true);
      await until(() => object(saved['listeningStats']).containsKey(song(4).id));
      expect(
        object(saved['listeningStats'])[song(4).id],
        allOf(containsPair('plays', 1), containsPair('seconds', 90.0)),
      );
      expect(rows(object(saved['history'])['items']).first['id'], song(4).id);
      await app.dispose();
    });

    test('two devices end up with the same counts', () async {
      final db = BreezeDb(NativeDatabase.memory()), other = BreezeDb(NativeDatabase.memory());
      addTearDown(db.close);
      addTearDown(other.close);
      final cloud = _Cloud();
      await db.saveLibrary(
        Library.empty().recordListening(song(1), seconds: 60, started: true, skipped: true, now: 500),
      );
      await LibrarySync(cloud, db).sync(1000);
      final there = await LibrarySync(cloud, other).sync(2000);
      expect(_stats(there, song(1)), {
        'seconds': 60, 'plays': 1, 'skips': 1, 'completions': 0, 'lastPlayed': 500, 'kind': 'music',
      });
      await other.saveLibrary(
        there.recordListening(song(1), seconds: 30, started: true, completed: true, now: 3000),
      );
      await LibrarySync(cloud, other).sync(4000);
      final back = await LibrarySync(cloud, db).sync(5000);
      expect(_stats(back, song(1)), {
        'seconds': 90, 'plays': 2, 'skips': 1, 'completions': 1, 'lastPlayed': 3000, 'kind': 'music',
      });
      // The same counts, seen by the exported profile format.
      final profile = Profile.empty().capture(back, 'phone');
      expect(_stats(profile.apply(Library.empty()), song(1))['plays'], 2);
    });
  });
}
