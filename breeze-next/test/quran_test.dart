import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:breeze_next/ui/components/quran_reader.dart';
import 'package:breeze_next/ui/i18n/i18n.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart' show ProviderContainer;
import 'support.dart';

final _file = File('assets/quran/quran-uthmani.txt');
final _arabic = _file.readAsStringSync();
Surah _surah(int n) => surahs[n - 1];
Reciter _by(String id) => reciterById(id)!;

/// Two seconds a verse, each word equally long, after five of Bismillah.
Json _words(int surah) => {
  'data': {
    'surah': surah,
    'words': [
      for (final v in uthmaniVerses(_arabic, surah))
        if (v.number > 0)
          for (var w = 0; w < v.words.length; w++)
            [
              v.number,
              w + 1,
              5000 + (v.number - 1) * 2000 + w * 1800 ~/ v.words.length,
              5000 + (v.number - 1) * 2000 + (w + 1) * 1800 ~/ v.words.length,
              1,
            ],
    ],
  },
};
Json _ayahs = {
  'data': {
    'ayahs': [
      [0, 500, 4500],
      [1, 5000, 6800],
    ],
  },
};
Json _published(int surah) => {
  'result': [
    for (var v = 1; v <= _surah(surah).verses; v++)
      {
        'sura': '$surah',
        'aya': '$v',
        'translation': v == 1 ? 'Meaning 1[7] here.' : 'Meaning $v.',
        'footnotes': v == 1 ? '[7] A note.' : '',
      },
  ],
};

/// Every verse romanized with as many words as the Arabic has.
final _romanized = [
  for (final s in surahs)
    for (final v in uthmaniVerses(_arabic, s.number))
      if (v.number > 0)
        '${s.number}|${v.number}|${[for (var i = 1; i <= v.words.length; i++) 'r<u>$i</U>'].join(' ')}',
].join('\n');

QuranPage _page(int surah, {bool timed = true}) => QuranPage(
  _surah(surah),
  uthmaniVerses(_arabic, surah),
  readings: {
    ...tanzilVerses(_romanized, surah),
    if (hasOpening(surah)) 0: 'opening',
  },
  translation: parseTranslation(
    _published(surah),
    _surah(surah),
    by: 'Someone',
    version: '1.2',
  ),
  opening: (text: 'In the name[2]', notes: '[2] Of the opening.'),
  times: timed ? parseTimes(_words(surah), _ayahs, _surah(surah)) : null,
  complete: true,
);

class _Shelf extends QuranClient {
  final asked = <String>[];
  _Shelf() : super(Dio(), Directory('nowhere'), () async => _arabic);
  @override
  Stream<QuranPage> open(Surah surah, String language, {String? code}) {
    asked.add('${surah.number} $language $code');
    return Stream.value(_page(surah.number, timed: code != null));
  }
}

class _Resolver implements SourceResolver {
  @override
  Future<AudioSource> resolve(
    Track track,
    Quality quality,
    CancelToken token, {
    bool refresh = false,
  }) async => AudioSource(Uri.parse('https://audio.example/${track.id}'));
}

