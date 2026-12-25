import 'dart:async';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:xml/xml.dart';
import 'json.dart';
import 'models.dart';

/// A word, or part of one, with its own time. [text] keeps its spaces.
class LyricWord {
  final int ms, endMs;
  final String text;
  const LyricWord(this.ms, this.endMs, this.text);
}

class LyricLine {
  final int ms;

  /// When the line has been sung, or 0 if the source does not say.
  final int endMs;
  final String text;

  /// Empty when only the whole line is timed.
  final List<LyricWord> words;

  /// Sung by the second voice of a duet: shown on the other side.
  final bool duet;

  /// Backing vocals under the line.
  final LyricLine? backing;

  /// Supplied with the lyrics; otherwise empty.
  final String translation, romanization;
  const LyricLine(
    this.ms,
    this.text, {
    this.endMs = 0,
    this.words = const [],
    this.duet = false,
    this.backing,
    this.translation = '',
    this.romanization = '',
  });

  /// How many of [words] have started at [at], and how far the last one is.
  /// A word is fully lit soon after it starts, however long it is held.
  (int, double) progress(int at) {
    var n = 0;
    while (n < words.length && words[n].ms <= at) {
      n++;
    }
    if (n == 0) return (0, 0);
    final word = words[n - 1], length = (word.endMs - word.ms).clamp(1, 280);
    return (n, ((at - word.ms) / length).clamp(0.0, 1.0));
  }
}

final _time = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
final _wordTime = RegExp(r'<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>');
final _offset = RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]$', caseSensitive: false);
final _voice = RegExp(r'^v(\d+)\s*:\s*', caseSensitive: false);
final _backing = RegExp(r'^\[bg:\s*(.*)\]$', caseSensitive: false);

int _ms(RegExpMatch t) =>
    int.parse(t[1]!) * 60000 +
    int.parse(t[2]!) * 1000 +
    int.parse((t[3] ?? '').padRight(3, '0'));

/// Words of an enhanced LRC line: `<00:12.00>Hel<00:12.40>lo <00:12.90>`.
List<LyricWord> _words(String line, int offset) {
  final marks = _wordTime.allMatches(line).toList();
  final out = <LyricWord>[];
  for (final (i, mark) in marks.indexed) {
    final last = i + 1 == marks.length;
    final text = line.substring(mark.end, last ? null : marks[i + 1].start);
    final from = max(0, _ms(mark) - offset);
    if (text.trim().isEmpty) {
      // A mark before a pause; its space still separates the words.
      if (out.isNotEmpty && text.isNotEmpty && !out.last.text.endsWith(' ')) {
        final w = out.removeLast();
        out.add(LyricWord(w.ms, w.endMs, '${w.text} '));
      }
      continue;
    }
    final to = last ? from + 400 : max(from, _ms(marks[i + 1]) - offset);
    out.add(LyricWord(from, to, text));
  }
  return out;
}

/// Line-timed or enhanced (word-timed) LRC, with `v1:`/`v2:` voices and
/// `[bg: …]` backing vocals.
List<LyricLine> parseLrc(String raw) {
  var offset = 0;
  final out = <LyricLine>[];
  String? first;
  for (final line in raw.split('\n').map((l) => l.trim())) {
    final tag = _offset.firstMatch(line);
    if (tag != null) {
      offset = int.tryParse(tag[1]!) ?? 0;
      continue;
    }
    final behind = _backing.firstMatch(line);
    if (behind != null && out.isNotEmpty) {
      final words = _words(behind[1]!, offset);
      final text = behind[1]!.replaceAll(_wordTime, '').trim();
      final of = out.last;
      if (text.isNotEmpty) {
        out.last = LyricLine(
          of.ms,
          of.text,
          endMs: of.endMs,
          words: of.words,
          duet: of.duet,
          backing: LyricLine(words.firstOrNull?.ms ?? of.ms, text, words: words),
        );
      }
      continue;
    }
    var rest = line.replaceAll(_time, '').trim();
    final voice = _voice.firstMatch(rest);
    if (voice != null) rest = rest.substring(voice.end);
    final text = rest
        .replaceAll(_wordTime, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isEmpty) continue;
    if (voice != null) first ??= voice[1];
    final times = _time.allMatches(line).toList();
    final words = times.length == 1 ? _words(rest, offset) : const <LyricWord>[];
    for (final t in times) {
      out.add(
        LyricLine(
          max(0, _ms(t) - offset),
          text,
          endMs: words.lastOrNull?.endMs ?? 0,
          words: words,
          duet: voice != null && voice[1] != first,
        ),
      );
    }
  }
  return _sorted(out);
}

