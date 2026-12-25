import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/unified_queue_view.dart';
import 'package:breeze_next/ui/i18n/pt_br.dart';
import 'package:breeze_next/ui/i18n/pt_br_extras.dart';
import 'package:breeze_next/ui/state/breeze_scope.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

Timeline _mixed() => Timeline([
  entry(1),
  entry(2),
  entry(3, origin: Origin.manual),
  entry(4, origin: Origin.autoplay),
  entry(5, origin: Origin.autoplay),
]);
String _ids(Timeline q) => q.entries.map((e) => e.queueId).join(' ');

(ProviderContainer, BreezeUiController) _make(Library library) {
  final container = ProviderContainer(
    overrides: [
      engineProvider.overrideWithValue(Engine()),
      dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
      clientVersionProvider.overrideWithValue('1'),
      resolverProvider.overrideWithValue(
        StreamResolver((id, token) async => [audio(id)]),
      ),
    ],
  );
  final ui = BreezeUiController(container, initialLibrary: library);
  addTearDown(() {
    ui.dispose();
    container.dispose();
  });
  return (container, ui);
}

Library _library([Json more = const {}]) => Library.fromJson({
  'version': 1,
  'playlists': [
    {
      'id': 'p',
      'name': 'P',
      'tracks': [
        {...song(1).toJson(), 'title': 'Zebra', 'artist': 'Björk'},
        {...song(2).toJson(), 'title': 'água', 'artist': 'Zeca'},
        {...song(3).toJson(), 'title': 'Alma', 'artist': 'Bjork'},
      ],
    },
  ],
  'history': [song(8).toJson()],
  'knownTracks': [song(8).toJson(), song(9).toJson()],
  'reactions': {song(8).id: 'like', song(9).id: 'dislike'},
  'listeningStats': {
    song(8).id: {'seconds': 500, 'plays': 3, 'lastPlayed': 1000, 'kind': 'music'},
  },
  'searchHistory': {
    'music': ['jazz'],
  },
  ...more,
});