class _Broken extends Engine {
  @override
  Future<void> open(
    AudioSource source,
    int generation,
    CancelToken token, {
    required Duration crossfade,
  }) async => throw StateError('gone');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('the text', () {
    test('is Tanzil’s, unchanged, with its notice', () {
      expect(
        sha256.convert(_file.readAsBytesSync()).toString(),
        'bf4f57b968d03f4131c070b1e285da9be0e0a108a21c910e872801ca273312c8',
      );
      expect(
        _arabic,
        contains('PLEASE DO NOT REMOVE OR CHANGE THIS COPYRIGHT'),
      );
      expect(
        File('assets/quran/AmiriQuran-OFL.txt').readAsStringSync(),
        contains('SIL OPEN FONT LICENSE Version 1.1'),
      );
    });

    test('has every verse, and nothing gets lost on the way to the screen', () {
      var total = 0;
      for (final s in surahs) {
        final raw = tanzilVerses(_arabic, s.number);
        final shown = uthmaniVerses(_arabic, s.number);
        expect(raw.length, s.verses, reason: s.name);
        expect(raw.keys, List.generate(s.verses, (i) => i + 1));
        expect(
          shown.map((v) => v.words.join(' ')).join(' '),
          raw.values.join(' '),
          reason: s.name,
        );
        total += s.verses;
      }
      expect(total, 6236);
    });

    test('the Bismillah has its own line, but in two surahs', () {
      final fatihah = uthmaniVerses(_arabic, 1),
          tawbah = uthmaniVerses(_arabic, 9);
      expect(fatihah.first.number, 1);
      expect(fatihah.first.words, hasLength(4));
      expect(tawbah.first.number, 1);
      expect(tawbah.first.arabic, tanzilVerses(_arabic, 9)[1]);
      expect(tawbah.first.words.first, isNot(fatihah.first.words.first));
      final openings = [
        for (final s in surahs)
          if (hasOpening(s.number)) uthmaniVerses(_arabic, s.number).first,
      ];
      expect(openings, hasLength(112));
      for (final o in openings) {
        expect(o.number, 0);
        // The first word is written in two ways.
        expect(o.words.skip(1), fatihah.first.words.skip(1));
      }
    });

    test('a romanized line keeps its letters and its marks', () {
      final words = readingWords('Wa<b> al</B>nn<u>a</U>s<b>i</b>');
      expect(words, hasLength(2));
      expect(words[0].single, (text: 'Wa', underline: false, bold: false));
      expect(words[1].map((p) => p.text).join(), 'alnnasi');
      expect(words[1][2], (text: 'a', underline: true, bold: false));
      expect(words[1].last, (text: 'i', underline: false, bold: true));
      final other = readingWords('yan<i><u>th</u></i>uroona ill<u>a</u>');
      expect(
        other.map((w) => w.map((p) => p.text).join()),
        ['yanthuroona', 'illa'],
      );
      expect(other[0][1], (text: 'th', underline: true, bold: false));
    });
  });