List<LyricLine> _sorted(List<LyricLine> lines) {
  final order = lines.indexed.toList()
    ..sort((a, b) {
      final c = a.$2.ms.compareTo(b.$2.ms);
      return c == 0 ? a.$1.compareTo(b.$1) : c;
    });
  return [for (final (_, line) in order) line];
}

/// `9.5`, `12.3s`, `1:02.25` or `1:02:03.4` in milliseconds.
int? _clock(String? value) {
  if (value == null) return null;
  var total = 0.0;
  for (final part in value.trim().replaceFirst(RegExp(r's$'), '').split(':')) {
    final n = double.tryParse(part);
    if (n == null) return null;
    total = total * 60 + n;
  }
  return (total * 1000).round();
}

String? _attr(XmlElement e, String local) => e.attributes
    .where((a) => a.name.local == local)
    .firstOrNull
    ?.value;

/// Word- or line-timed TTML as Apple Music and Better Lyrics write it.
/// Throws a [FormatException] when it is not such a document.
List<LyricLine> parseTtml(String raw) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(raw);
  } on XmlException catch (e) {
    throw FormatException('Invalid TTML: ${e.message}');
  }
  final all = doc.descendants.whereType<XmlElement>().toList();
  // Whole-line translations and romanizations are in the head, by line key.
  Map<String, String> extra(String group) => {
    for (final g in all.where((e) => e.name.local == group))
      for (final t in g.descendants.whereType<XmlElement>())
        if (t.name.local == 'text')
          if (_attr(t, 'for') case final key?) key: t.innerText.trim(),
  };
  final translations = extra('translations');
  final romanizations = extra('transliterations');
  String? first;
  final out = <LyricLine>[];
  for (final p in all.where((e) => e.name.local == 'p')) {
    final from = _clock(_attr(p, 'begin'));
    if (from == null) continue;
    final words = <LyricWord>[], plain = StringBuffer();
    var translation = '', romanization = '';
    LyricLine? backing;
    void read(XmlElement parent, List<LyricWord> into, StringBuffer text) {
      for (final node in parent.children) {
        if (node is XmlText || node is XmlCDATA) {
          final value = (node.value ?? '').replaceAll(RegExp(r'\s+'), ' ');
          text.write(value);
          if (into.isNotEmpty &&
              value.startsWith(' ') &&
              !into.last.text.endsWith(' ')) {
            final w = into.removeLast();
            into.add(LyricWord(w.ms, w.endMs, '${w.text} '));
          }
        } else if (node is XmlElement) {
          final role = _attr(node, 'role');
          if (role == 'x-translation') {
            translation = node.innerText.trim();
          } else if (role == 'x-roman') {
            romanization = node.innerText.trim();
          } else if (role == 'x-bg') {
            final behind = <LyricWord>[], own = StringBuffer();
            read(node, behind, own);
            final said = own
                .toString()
                .trim()
                .replaceFirst(RegExp(r'^\('), '')
                .replaceFirst(RegExp(r'\)$'), '');
            if (said.isNotEmpty) {
              backing = LyricLine(
                _clock(_attr(node, 'begin')) ?? behind.firstOrNull?.ms ?? from,
                said,
                words: behind,
              );
            }
          } else {
            final a = _clock(_attr(node, 'begin'));
            final b = _clock(_attr(node, 'end'));
            final nested = node.children.any((c) => c is XmlElement);
            if (a != null && !nested) {
              final word = node.innerText.replaceAll(RegExp(r'\s+'), ' ');
              text.write(word);
              if (word.trim().isNotEmpty) {
                into.add(LyricWord(a, max(a, b ?? a + 400), word));
              }
            } else {
              read(node, into, text);
            }
          }
        }
      }
    }

    read(p, words, plain);
    final text = plain.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty && backing == null) continue;
    final voice = _attr(p, 'agent'), key = _attr(p, 'key');
    if (voice != null) first ??= voice;
    out.add(
      LyricLine(
        from,
        text.isEmpty ? backing!.text : text,
        endMs: _clock(_attr(p, 'end')) ?? 0,
        words: words,
        duet: voice != null && voice != first && voice != 'v1000',
        backing: text.isEmpty ? null : backing,
        translation: translation.isNotEmpty
            ? translation
            : translations[key] ?? '',
        romanization: romanization.isNotEmpty
            ? romanization
            : romanizations[key] ?? '',
      ),
    );
  }
  if (out.isEmpty) throw const FormatException('No timed lines');
  return _sorted(out);
}

