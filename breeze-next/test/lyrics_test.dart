import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

// All lyrics here are made up for these tests.
const _ttml = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
<head><metadata><ttm:agent type="person" xml:id="v1"/><ttm:agent type="person" xml:id="v2"/></metadata></head>
<body><div>
<p begin="1.000" end="3.000" ttm:agent="v1"><span begin="1.000" end="1.500">Test</span> <span begin="1.500" end="2.000">line</span><span ttm:role="x-bg"><span begin="2.000" end="2.500">(echo)</span></span></p>
<p begin="4.000" end="6.000" ttm:agent="v2"><span begin="4.000" end="5.000">Second</span> <span begin="5.000" end="6.000">voice</span></p>
</div></body></tt>''';

void main() {
  test('enhanced LRC gives words, voices and backing vocals', () {
    final lines = parseLrc(
      '[00:01.00]v1: <00:01.00>One <00:01.50>two<00:02.00>\n'
      '[bg: <00:02.00>ooh<00:02.40>]\n'
      '[00:05.00]v2: <00:05.00>Three<00:06.00>\n'
      '[00:08.00]Plain line',
    );
    expect(lines.map((l) => l.text), ['One two', 'Three', 'Plain line']);
    expect(lines[0].words.map((w) => (w.ms, w.endMs)), [(1000, 1500), (1500, 2000)]);
    expect(lines[0].backing?.text, 'ooh');
    expect(lines[0].duet, isFalse);
    expect(lines[1].duet, isTrue);
    expect(lines[2].words, isEmpty, reason: 'line timing still works');
  });

  test('TTML gives words, duet sides and backing vocals', () {
    final lines = parseTtml(_ttml);
    expect(lines, hasLength(2));
    expect(lines[0].text, 'Test line');
    expect(lines[0].words.map((w) => w.text).join(), contains('Test line'));
    expect(lines[0].backing?.text, contains('echo'));
    expect((lines[0].duet, lines[1].duet), (false, true));
    expect(() => parseTtml('<not-lyrics'), throwsFormatException);
  });

  test('a word lights up while it is sung', () {
    final line = parseTtml(_ttml).first;
    expect(line.progress(900), (0, 0.0));
    expect(line.progress(1140), (1, 0.5), reason: 'lit soon, not at its end');
    expect(line.progress(1400), (1, 1.0));
    expect(line.progress(9000), (2, 1.0));
  });

  test('search ignores case and accents, in timed and plain lyrics', () {
    final timed = Lyrics('[00:01.00]Canção nova\n[00:02.00]Outro verso');
    expect(timed.search('CANCAO'), [0]);
    expect(timed.search('verso'), [1]);
    expect(timed.search('  '), isEmpty);
    expect(Lyrics('', plain: 'First\n\nSecond').search('second'), [1]);
  });

  test('a delay moves words and lines together', () {
    final lyrics = Lyrics('', lines: parseTtml(_ttml)).delayed(1);
    expect(lyrics.wordTimed, isTrue);
    expect(lyrics.active(const Duration(milliseconds: 1500)), -1);
    expect(lyrics.active(const Duration(milliseconds: 2100)), 0);
    expect(lyrics.seekTo(0), const Duration(seconds: 2));
  });

  group('sources', () {
    const lrclib = {
      'id': 1,
      'trackName': 'Song 1',
      'artistName': 'Artist 1',
      'duration': 180,
      'syncedLyrics': '[00:01.00]From lrclib',
      'plainLyrics': 'From lrclib',
    };
    Dio http({Object? words, int code = 200}) => stub((r) {
      if (r.uri.host.contains('boidu')) return (code, words ?? '');
      return (200, r.uri.path.contains('search') ? [lrclib] : lrclib);
    });

    test('words win, lines are the fallback', () async {
      final both = await LyricsClient(http(words: {'ttml': _ttml})).lookup(song(1));
      expect(both.wordTimed, isTrue);
      for (final broken in [
        http(code: 500),
        http(words: {'ttml': '<broken'}),
        http(words: 'nonsense'),
      ]) {
        final lyrics = await LyricsClient(broken).lookup(song(1));
        expect(lyrics.lines.single.text, 'From lrclib');
        expect(lyrics.wordTimed, isFalse);
      }
    });

    // Twelve made-up words or more, so there is enough to compare.
    const mine = 'amber boat calls down every field green hills in june keep low';
    const other = 'ninety old pines quiet river stones turn under violet winds yonder zinc';
    Dio mixedUp({required String withoutAlbum}) => stub((r) {
      if (r.uri.host.contains('boidu')) {
        final text = r.uri.queryParameters.containsKey('al') ? other : withoutAlbum;
        return (200, {'lyrics': '[00:02.00]v1: <00:02.00>$text<00:03.00>'});
      }
      final entry = {
        ...lrclib,
        'syncedLyrics': '[00:01.00]$mine',
        'plainLyrics': mine,
      };
      return (200, r.uri.path.contains('search') ? [entry] : entry);
    });
    final onAlbum = Track.fromJson({
      ...song(1).toJson(),
      'catalog': {
        ...object(song(1).toJson()['catalog']),
        'album': {'id': 'a', 'title': 'Album'},
      },
    });

    test("another song's words are asked for again without the album", () async {
      final found = await LyricsClient(
        mixedUp(withoutAlbum: mine),
      ).lookup(onAlbum);
      expect(found.wordTimed, isTrue);
      expect(found.lines.single.text, mine);
    });

    test("another song's words are never shown", () async {
      final found = await LyricsClient(
        mixedUp(withoutAlbum: other),
      ).lookup(onAlbum);
      expect(found.wordTimed, isFalse);
      expect(found.lines.single.text, mine);
    });

    test('the same lyrics are recognised, written a little differently', () {
      expect(sameLyrics(mine, '$mine (oh, oh)\n${mine.toUpperCase()}'), isTrue);
      expect(sameLyrics(mine, other), isFalse);
      expect(sameLyrics('short', other), isTrue, reason: 'too little to tell');
      expect(
        sameLyrics('さくらさくらやよいのそらはみわたすかぎり', other),
        isTrue,
        reason: 'one of them in Latin letters',
      );
    });

    test('switched off, the word service is not asked', () async {
      final asked = <String>[];
      final client = LyricsClient(
        stub((r) {
          asked.add(r.uri.host);
          return (200, r.uri.path.contains('search') ? [lrclib] : lrclib);
        }),
        wordByWord: false,
      );
      await client.lookup(song(1));
      expect(asked.where((h) => h.contains('boidu')), isEmpty);
    });
  });

  test('a timing most editions disagree with is passed over', () async {
    Map<String, Object> entry(int id, String start) => {
      'id': id,
      'trackName': song(1).title,
      'artistName': song(1).artist,
      'duration': song(1).duration,
      'syncedLyrics': '[$start]Line $id',
    };
    final http = stub(
      (r) => (
        200,
        r.uri.path.contains('search')
            ? [entry(1, '00:03.50'), entry(2, '00:01.00'), entry(3, '00:01.10')]
            : entry(1, '00:03.50'),
      ),
    );
    final lyrics = await LyricsClient(http, wordByWord: false).lookup(song(1));
    expect(lyrics.lines.single.ms, lessThan(2000));
  });

  test('without a length, the usual edition wins over the shortest', () async {
    Map<String, Object> entry(int id, num length, String start) => {
      'id': id,
      'trackName': song(1).title,
      'artistName': song(1).artist,
      'duration': length,
      'syncedLyrics': '[$start]Line $id',
    };
    final found = [
      entry(1, 303, '00:31.00'), // The video.
      entry(2, 356, '00:45.90'),
      entry(3, 353, '00:46.30'),
    ];
    final http = stub(
      (r) => (200, r.uri.path.contains('search') ? found : found[1]),
    );
    final lyrics = await LyricsClient(
      http,
      wordByWord: false,
    ).lookup(Track.fromJson({...song(1).toJson(), 'duration': 0}));
    expect(lyrics.lines.single.ms, greaterThan(45000));
  });

  test('romanization works offline for Hangul, kana and Cyrillic', () {
    expect(needsRomanization(['hello', 'olá']), isFalse);
    expect(needsRomanization(['안녕']), isTrue);
    expect(romanizeLocally('안녕'), 'annyeong');
    expect(romanizeLocally('さくら'), 'sakura');
    expect(romanizeLocally('漢字'), isNull);
    expect(romanizeLocally('мир')?.toLowerCase(), 'mir');
  });

  test('small kana change the sound before them', () {
    expect(romanizeLocally('トゥ'), 'tu');
    expect(romanizeLocally('ファ'), 'fa');
    expect(romanizeLocally('ウィ'), 'wi');
    expect(romanizeLocally('チェ'), 'che');
    expect(romanizeLocally('しゃ'), 'sha');
  });

  test('titles are asked for as lyrics sites write them', () {
    expect(lyricTitle('Flowers (Official Video)'), 'Flowers');
    expect(lyricTitle('Levitating (feat. DaBaby)'), 'Levitating');
    expect(lyricTitle('Queen - Bohemian Rhapsody - 2011 Remaster', 'Queen'),
        'Bohemian Rhapsody');
    expect(lyricTitle('Hello (Goodbye)'), 'Hello (Goodbye)');
    expect(lyricArtist('Jota Quest - Topic'), 'Jota Quest');
    expect(lyricArtist('AdeleVEVO'), 'Adele');
  });

  test('word timing of a recording with another length is left out', () async {
    const ttml =
        '<tt xmlns="http://www.w3.org/ns/ttml"><body dur="3:23.808"><div>'
        '<p begin="1.0" end="2.0"><span begin="1.0" end="2.0">One</span></p>'
        '</div></body></tt>';
    final words = WordLyrics(stub((_) => (200, {'ttml': ttml})));
    expect(await words.lookup('Levitating', 'Dua Lipa', duration: 204),
        hasLength(1));
    // The video of the same song.
    expect(await words.lookup('Levitating', 'Dua Lipa', duration: 231), isEmpty);
  });
}