  test('romanized words pair with the Arabic, also where it joins two', () {
    List<int>? pair(String arabic, String reading) =>
        pairWords(arabic.split(' '), readingWords(reading));
    final verse = tanzilVerses(_arabic, 2)[21]!;
    expect(
      pair(
        verse,
        'Y<u>a</u> ayyuh<u>a</u> alnn<u>a</u>su oAAbudoo rabbakumu alla<u>th</u>ee '
        'khalaqakum wa<b>a</b>lla<u>th</u>eena min qablikum laAAallakum tattaqoon<b>a</b>',
      ),
      [1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
    );
    expect(pair(tanzilVerses(_arabic, 112)[2]!, 'Allahu alssamadu'), [1, 2]);
    // Nothing is guessed.
    expect(pair(tanzilVerses(_arabic, 112)[2]!, 'one two three'), isNull);
    expect(pair(tanzilVerses(_arabic, 112)[2]!, 'one'), isNull);
    expect(pair(verse, 'Ya'), isNull);
  });

  group('a recitation', () {
    test('is kept as an episode every version can read', () {
      final track = recitationOf(_surah(112), _by('maher'));
      expect(track.kind, 'quran');
      expect(
        track.url,
        'https://cdn.mp3quran.net/audio/maher-muaiqly/r1/112.mp3',
      );
      expect(track.recitation, (code: 'maher-muaiqly/r1', surah: 112));
      final json = track.toJson();
      expect((json['source'], json['kind']), ('podcast', 'podcasts'));
      final again = Track.fromJson(json);
      expect((again.id, again.kind), (track.id, 'quran'));
      expect(again.recitation, track.recitation);
      final library = Library.empty()
          .recordPlay(track)
          .react(track, Reaction.like);
      expect(Library.fromJson(library.toJson()).history.single.kind, 'quran');
    });

    test('every reciter has an own recording of every surah', () {
      final all = [for (final r in reciters) ...recitationsBy(r)];
      expect({for (final t in all) t.id}, hasLength(1140));
      expect(all.every((t) => t.recitation != null), isTrue);
    });

    test('videos and podcasts are not taken for one', () {
      final video = Track.fromJson({...song(1).toJson(), 'kind': 'quran'});
      expect(video.kind, 'quran');
      expect(video.recitation, isNull);
      final episode = recitationOf(_surah(1), _by('husary')).toJson();
      const feed = 'https://radio.example/feed';
      final other = Track.fromJson({
        ...episode,
        'id': 'pod-${mediaHash('$feed\nx')}',
        'podcast': {
          ...object(episode['podcast']),
          'feedUrl': feed,
          'feedId': 'feed-${mediaHash(feed)}',
          'guid': 'x',
        },
      });
      expect((other.kind, other.recitation), ('podcasts', null));
    });
  });

  group('the times', () {
    test('tell verse and word, also when words are said again', () {
      final times = parseTimes(
        {
          'data': {
            'words': [
              [1, 1, 3000, 3400, 1],
              [1, 2, 3400, 4000, 1],
              [1, 1, 6000, 6400, 2],
              [1, 2, 6400, 7000, 2],
              [2, 1, 7100, 8000, 1],
            ],
          },
        },
        {
          'data': {
            'ayahs': [
              [-1, 100, 900],
              [0, 1000, 2900],
              [1, 3000, 7000],
            ],
          },
        },
        _surah(112),
      )!;
      expect(
        [
          for (final t in [0, 1000, 3000, 5000, 6100, 7100]) times.verseAt(t),
        ],
        [-1, 0, 1, 1, 1, 2],
      );
      expect(
        [
          for (final t in [1000, 3100, 3900, 5000, 6100, 6500]) times.wordAt(t),
        ],
        [0, 1, 2, 0, 1, 2],
      );
      expect(
        (times.startOf(0), times.startOf(1), times.startOf(2)),
        (1000, 3000, 7100),
      );
      expect(times.startOf(3), isNull);
      expect(times.fits(1, 2), isTrue);
      expect(times.fits(1, 3), isFalse);
    });

    test('nonsense is refused whole', () {
      for (final words in <Object?>[
        null,
        'x',
        <Object>[],
        [
          [5, 1, 0, 10],
        ],
        [
          [1, 1, 20, 10],
        ],
        [
          ['1', 1, 0, 10],
        ],
      ]) {
        expect(
          parseTimes(
            {
              'data': {'words': words},
            },
            null,
            _surah(112),
          ),
          isNull,
          reason: '$words',
        );
      }
      final short = _published(112);
      (short['result'] as List).removeLast();
      expect(parseTranslation(short, _surah(112), by: '', version: ''), isNull);
    });
  });

  group('finding it', () {
    late Directory dir;
    late List<Uri> asked;
    var online = true;
    var clock = 0;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('breeze-quran-');
      asked = [];
      online = true;
      clock = 1000;
    });
    tearDown(() => dir.delete(recursive: true));

    QuranClient client() => QuranClient(
      stub((r) {
        asked.add(r.uri);
        final path = r.uri.path, number = int.tryParse(r.uri.pathSegments.last);
        if (!online) throw StateError('offline');
        return switch (r.uri.host) {
          'tanzil.net' => (200, _romanized),
          'quranenc.com' when path.endsWith('list') => (
            200,
            jsonEncode({
              'translations': [
                {'key': 'english_saheeh', 'version': '1.1.2'},
                {'key': 'portuguese_nasr', 'version': '1.4.1'},
              ],
            }),
          ),
          'quranenc.com' => (200, jsonEncode(_published(number!))),
          _ when path.endsWith('word-timings') => (
            200,
            jsonEncode(_words(112)),
          ),
          _ => (200, jsonEncode(_ayahs)),
        };
      }),
      dir,
      () async => _arabic,
      now: () => clock,
    );

    test(
      'the Arabic comes first, the rest fills in, and all is kept',
      () async {
        final pages = await client()
            .open(_surah(112), 'pt-BR', code: 'saud-shuraim/r1')
            .toList();
        expect(pages.first.verses, hasLength(5));
        expect(pages.first.readings, isEmpty);
        final page = pages.last;
        expect(page.complete, isTrue);
        expect(page.readings.keys, unorderedEquals([0, 1, 2, 3, 4]));
        expect(
          (page.translation!.by, page.translation!.version),
          ('Helmi Nasr', '1.4.1'),
        );
        expect(page.opening, (
          text: 'Meaning 1[7] here.',
          notes: '[7] A note.',
        ));
        expect(page.times!.opening, 500);
        expect(
          {for (final u in asked) u.host},
          {'tanzil.net', 'quranenc.com', 'api.mp3quran.net'},
          reason: 'no machine translates or romanizes this',
        );

        online = false;
        asked.clear();
        final later = await client()
            .open(_surah(112), 'pt-BR', code: 'saud-shuraim/r1')
            .last;
        expect(asked, isEmpty);
        expect(later.times!.words, hasLength(page.times!.words.length));
        expect(later.translation!.version, '1.4.1');
        expect(later.readings, page.readings);
      },
    );

    test(
      'without a connection only the Arabic shows, later it is asked again',
      () async {
        online = false;
        final quran = client();
        final page = await quran.open(_surah(2), 'en', code: 'x/r1').last;
        expect(page.verses, hasLength(287));
        expect(page.readings, isEmpty);
        expect((page.translation, page.times), (null, null));
        expect(page.opening.text, isEmpty);
        online = true;
        expect(
          (await quran.translation(_surah(2), 'en'))!.by,
          'Saheeh International',
        );
      },
    );

    test('an old copy shows at once and is replaced for next time', () async {
      await client().translation(_surah(112), 'en');
      clock += 8 * Duration.millisecondsPerDay;
      asked.clear();
      final quran = client();
      expect(await quran.translation(_surah(112), 'en'), isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(asked, isNotEmpty);
      asked.clear();
      await client().translation(_surah(112), 'en');
      expect(asked, isEmpty);
    });
  });