class Lyrics {
  final List<LyricLine> lines;
  final String plain;
  final bool instrumental;
  final int delayMs, versionId;
  Lyrics(
    String raw, {
    this.plain = '',
    this.instrumental = false,
    num delay = 0,
    this.versionId = 0,
    List<LyricLine>? lines,
  }) : lines = lines ?? parseLrc(raw),
       delayMs = (delay * 2 + .5).floor().clamp(-60, 60) * 500;

  /// Whether single words are timed.
  bool get wordTimed => lines.any((l) => l.words.isNotEmpty);

  /// The words to search, share, translate or read without timing.
  List<String> get text => lines.isNotEmpty
      ? [for (final l in lines) l.text]
      : [
          for (final l in plain.split('\n'))
            if (l.trim().isNotEmpty) l.trim(),
        ];

  /// Lines that contain [query], ignoring case and accents.
  List<int> search(String query) {
    final q = foldAccents(query.trim().toLowerCase());
    if (q.isEmpty) return const [];
    return [
      for (final (i, l) in text.indexed)
        if (foldAccents(l.toLowerCase()).contains(q)) i,
    ];
  }

  /// The same lyrics shown earlier or later.
  Lyrics delayed(num seconds) => Lyrics(
    '',
    lines: lines,
    plain: plain,
    instrumental: instrumental,
    delay: seconds,
    versionId: versionId,
  );

  /// The time in the lyrics at a [position] of the song.
  int clock(Duration position) => position.inMilliseconds - delayMs;

  /// How long before its time a line comes up. The player tells its position
  /// a few times a second and the line then scrolls into place, so without
  /// this the singer would always be ahead.
  static const lineLead = 250;

  int active(Duration position) {
    final target = clock(position) + lineLead;
    int lo = 0, hi = lines.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (lines[mid].ms <= target) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  Duration seekTo(int index) =>
      Duration(milliseconds: max(0, lines[index].ms + delayMs));
}

const _accents = {
  'àáâãäåā': 'a', 'èéêëēě': 'e', 'ìíîïīı': 'i', 'òóôõöøō': 'o', //
  'ùúûüūů': 'u', 'çćč': 'c', 'ñń': 'n', 'ýÿ': 'y', 'šś': 's', 'žźż': 'z',
};
final _plain = {
  for (final MapEntry(:key, :value) in _accents.entries)
    for (final c in key.split('')) c: value,
};

/// Lowercase text without accents, for comparing.
String foldAccents(String text) =>
    text.split('').map((c) => _plain[c] ?? c).join();

/// Word-timed lyrics from the Better Lyrics project. Optional: every problem
/// means "none", and LRCLIB's lines are shown instead.
class WordLyrics {
  static const timeout = Duration(milliseconds: 3500);
  final Dio http;
  const WordLyrics(this.http);