void main() {
  test('an upcoming song goes where it is dropped', () {
    final q = _mixed();
    expect(_ids(q.place('q3', before: 'q2')), 'q1 q3 q2 q4 q5');
    expect(_ids(q.place('q2', before: 'q4')), 'q1 q3 q2 q4 q5');
    expect(_ids(q.place('q4')), 'q1 q2 q3 q5 q4');
    expect(q.place('q4').entries.last.origin, Origin.autoplay);
    // A chosen song stays in front of the suggestions that follow it.
    expect(_ids(q.place('q2')), 'q1 q3 q2 q4 q5');
    expect(_ids(q.place('q2', before: 'q5')), 'q1 q3 q2 q4 q5');
    // A suggestion dropped among chosen songs is a chosen song.
    final picked = q.place('q5', before: 'q3');
    expect(_ids(picked), 'q1 q2 q5 q3 q4');
    expect(picked.entries[2].origin, Origin.manual);
    expect(() => q.place('q1', before: 'q3'), throwsStateError);
    expect(() => q.place('q3', before: 'q1'), throwsStateError);
    expect(() => q.place('gone'), throwsStateError);
  });

  test('edits from other devices do the same', () {
    final q = _mixed();
    expect(
      _ids(q.edited({'action': 'move', 'queueId': 'q3', 'beforeId': 'q2'})),
      'q1 q3 q2 q4 q5',
    );
    final more = q.edited({
      'action': 'playNext',
      'tracks': [entry(6).toJson(), entry(7).toJson(), entry(3).toJson()],
    });
    expect(_ids(more), 'q1 q6 q7 q2 q3 q4 q5');
    expect(_ids(q.edited({'action': 'clear'})), 'q1');
    expect(_ids(q.edited({'action': 'dance'})), _ids(q));
  });

  test('clearing forgets on every device and keeps the rest', () {
    final before = _library();
    final base = cloudDocument(before, 2000);
    final cleared = before.clear(listening: true, searches: true, now: 5000);
    expect(cleared.history, isEmpty);
    expect(cleared.reaction(song(8).id), Reaction.like);
    expect(cleared.reaction(song(9).id), Reaction.dislike);
    expect(cleared.playlists.single.tracks, hasLength(3));
    // The account still has the old history; it does not come back.
    final merged = applyCloud(
      cleared,
      mergeCloud(cloudDocument(cleared, 5001, baseline: base), base),
    ).toJson();
    expect(merged['history'], isEmpty);
    expect(merged['listeningStats'], isEmpty);
    expect(object(merged['searchHistory'])['music'], isEmpty);
    expect(
      before.clear(dislikes: true, now: 1).reaction(song(9).id),
      isNull,
    );
  });

  test('interests and the adventurous setting shape suggestions', () {
    var l = _library().withInterests(
      genres: ['jazz', 'mpb'],
      artists: [' Artist 5 ', 'artist 5', ''],
    );
    expect(l.interests('artists'), ['artist 5']);
    expect(interestQueries(l, day: 0), hasLength(3));
    expect(interestQueries(l.withSetting('personalization', false), day: 0), isEmpty);
    expect(interestQueries(_library(), day: 3), isEmpty);
    final songs = [song(4), song(5), song(6), song(8)];
    List<String> order(Library l) =>
        [for (final t in suggestionOrder(songs, l)) t.title];
    expect(order(l), ['Song 4', 'Song 5', 'Song 6', 'Song 8']);
    expect(order(l.withSetting('discovery', 'familiar')).take(2), ['Song 5', 'Song 8']);
    expect(order(l.withSetting('discovery', 'discover')).take(2), ['Song 4', 'Song 6']);
    expect(order(l.withSetting('allowRepeats', false)), isNot(contains('Song 8')));
    // Kept for the other devices.
    final synced = applyCloud(Library.empty(), cloudDocument(l, 10));
    expect(synced.interests('genres'), ['jazz', 'mpb']);
    expect(
      [
        for (final g in interestGenres)
          if (!portugueseTable.containsKey(g.label) &&
              !extrasPortuguese.containsKey(g.label))
            g.label,
      ],
      // The same in both languages.
      const [
        'Instrumental', 'Blues', 'K-Pop', 'J-Pop', 'Samba & pagode', 'MPB', //
        'Sertanejo', 'Axé', 'Cumbia', 'Tango', 'Flamenco', 'Amapiano', 'Fado',
      ],
    );
  });

  test('a playlist sorts by title or artist and back', () {
    final (_, ui) = _make(_library());
    final tracks = ui.library.playlists.single.tracks;
    List<String> titles() => [for (final t in ui.sortSongs(tracks)) t.title];
    expect(titles(), ['Zebra', 'água', 'Alma']);
    ui.setSongSort(SongSort.title);
    expect(titles(), ['água', 'Alma', 'Zebra']);
    ui.setSongSort(SongSort.artist);
    expect(titles(), ['Alma', 'Zebra', 'água']);
    ui.setSongSort(SongSort.custom);
    expect(titles(), ['Zebra', 'água', 'Alma']);
  });

  testWidgets('dragging a row changes the order; a tap still plays', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (container, ui) = _make(_library());
    container.read(queueProvider.notifier).replace(_mixed());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ui,
            builder: (_, _) => BreezeScope(
              controller: ui,
              child: const UnifiedQueueView(loadNetworkImage: false),
            ),
          ),
        ),
      ),
    );
    Finder handle(String id) => find.byKey(ValueKey('queue-drag-$id'));
    final drag = await tester.startGesture(tester.getCenter(handle('q3')));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 8; i++) {
      await drag.moveBy(const Offset(0, -8));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(_ids(ui.timeline), 'q1 q3 q2 q4 q5');
    expect(
      tester.getTopLeft(handle('q3')).dy,
      lessThan(tester.getTopLeft(handle('q2')).dy),
    );

    // With a remote: one place at a time.
    expect(ui.canNudge('q3', up: true), isFalse);
    expect(ui.canNudge('q2', up: false), isFalse);
    ui.nudgeInQueue('q3', up: false);
    expect(_ids(ui.timeline), 'q1 q2 q3 q4 q5');
    ui.nudgeInQueue('q5', up: true);
    expect(_ids(ui.timeline), 'q1 q2 q3 q5 q4');
    await tester.pump(const Duration(seconds: 4));
  });
}