  test('Breeze knows where a recitation stopped, and goes on there', () async {
    final dir = await Directory.systemTemp.createTemp('breeze-quran-');
    final engine = Engine();
    final app = await DesktopBreeze.boot(
      dataDir: dir,
      engine: engine,
      executor: NativeDatabase.memory(),
      http: stub((_) => (404, '')),
      extract: (_, _) async => [],
      mediaControls: false,
    );
    final ui = app.ui..quran = _Shelf();
    void at(Signal signal, [int ms = 0]) => engine.signals.add(
      AudioEvent(engine.generation, signal, Duration(milliseconds: ms)),
    );
    Future<void> start(Future<void> play) async {
      await play;
      final before = engine.log.length;
      for (var i = 0; i < 100 && !engine.log.any((l) => l.startsWith('open')); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(before, greaterThanOrEqualTo(0));
      at(Signal.ready);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }

    final husary = recitationsBy(_by('husary'));
    await start(ui.playTrack(husary[111], contextTracks: husary));
    expect(ui.quranStop, isNull);
    at(Signal.position, 7000);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(ui.quranStop!.track.id, husary[111].id);
    expect(ui.quranStop!.at, const Duration(seconds: 7));

    // It outlives the app, and is not music.
    ui.applySettings(decodeObject(jsonEncode(ui.settingsJson)));
    expect(ui.quranStop!.at, const Duration(seconds: 7));
    expect(ui.library.history.map((t) => t.id), contains(husary[111].id));
    expect(ui.recentMusic, isEmpty);
    expect(ui.recentPodcasts, isEmpty);

    engine.log.clear();
    await ui.continueQuran();
    expect(ui.currentTrack!.id, husary[111].id);
    expect(ui.timeline.entries, hasLength(114));
    for (var i = 0; i < 100 && !engine.log.contains('seek 7'); i++) {
      if (engine.log.any((l) => l.startsWith('open'))) at(Signal.ready);
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(app.player.state.position, const Duration(seconds: 7));
    await app.dispose();
    await dir.delete(recursive: true);
  });

  test('a recitation that fails is not replaced by another surah', () async {
    final dir = await Directory.systemTemp.createTemp('breeze-quran-');
    final app = await DesktopBreeze.boot(
      dataDir: dir,
      engine: _Broken(),
      executor: NativeDatabase.memory(),
      http: stub((_) => (404, '')),
      extract: (_, _) async => [],
      mediaControls: false,
    );
    app.online = () async => true;
    final husary = recitationsBy(_by('husary'));
    await app.ui.playTrack(husary[111], contextTracks: husary);
    for (var i = 0; i < 200 && app.ui.toast == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(app.ui.toast, startsWith('This could not be played'));
    expect(app.ui.currentTrack!.title, 'Al-Ikhlas');
    await app.dispose();
    await dir.delete(recursive: true);
  });

  group('the reader', () {
    late Engine engine;
    late BreezeUiController ui;
    late _Shelf shelf;

    Finder key(String k) => find.byKey(ValueKey(k));

    Future<void> open(WidgetTester tester, Track track) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      engine = Engine();
      final db = BreezeDb(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(engine),
          dbProvider.overrideWithValue(db),
          resolverProvider.overrideWithValue(_Resolver()),
        ],
      );
      ui = BreezeUiController(container)..quran = shelf = _Shelf();
      addTearDown(() async {
        ui.dispose();
        container.dispose();
        await db.close();
      });
      await ui.playTrack(track);
      await tester.pumpWidget(
        MaterialApp(
          home: BreezeScope(
            controller: ui,
            child: const Scaffold(body: SyncedLyricsView(compact: true)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    /// Where the player says it is.
    Future<void> at(WidgetTester tester, int ms) async {
      engine.signals.add(
        AudioEvent(
          engine.generation,
          Signal.position,
          Duration(milliseconds: ms),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    /// The words of a line in the accent colour.
    String lit(WidgetTester tester, String line) {
      final out = StringBuffer();
      tester.widget<Text>(key(line)).textSpan!.visitChildren((s) {
        if (s is TextSpan &&
            s.text != null &&
            s.style?.color == ui.palette.accent) {
          out.write(s.text);
        }
        return true;
      });
      return '$out'.trim();
    }

    /// While music plays, the words also go on by real time, which a busy
    /// machine lets run on between two checks. Paused, only [at] moves them.
    Future<void> hold(WidgetTester tester) async {
      await ui.togglePlayPause();
      expect(ui.isPlaying, isFalse);
      await tester.pump();
    }

    Future<void> close(WidgetTester tester) async {
      if (ui.isPlaying) await ui.togglePlayPause();
      await tester.pumpWidget(const SizedBox());
    }

    for (final id in ['husary', 'ghamdi']) {
      testWidgets('a short surah by $id lights up word by word', (
        tester,
      ) async {
        await open(tester, recitationOf(_surah(112), _by(id)));
        await hold(tester);
        expect(shelf.asked, ['112 en ${_by(id).code}']);
        final verses = uthmaniVerses(_arabic, 112);
        await at(tester, 1000);
        expect(lit(tester, 'quran-arabic-0'), isEmpty);
        await at(tester, 5000);
        expect(lit(tester, 'quran-arabic-1'), verses[1].words[0]);
        await at(tester, 5000 + 450);
        expect(lit(tester, 'quran-arabic-1'), verses[1].words[1]);
        expect(lit(tester, 'quran-reading-1'), 'r2');
        expect(lit(tester, 'quran-arabic-2'), isEmpty);
        await at(tester, 7000);
        expect(lit(tester, 'quran-arabic-1'), isEmpty);
        expect(lit(tester, 'quran-arabic-2'), isNotEmpty);
        await close(tester);
      });
    }

    testWidgets('each line under the Arabic has a switch of its own', (
      tester,
    ) async {
      await open(tester, recitationOf(_surah(112), _by('husary')));
      expect(key('quran-reading-1'), findsOneWidget);
      expect(key('quran-meaning-1'), findsOneWidget);
      await tester.tap(key('quran-romanized'));
      await tester.pump();
      expect(key('quran-reading-1'), findsNothing);
      expect(key('quran-meaning-1'), findsOneWidget);
      await tester.tap(key('quran-translation'));
      await tester.pump();
      expect(key('quran-meaning-1'), findsNothing);
      expect(key('quran-arabic-1'), findsOneWidget);
      expect((ui.romanizeLyrics, ui.translateLyrics), (false, false));
      final next = BreezeUiController(ui.container)
        ..applySettings(ui.settingsJson);
      expect((next.quranRomanized, next.quranTranslated), (false, false));
      next.dispose();
      await close(tester);
    });

    testWidgets('only the romanized line can be read along', (tester) async {
      await open(tester, recitationOf(_surah(112), _by('husary')));
      await hold(tester);
      await tester.tap(key('quran-arabic'));
      await tester.tap(key('quran-translation'));
      await at(tester, 5000);
      expect(key('quran-arabic-1'), findsNothing);
      expect(key('quran-meaning-1'), findsNothing);
      expect(lit(tester, 'quran-reading-1'), 'r1');
      // Turning off the last line brings the Arabic back.
      await tester.tap(key('quran-romanized'));
      await tester.pump();
      expect(key('quran-arabic-1'), findsOneWidget);
      expect(ui.quranArabic, isTrue);
      await close(tester);
    });

    testWidgets('names its sources, and a footnote opens', (tester) async {
      await open(tester, recitationOf(_surah(112), _by('husary')));
      expect(key('quran-notes-1'), findsNothing);
      await tester.tap(key('quran-note-1-7'));
      await tester.pump();
      expect(find.text('[7] A note.'), findsOneWidget);
      await tester.tap(key('quran-note-0-2'));
      await tester.pump();
      expect(find.text('[2] Of the opening.'), findsOneWidget);
      await tester.dragUntilVisible(
        key('quran-credit-times'),
        key('quran-verses'),
        const Offset(0, -200),
      );
      expect(
        find.textContaining('Someone, from QuranEnc.com (1.2)'),
        findsOneWidget,
      );
      expect(find.textContaining('Tanzil Project'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a tap on a verse goes there', (tester) async {
      await open(tester, recitationOf(_surah(112), _by('ghamdi')));
      await at(tester, 1000);
      engine.log.clear();
      await tester.tap(key('quran-arabic-2'));
      await tester.pump();
      expect(engine.log, contains('seek 7'));
      await close(tester);
    });

    testWidgets('a long surah stays light, wherever it is', (tester) async {
      await open(tester, recitationOf(_surah(2), _by('shuraim')));
      int built() => find
          .byWidgetPredicate((w) {
            final k = w.key;
            return k is ValueKey<String> && k.value.startsWith('quran-arabic-');
          })
          .evaluate()
          .length;
      expect(built(), lessThan(25));
      await at(tester, 5000 + 249 * 2000);
      await tester.pump();
      expect(key('quran-arabic-250'), findsOneWidget);
      expect(lit(tester, 'quran-arabic-250'), isNotEmpty);
      expect(built(), lessThan(40));
      final top = tester.getTopLeft(key('quran-verse-250')).dy;
      expect(top, inInclusiveRange(40, 400));
      // The next verse slides in; the one before can be scrolled to.
      await at(tester, 5000 + 250 * 2000);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        tester.getTopLeft(key('quran-verse-251')).dy,
        inInclusiveRange(40, 400),
      );
      await close(tester);
    });

    for (final (line, arabic, both) in [
      ('arabic', true, true),
      ('reading', false, false),
      ('reading', false, true),
    ]) {
      testWidgets('a long verse follows the $line, both shown: $both', (
        tester,
      ) async {
        await open(tester, recitationOf(_surah(2), _by('husary')));
        await hold(tester);
        if (!both) await tester.tap(key('quran-arabic'));
        if (!arabic && both) await tester.tap(key('quran-follow-romanized'));
        await tester.pump();
        expect(
          key('quran-follow-romanized'),
          both ? findsOneWidget : findsNothing,
        );
        const start = 5000 + 281 * 2000;
        final verse = uthmaniVerses(_arabic, 2)[282];
        expect(verse.number, 282);
        await at(tester, start);
        final shown = key('quran-$line-282');
        final words = arabic
            ? verse.words
            : [for (var i = 1; i <= verse.words.length; i++) 'r$i'];
        for (final part in [0.3, 0.6, 0.95]) {
          final word = (words.length * part).floor();
          await at(tester, start + 1800 * word ~/ words.length);
          await tester.pump(const Duration(milliseconds: 500));
          final found = lit(tester, 'quran-$line-282');
          expect(found, isNotEmpty);
          final from = words.take(word).join(' ').length + 1;
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: shown, matching: find.byType(RichText)),
          );
          final box = paragraph
              .getBoxesForSelection(
                TextSelection(
                  baseOffset: from,
                  extentOffset: from + words[word].length,
                ),
              )
              .first;
          expect(
            paragraph.localToGlobal(Offset(0, box.top)).dy,
            inInclusiveRange(tester.getTopLeft(key('quran-verses')).dy, 760),
            reason: '$part',
          );
        }
        await close(tester);
      });
    }

    testWidgets('scrolling by hand is left alone until asked back', (
      tester,
    ) async {
      await open(tester, recitationOf(_surah(2), _by('husary')));
      await at(tester, 5000);
      expect(key('quran-follow'), findsNothing);
      await tester.drag(key('quran-verses'), const Offset(0, -1500));
      await tester.pump();
      expect(key('quran-follow'), findsOneWidget);
      final before = tester.getTopLeft(find.byType(QuranReader));
      await at(tester, 5000 + 99 * 2000);
      expect(key('quran-arabic-100'), findsNothing);
      expect(tester.getTopLeft(find.byType(QuranReader)), before);
      await tester.tap(key('quran-follow'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(key('quran-arabic-100'), findsOneWidget);
      expect(key('quran-follow'), findsNothing);
      await close(tester);
    });

    testWidgets('a YouTube recitation is there to scroll through', (
      tester,
    ) async {
      final video = Track.fromJson({...song(5).toJson(), 'kind': 'quran'});
      await open(tester, video);
      expect(key('quran-picker'), findsOneWidget);
      await tester.tap(key('quran-pick-1'));
      await tester.pump();
      await tester.pump();
      expect(ui.surahOf(video), _surah(1));
      expect(shelf.asked.last, '1 en null');
      expect(key('quran-arabic-0'), findsNothing);
      await at(tester, 9000);
      expect(lit(tester, 'quran-arabic-1'), isEmpty);
      expect(key('quran-reading-1'), findsOneWidget);
      await tester.drag(key('quran-verses'), const Offset(0, -300));
      await tester.pump();
      expect(key('quran-follow'), findsNothing);
      engine.log.clear();
      await tester.tap(key('quran-arabic-4'), warnIfMissed: false);
      expect(engine.log.where((l) => l.startsWith('seek')), isEmpty);
      // What was picked by hand stays, whatever it is found under later.
      ui.setSurahOf([video], _surah(2));
      expect(ui.surahOf(video), _surah(1));
      await close(tester);
    });

    testWidgets('follows the language of the app', (tester) async {
      setLanguage('pt-BR');
      addTearDown(() => setLanguage('en'));
      await open(tester, recitationOf(_surah(112), _by('maher')));
      expect(shelf.asked.single, startsWith('112 pt-BR'));
      expect(ui.wordsLabel, 'Ler');
      await close(tester);
    });
  });
}