  Future<List<LyricLine>> lookup(
    String title,
    String artist, {
    String album = '',
    num duration = 0,
    CancelToken? token,
  }) async {
    try {
      final response = await http
          .get<Object?>(
            'https://lyrics-api.boidu.dev/getLyrics',
            queryParameters: {
              's': title,
              'a': artist,
              if (album.isNotEmpty) 'al': album,
              if (duration > 1) 'd': duration.round(),
            },
            cancelToken: token,
            options: Options(headers: {'User-Agent': 'Breeze Next'}),
          )
          .timeout(timeout);
      final data = response.data;
      final body = data is String ? decodeObject(data) : object(data);
      final raw = '${body['ttml'] ?? body['lyrics'] ?? ''}'.trim();
      if (raw.isEmpty) return const [];
      final timedText = raw.startsWith('<');
      final lines = timedText ? parseTtml(raw) : parseLrc(raw);
      // It says how long its recording is. A video has an intro the song does
      // not, so the words of the one never fit the other.
      final length = timedText
          ? _clock(RegExp(r'<body[^>]*\bdur="([^"]+)"').firstMatch(raw)?[1])
          : null;
      if (length != null &&
          duration > 1 &&
          (length - duration * 1000).abs() > 3500) {
        return const [];
      }
      // Another recording of the song would run past its end.
      if (duration > 1 && lines.last.ms > (duration + 3) * 1000) return const [];
      return lines;
    } catch (_) {
      return const [];
    }
  }
}

final _titleNoise = RegExp(
  r'\s*[\[(][^\])]*\b(?:official|lyrics?|audio|video|visuali[sz]er|clipe|hd|hq|4k'
  r'|remaster(?:ed)?|explicit|clean|mono|stereo|feat|ft|featuring)\b[^\])]*[\])]'
  r'|\s+(?:feat|ft)\.?\s.*$'
  r'|\s+[-–]\s+(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?$',
  caseSensitive: false,
);

/// A title as lyrics sites write it: without "(Official Video)", "(feat. …)",
/// "2011 Remaster" or the artist's name in front.
String lyricTitle(String title, [String artist = '']) {
  var out = title.replaceAll(_titleNoise, ' ').replaceAll(RegExp(r'\s+'), ' ');
  final by = lyricArtist(artist).toLowerCase();
  for (final dash in const [' - ', ' – ']) {
    if (by.isNotEmpty && out.trim().toLowerCase().startsWith('$by$dash')) {
      out = out.trim().substring(by.length + dash.length);
    }
  }
  out = out.replaceAll(RegExp(r'[\s\-|–—]+$'), '').trim();
  return out.isEmpty ? title.trim() : out;
}

String lyricArtist(String artist) => artist
    .replaceFirst(RegExp(r'\s*-\s*Topic$|VEVO$', caseSensitive: false), '')
    .trim();

final _lyricWord = RegExp(
  // Written without spaces, so each character counts by itself.
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]'
  r'|[^\P{L}\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]+',
  unicode: true,
);

/// Whether two texts may be the lyrics of one song. Sources write the same
/// song a little differently, but another song shares only its common words.
/// True as well when there is too little to tell.
bool sameLyrics(String a, String b) {
  Set<String> words(String text) => {
    for (final m in _lyricWord.allMatches(
      foldAccents(text.toLowerCase()).replaceAll(RegExp("['’]"), ''),
    ))
      m[0]!,
  };
  bool latin(Set<String> of) =>
      of.where((w) => RegExp('^[a-z]').hasMatch(w)).length * 2 > of.length;
  final x = words(a), y = words(b);
  final fewest = min(x.length, y.length);
  // One in its own script, the other in Latin letters: nothing to compare.
  if (fewest < 12 || latin(x) != latin(y)) return true;
  return x.intersection(y).length * 2 >= fewest;
}

/// How well an entry's names fit, up to 70; 0 when it is another song.
int _alike(Json entry, String title, String artist) {
  String key(Object? v) => foldAccents('${v ?? ''}'.toLowerCase())
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
  final t = key(title), a = key(artist);
  final et = key(lyricTitle('${entry['trackName'] ?? ''}'));
  final ea = key(entry['artistName']);
  if (t.isEmpty || et.isEmpty || ea.isEmpty) return 0;
  final song = et == t
      ? 35
      : et.contains(t) || t.contains(et)
      ? 15
      : 0;
  final first = key(artist.split(RegExp(r'\s*(?:,|&|;)\s*')).first);
  final by = ea == a
      ? 35
      : first.isNotEmpty && (ea.contains(first) || a.contains(ea))
      ? 20
      : 0;
  return song == 0 || by == 0 ? 0 : song + by;
}

class LyricsClient {
  final Dio http;

  /// Whether to look for word-timed lyrics too.
  bool wordByWord;
  LyricsClient(this.http, {this.wordByWord = true});
  Future<Lyrics> lookup(
    Track t, {
    num delay = 0,
    int versionId = 0,
    CancelToken? token,
  }) async {
    final title = lyricTitle(t.title, t.artist), artist = lyricArtist(t.artist);
    final album = object(t.catalog?['album'])['title'];
    // Asked at the same time, so it costs no extra wait when it answers fast.
    Future<List<LyricLine>> ask(String album) => WordLyrics(http).lookup(
      title,
      artist,
      album: album,
      duration: t.duration,
      token: token,
    );
    final timed = wordByWord && versionId == 0
        ? ask('${album ?? ''}')
        : Future.value(const <LyricLine>[]);
    Lyrics lines;
    try {
      lines = await _lrclib(t, title, artist, album, delay, versionId, token);
    } catch (_) {
      final words = await timed;
      if (words.isEmpty) rethrow;
      return Lyrics('', lines: words, delay: delay);
    }
    var words = await timed;
    // It never says which song it found, and may send another one of the same
    // album and length. Without the album it usually finds the right one.
    final known = lines.plain.isEmpty ? lines.text.join('\n') : lines.plain;
    bool wrong() =>
        words.isNotEmpty &&
        !sameLyrics([for (final l in words) l.text].join('\n'), known);
    if (wrong()) {
      words = album == null ? const [] : await ask('');
      if (wrong()) words = const [];
    }
    // Checked against the recording's length, so better than a listener's
    // timing even where only whole lines are timed.
    if (words.isEmpty) return lines;
    return Lyrics(
      '',
      lines: words,
      plain: lines.plain,
      delay: delay,
      versionId: lines.versionId,
    );
  }

