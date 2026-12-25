import 'dart:async';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

void main() {
  test(
    'Timeline keeps duplicate occurrences, history anchor, selection and sections',
    () {
      final q = Timeline([
        entry(0),
        entry(1),
        entry(1),
        entry(0, origin: Origin.autoplay),
        entry(2, origin: Origin.autoplay),
      ], index: 1);
      expect(q.entries, hasLength(4));
      expect(q.entries.map((e) => e.queueId).toSet(), hasLength(4));
      expect(q.tail, Tail.mixed);
      expect(q.jumpToCurrent(), 1);
      final next = q.select('q2');
      expect(next.history.map((e) => e.track.id), [song(0).id, song(1).id]);
      expect(next.current!.track.id, song(2).id);
      expect(next.upcoming.single.track.id, song(1).id);
      expect(next.clearHistory().jumpToCurrent(), 0);
      expect(next.select('q0').current!.queueId, 'q0');
      expect(() => next.remove('q2'), throwsStateError);
      expect(() => next.select('stale'), throwsStateError);
    },
  );
  test('Short queues show empty, loading and labeled AutoPlay states', () {
    final q = Timeline([entry(0)], autoplay: false);
    expect(q.tail, Tail.empty);
    expect(q.label, contains('∞'));
    expect(q.update(autoplay: true, loading: true).tail, Tail.loading);
    expect(Timeline([]).jumpToCurrent(), isNull);
    final auto = Timeline([
      entry(0),
      entry(1, origin: Origin.autoplay),
      entry(2, origin: Origin.autoplay),
    ]);
    expect(auto.label, 'Continue Playing · AutoPlaying similar music');
    final edited = auto.enqueue(song(3)).move('q2', promote: true);
    expect(edited.manual.last.queueId, 'q2');
    expect(edited.suggestions.single.queueId, 'q1');
    expect(edited.enqueue(song(1), next: true).suggestions, isEmpty);
    expect(edited.clearUpcoming().entries, hasLength(1));
  });
  test(
    'Radio excludes history, videos, hides and dislikes and keeps manual anchor',
    () async {
      final q = Timeline([
        entry(1),
        entry(2),
        entry(3, origin: Origin.manual),
      ], index: 1);
      final library = Library.empty()
          .hide(song(4).id, 1)
          .react(song(5), Reaction.dislike);
      final picker = Autoplay(
        (track) async => [
          song(1),
          song(3),
          song(4),
          song(5),
          song(6, audio: false),
          song(7),
          song(7),
        ],
      );
      expect(picker.seeds(q).first.id, song(3).id);
      final result = await picker.load(q, library);
      expect(result.suggestions.single.track.id, song(7).id);
      expect(result.suggestions.single.chain, song(3).id);
    },
  );
  test(
    'Skip cancels pending lookups and ignores stale success, failure and events',
    () async {
      final engine = Engine(),
          pending = List.generate(3, (_) => Completer<List<Json>>()),
          tokens = <CancelToken>[];
      final player = Player(
        engine,
        StreamResolver((id, token) {
          tokens.add(token);
          return pending[int.parse(id)].future;
        }),
      );
      addTearDown(player.dispose);
      final a = player.load(song(0)),
          b = player.load(song(1)),
          c = player.load(song(2));
      await player.seek(const Duration(seconds: 12));
      pending[2].complete([audio('new')]);
      await c;
      pending[0].complete([audio('old')]);
      pending[1].completeError(StateError('stale failure'));
      await Future.wait([a, b]);
      engine.signals.add(const AudioEvent(1, Signal.ended));
      expect(tokens.map((t) => t.isCancelled), [true, true, false]);
      expect(engine.log, [
        'stop',
        'open https://audio.example/new 0',
        'seek 12',
        'play',
      ]);
      expect(player.state.phase, Phase.playing);
      await player.seek(const Duration(seconds: 200));
      expect(player.state.position.inSeconds, 180);
    },
  );
  test('A refused link is asked for again before giving up', () {
    fakeAsync((time) {
      var asked = 0, refuse = 1;
      final player = Player(
        Engine(),
        StreamResolver((id, t) async {
          if (asked++ < refuse) throw StateError('HTTP 403');
          return [audio(id)];
        }),
      );
      unawaited(player.load(song(0)));
      time.elapse(const Duration(seconds: 3));
      expect(asked, 2);
      expect(player.state.phase, Phase.playing);
      refuse = 100;
      asked = 0;
      unawaited(player.load(song(1)));
      time.elapse(const Duration(seconds: 10));
      expect(asked, 3, reason: 'not for ever');
      expect(player.state.phase, Phase.failed);
      unawaited(player.dispose());
      time.flushMicrotasks();
    });
  });
  test(
    'No progress triggers bounded refresh at last position and pause suppresses retries',
    () {
      fakeAsync((time) {
        final engine = Engine(),
            player = Player(
              engine,
              StreamResolver((id, t) async => [audio(id)]),
            );
        unawaited(player.load(song(0)));
        time.flushMicrotasks();
        engine.signals.add(
          AudioEvent(
            engine.generation,
            Signal.position,
            const Duration(seconds: 7),
          ),
        );
        engine.signals.add(AudioEvent(engine.generation, Signal.buffering));
        time.elapse(const Duration(seconds: 10));
        expect(engine.generation, 2);
        expect(engine.log, contains('seek 7'));
        unawaited(player.setPlaying(false));
        time.elapse(const Duration(minutes: 1));
        expect(engine.generation, 2);
        unawaited(player.setPlaying(true));
        time.elapse(const Duration(seconds: 21));
        expect(player.state.phase, Phase.failed);
        expect(engine.generation, 3);
        unawaited(player.dispose());
        time.flushMicrotasks();
      });
    },
  );
  test('Crossfade and both sleep modes reach the audio adapter', () {
    fakeAsync((time) {
      final engine = Engine(),
          player = Player(engine, StreamResolver((id, t) async => [audio(id)]))
            ..crossfade = const Duration(seconds: 4);
      unawaited(player.load(song(1)));
      time.flushMicrotasks();
      unawaited(player.load(song(2)));
      time.flushMicrotasks();
      expect(engine.log, contains('open https://audio.example/00000000002 4'));
      player.sleep(after: const Duration(seconds: 3));
      time.elapse(const Duration(seconds: 4));
      expect(player.state.phase, Phase.paused);
      unawaited(player.setPlaying(true));
      time.flushMicrotasks();
      player.sleep(endOfTrack: true);
      engine.signals.add(AudioEvent(engine.generation, Signal.ended));
      expect(player.state.phase, Phase.paused);
      unawaited(player.dispose());
      time.flushMicrotasks();
    });
  });
  test(
    'Riverpod keeps search and ignores slow suggestions after replacement',
    () async {
      final engine = Engine(),
          container = ProviderContainer(
            overrides: [
              engineProvider.overrideWithValue(engine),
              resolverProvider.overrideWithValue(
                StreamResolver((id, t) async => [audio(id)]),
              ),
            ],
          );
      addTearDown(container.dispose);
      const search = SearchState(
        query: '  Forró ',
        scope: Scope.library,
        scroll: 371.5,
        selection: 's',
        rowOffsets: {'albums': 33},
      );
      container.read(searchProvider.notifier).preserve(search);
      final controller = container.read(queueProvider.notifier)
        ..replace(Timeline([entry(0), entry(1)]));
      final pending = Completer<List<Track>>();
      final waiting = controller.suggest(
        Autoplay((_) => pending.future),
        Library.empty(),
      );
      expect(container.read(queueProvider).loading, isTrue);
      controller.replace(Timeline([entry(2), entry(3)]));
      await controller.next();
      pending.complete([song(5)]);
      await waiting;
      expect(container.read(queueProvider).current!.queueId, 'q3');
      expect(container.read(queueProvider).suggestions, isEmpty);
      expect(container.read(searchProvider), same(search));
    },
  );
  test(
    'A stuck seek recovers after the short seek watchdog at the seek target',
    () {
      fakeAsync((time) {
        final engine = Engine(),
            player = Player(
              engine,
              StreamResolver((id, t) async => [audio(id)]),
            );
        unawaited(player.load(song(0)));
        time.flushMicrotasks();
        engine.signals.add(
          AudioEvent(engine.generation, Signal.position, const Duration(seconds: 3)),
        );
        unawaited(player.seek(const Duration(seconds: 150)));
        time.elapse(const Duration(seconds: 3));
        expect(engine.generation, 1);
        time.elapse(const Duration(seconds: 2));
        expect(engine.generation, 2);
        expect(engine.log.last, 'play');
        expect(engine.log, contains('seek 150'));
        // Progress after recovery restores the full retry budget.
        engine.signals.add(
          AudioEvent(engine.generation, Signal.position, const Duration(seconds: 151)),
        );
        unawaited(player.seek(const Duration(seconds: 170)));
        time.elapse(const Duration(seconds: 5));
        expect(engine.generation, 3);
        expect(player.state.phase, isNot(Phase.failed));
        unawaited(player.dispose());
        time.flushMicrotasks();
      });
    },
  );
}