  Future<Lyrics> _lrclib(
    Track t,
    String title,
    String artist,
    Object? album,
    num delay,
    int versionId,
    CancelToken? token,
  ) async {
    Future<Object?> get(String path, Json params) async {
      final r = await http.get<Object?>(
        'https://lrclib.net/api/$path',
        queryParameters: params,
        cancelToken: token,
        options: Options(
          headers: {'User-Agent': 'Breeze Next'},
          validateStatus: (s) => s == 200 || s == 404,
        ),
      );
      return r.statusCode == 200 ? r.data : null;
    }

    final query = {'track_name': title, 'artist_name': artist};
    final direct = object(
      await get('get', {
        ...query,
        if (album != null) 'album_name': album,
        if (t.duration > 1) 'duration': t.duration.round(),
      }),
    );
    String synced(Json j) => (j['syncedLyrics'] ?? '').toString();
    // Without a length no edition is nearer than another: the usual start picks.
    num diff(Json j) => t.duration <= 0
        ? 0
        : ((j['duration'] as num? ?? 0) - t.duration).abs();
    // Editions of a song differ at the end, a video at the start as well.
    final near = t.catalog?['recordingType'] == 'video' ? 3 : 8;
    bool fits(Json j) {
      final lines = parseLrc(synced(j));
      return lines.isNotEmpty &&
          (t.duration <= 0 ||
              ((integer(j['duration']) <= 0 || diff(j) <= near) &&
                  lines.last.ms <= (t.duration + 3) * 1000));
    }

    final candidates = [if (direct.isNotEmpty) direct];
    // Searched even when the first answer fits: it may be the odd one out.
    if (versionId != 0 || direct['instrumental'] != true) {
      try {
      // Every guest is rarely listed; the first name finds the song.
      final first = artist.split(RegExp(r'\s*(?:,|&|;)\s*')).first;
      var found = rows(await get('search', query));
      if (!found.any(fits) && first != artist && first.isNotEmpty) {
        found = [
          ...found,
          ...rows(await get('search', {...query, 'artist_name': first})),
        ];
      }
      candidates.addAll(found.where((j) => _alike(j, title, artist) > 0));
      } on DioException {
        // The first answer is still good.
        if (!fits(direct)) rethrow;
      }
    }
    // Listeners time the same song differently. Most agree on where it starts,
    // and one that starts elsewhere is usually timed to another edition.
    // The first answer is usually in the search too: it has one vote.
    final starts = {
      for (final j in candidates)
        if (fits(j)) j['id']: parseLrc(synced(j)).first.ms,
    }.values.toList()..sort();
    final usual = starts.isEmpty ? 0 : starts[starts.length ~/ 2];
    bool stray(Json j) =>
        fits(j) && (parseLrc(synced(j)).first.ms - usual).abs() > 1000;
    // The right length matters most, then that start, then the right names.
    num rank(Json j) => versionId != 0 && j['id'] == versionId
        ? -1
        : (fits(j) ? 0 : 10000) +
              diff(j) +
              (stray(j) ? 5 : 0) +
              (70 - _alike(j, title, artist)) / 100;
    candidates.sort((a, b) => rank(a).compareTo(rank(b)));
    final best = candidates.firstOrNull ?? {};
    final raw = synced(best);
    return Lyrics(
      fits(best) || versionId != 0 && versionId == best['id'] ? raw : '',
      plain: (best['plainLyrics'] ?? '').toString().isEmpty
          ? raw.replaceAll(_time, '')
          : best['plainLyrics'] as String,
      instrumental: best['instrumental'] == true,
      versionId: integer(best['id']),
      delay: delay,
    );
  }
}
