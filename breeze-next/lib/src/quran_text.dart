import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;
import 'package:dio/dio.dart';
import 'json.dart';
import 'quran.dart';

/// Where the words of the Quran in Breeze come from. The texts are shown as
/// they were published: nothing here is ever machine translated or romanized,
/// and what cannot be had is left out.
///
/// * Arabic: Tanzil Project, Uthmani 1.1, in `assets/quran` (CC BY 3.0).
/// * Romanized: Tanzil's transliteration, for non-commercial use.
/// * Translations: QuranEnc.com, unchanged and with their version.
/// * Times: mp3quran.net, made by a machine for each recording.
const quranTextPage = 'https://tanzil.net',
    quranTranslationPage = 'https://quranenc.com',
    quranAudioPage = 'https://www.mp3quran.net';

/// A piece of the romanized line with one look.
typedef ReadingPiece = ({String text, bool underline, bool bold});

/// One verse. Number 0 is the Bismillah before the first verse.
class QuranVerse {
  final int number;
  final String arabic;
  const QuranVerse(this.number, this.arabic);

  /// The Arabic as words, the way they are timed.
  List<String> get words => arabic.split(' ');
}

class QuranTranslation {
  /// Who translated it, and the edition at QuranEnc.com.
  final String by, version;

  /// The verses in order, footnote marks such as `[1]` included.
  final List<({String text, String notes})> verses;
  const QuranTranslation(this.by, this.version, this.verses);
}

/// The published translation for each language of the app.
({String key, String by}) translationFor(String language) =>
    language.startsWith('pt')
    ? (key: 'portuguese_nasr', by: 'Helmi Nasr')
    : (key: 'english_saheeh', by: 'Saheeh International');

/// When each word of a surah is heard in one recording.
class RecitationTimes {
  /// In the order heard. A word said again is in here again.
  final List<({int verse, int word, int ms, int endMs})> words;

  /// When the Bismillah before the first verse starts, or null without one.
  final int? opening;
  RecitationTimes(this.words, {this.opening});

  /// A pause shorter than this keeps the word before it lit.
  static const _breath = 400;

  int _last(int ms) {
    var low = 0, high = words.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      words[mid].ms <= ms ? low = mid + 1 : high = mid;
    }
    return low - 1;
  }

  /// The verse at [ms]: 0 for the Bismillah, -1 before anything is said.
  int verseAt(int ms) {
    final i = _last(ms);
    if (i >= 0) return words[i].verse;
    return opening != null && ms >= opening! ? 0 : -1;
  }

  /// The word at [ms], counted from 1, or 0 in a pause.
  int wordAt(int ms) {
    final i = _last(ms);
    return i < 0 || ms > words[i].endMs + _breath ? 0 : words[i].word;
  }

  /// Where [verse] starts, or null when it is not timed.
  int? startOf(int verse) => verse == 0 ? opening : _verses[verse]?.ms;

  /// Whether the words of [verse] can be told apart: they are only lit one by
  /// one when the recording counts as many as the text has.
  bool fits(int verse, int count) => _verses[verse]?.count == count;

  late final Map<int, ({int ms, int count})> _verses = () {
    final out = <int, ({int ms, int count})>{};
    for (final w in words) {
      final known = out[w.verse];
      out[w.verse] = (
        ms: known?.ms ?? w.ms,
        count: max(known?.count ?? 0, w.word),
      );
    }
    return out;
  }();
}

/// Everything about one surah that could be found.
class QuranPage {
  final Surah surah;
  final List<QuranVerse> verses;

  /// By verse number, 0 for the Bismillah. Empty when it is not there.
  final Map<int, String> readings;
  final QuranTranslation? translation;

  /// The published translation of the Bismillah.
  final ({String text, String notes}) opening;
  final RecitationTimes? times;

  /// Nothing more is on its way.
  final bool complete;
  const QuranPage(
    this.surah,
    this.verses, {
    this.readings = const {},
    this.translation,
    this.opening = const (text: '', notes: ''),
    this.times,
    this.complete = false,
  });

  QuranPage copyWith({
    Map<int, String>? readings,
    QuranTranslation? translation,
    ({String text, String notes})? opening,
    RecitationTimes? times,
    bool? complete,
  }) => QuranPage(
    surah,
    verses,
    readings: readings ?? this.readings,
    translation: translation ?? this.translation,
    opening: opening ?? this.opening,
    times: times ?? this.times,
    complete: complete ?? this.complete,
  );

  String reading(int verse) => readings[verse] ?? '';
  ({String text, String notes}) meaning(int verse) => verse == 0
      ? opening
      : translation?.verses.elementAtOrNull(verse - 1) ?? (text: '', notes: '');
}

/// The Bismillah stands before every surah but At-Tawbah. In Al-Fatihah it is
/// the first verse itself.
bool hasOpening(int surah) => surah != 1 && surah != 9;

final _line = RegExp(r'^(\d+)\|(\d+)\|(.*)$');

/// The verses of [surah] in a Tanzil file, by number.
Map<int, String> tanzilVerses(String file, int surah) {
  final start = file.startsWith('$surah|') ? 0 : file.indexOf('\n$surah|') + 1;
  if (start == 0 && surah != 1) return const {};
  final out = <int, String>{};
  for (var at = start; at < file.length;) {
    final end = file.indexOf('\n', at);
    final m = _line.firstMatch(
      file.substring(at, end < 0 ? file.length : end).trimRight(),
    );
    if (m == null || m[1] != '$surah') break;
    out[int.parse(m[2]!)] = m[3]!;
    if (end < 0) break;
    at = end + 1;
  }
  return out;
}

/// The Arabic of [surah]. Tanzil writes the Bismillah in front of the first
/// verse; it gets a line of its own here, letter for letter as it stands.
List<QuranVerse> uthmaniVerses(String file, int surah) {
  final verses = tanzilVerses(file, surah);
  return [
    for (final MapEntry(key: number, value: text) in verses.entries)
      if (number == 1 && hasOpening(surah)) ...[
        QuranVerse(0, text.split(' ').take(4).join(' ')),
        QuranVerse(1, text.split(' ').skip(4).join(' ')),
      ] else
        QuranVerse(number, text),
  ];
}

final _mark = RegExp(r'<(/?)([a-z]+)>|[^<]+', caseSensitive: false);

/// The words of a romanized line. Tanzil underlines the letters English lacks
/// and prints in bold what falls away before a pause.
List<List<ReadingPiece>> readingWords(String line) {
  final out = <List<ReadingPiece>>[[]];
  var underline = false, bold = false;
  for (final m in _mark.allMatches(line)) {
    if (m[2] case final tag?) {
      final on = m[1]!.isEmpty;
      // Any other mark changes nothing about the letters.
      switch (tag.toLowerCase()) {
        case 'u':
          underline = on;
        case 'b':
          bold = on;
      }
      continue;
    }
    for (final (i, part) in m[0]!.split(' ').indexed) {
      if (i > 0 && out.last.isNotEmpty) out.add([]);
      if (part.isNotEmpty) {
        out.last.add((text: part, underline: underline, bold: bold));
      }
    }
  }
  if (out.last.isEmpty) out.removeLast();
  return out;
}

/// Particles the romanized line sets apart and Arabic writes as one with the
/// word after them.
const _joined = {'ya': 'يَٰ', 'waya': 'وَيَٰ', 'awa': 'أَوَ', 'wa': 'وَ'};

/// Which Arabic word, counted from 1, each word of a romanized line belongs
/// to. Null when the two cannot be paired with certainty.
List<int>? pairWords(List<String> arabic, List<List<ReadingPiece>> reading) {
  final out = <int>[];
  var spare = reading.length - arabic.length, at = 0;
  for (var i = 0; i < reading.length; i++, at++) {
    if (at >= arabic.length) return null;
    out.add(at + 1);
    final word = reading[i].map((p) => p.text).join().toLowerCase();
    final start = _joined[word];
    if (spare > 0 && start != null && arabic[at].startsWith(start)) {
      if (++i >= reading.length) return null;
      out.add(at + 1);
      spare--;
    }
  }
  return at == arabic.length && spare == 0 ? out : null;
}

RecitationTimes? parseTimes(Object? words, Object? verses, Surah surah) {
  final list = object(object(words)['data'])['words'];
  if (list is! List || list.length > 60000) return null;
  final out = <({int verse, int word, int ms, int endMs})>[];
  for (final w in list) {
    if (w is! List || w.length < 4 || w.take(4).any((n) => n is! int)) {
      return null;
    }
    final (verse, word, ms, end) = (
      w[0] as int,
      w[1] as int,
      w[2] as int,
      w[3] as int,
    );
    if (verse < 1 || verse > surah.verses || word < 1 || ms < 0 || end < ms) {
      return null;
    }
    out.add((verse: verse, word: word, ms: ms, endMs: end));
  }
  if (out.isEmpty) return null;
  out.sort((a, b) => a.ms.compareTo(b.ms));
  int? opening;
  final whole = object(object(verses)['data'])['ayahs'];
  if (whole is List && hasOpening(surah.number)) {
    for (final v in whole) {
      if (v is List && v.length > 1 && v[0] == 0 && v[1] is int) {
        opening ??= v[1] as int;
      }
    }
  }
  return RecitationTimes(out, opening: opening);
}

QuranTranslation? parseTranslation(
  Object? data,
  Surah surah, {
  required String by,
  required String version,
}) {
  final list = object(data)['result'];
  if (list is! List || list.length != surah.verses) return null;
  final out = <({String text, String notes})>[];
  for (final (i, row) in list.indexed) {
    final v = object(row);
    final text = '${v['translation'] ?? ''}'.trim();
    if ('${v['sura']}' != '${surah.number}' ||
        '${v['aya']}' != '${i + 1}' ||
        text.isEmpty) {
      return null;
    }
    out.add((text: text, notes: '${v['footnotes'] ?? ''}'.trim()));
  }
  return QuranTranslation(by, version, out);
}

/// Finds the text and times of a surah and keeps them in [dir], so what was
/// opened or downloaded once is there without a connection.
class QuranClient {
  final Dio http;
  final Directory dir;

  /// The Arabic that comes with Breeze.
  final Future<String> Function() arabic;
  final int Function() now;
  QuranClient(this.http, this.dir, this.arabic, {int Function()? now})
    : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// QuranEnc asks for its latest edition, so copies are looked at again after
  /// this long. The old one is shown meanwhile.
  static const _fresh = 7 * Duration.millisecondsPerDay;
  static const _romanized = 'https://tanzil.net/trans/en.transliteration';
  static const _times = 'https://api.mp3quran.net/v4/recitations';
  static const _published = 'https://quranenc.com/api/v1';
  static const _all = 6236;

  final _running = <String, Future<Object?>>{};
  Future<Map<String, String>>? _versions;

  File _file(String name) => File('${dir.path}${Platform.pathSeparator}$name');

  Future<Object?> _get(String url) async {
    final response = await http.get<Object?>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    return response.data;
  }

  Future<Object?> _json(String url) async {
    final data = await _get(url);
    return data is String ? jsonDecode(data) : data;
  }

  /// The kept copy of [name], or a new one from [fetch] when there is none or
  /// it is not [good]. An old copy is replaced for the next time.
  Future<Object?> _kept(
    String name,
    Future<Object?> Function() fetch,
    bool Function(Object? data) good,
  ) => _running[name] ??=
      () async {
        final file = _file(name);
        Object? saved;
        var at = 0;
        try {
          if (await file.exists()) {
            final all = object(jsonDecode(await file.readAsString()));
            if (good(all['data']))
              (saved, at) = (all['data'], integer(all['at']));
          }
        } catch (_) {
          // Unreadable: it is fetched again.
        }
        Future<Object?> renew() async {
          final data = await fetch();
          if (!good(data)) return null;
          try {
            await dir.create(recursive: true);
            final temp = File('${file.path}.tmp');
            await temp.writeAsString(
              jsonEncode({'at': now(), 'data': data}),
              flush: true,
            );
            await temp.rename(file.path);
          } on FileSystemException {
            // No room to keep it: it can still be read now.
          }
          return data;
        }

        if (saved == null) {
          try {
            return await renew();
          } catch (_) {
            return null;
          }
        }
        if (now() - at > _fresh) {
          unawaited(renew().then<void>((_) {}, onError: (Object _) {}));
        }
        return saved;
      }().whenComplete(() {
        // Not returned: it is this very future, which would wait for itself.
        unawaited(_running.remove(name));
      });

  Future<List<QuranVerse>> verses(Surah surah) async =>
      uthmaniVerses(await arabic(), surah.number);

  /// The romanized lines of [surah]. They come as one file for the whole Quran.
  Future<Map<int, String>> readings(Surah surah) async {
    final file = await _kept(
      'transliteration.json',
      () => _get(_romanized),
      (data) =>
          data is String &&
          RegExp(r'^\d+\|\d+\|\S', multiLine: true).allMatches(data).length ==
              _all,
    );
    if (file is! String) return const {};
    final all = tanzilVerses(file, surah.number);
    if (all.length != surah.verses) return const {};
    return {
      ...all,
      if (hasOpening(surah.number)) 0: tanzilVerses(file, 1)[1] ?? '',
    };
  }

  Future<String> _version(String key) async {
    final all = await (_versions ??= () async {
      final list = object(await _json('$_published/translations/list'));
      return {
        for (final t in rows(list['translations']))
          '${t['key']}': '${t['version'] ?? ''}',
      };
    }());
    return all[key] ?? '';
  }

  /// The published translation of [surah] for [language].
  Future<QuranTranslation?> translation(Surah surah, String language) async {
    final edition = translationFor(language);
    QuranTranslation? read(Object? data) => parseTranslation(
      data,
      surah,
      by: edition.by,
      version: '${object(data)['version'] ?? ''}',
    );
    return read(
      await _kept('${edition.key}-${surah.number}.json', () async {
        final data = object(
          await _json(
            '$_published/translation/sura/${edition.key}/${surah.number}',
          ),
        );
        var version = '';
        try {
          version = await _version(edition.key);
        } catch (_) {
          _versions = null; // Asked again with the next surah.
        }
        return {'result': data['result'], 'version': version};
      }, (data) => read(data) != null),
    );
  }

  /// When each word is heard in the recording [code] of [surah].
  Future<RecitationTimes?> times(String code, Surah surah) async {
    RecitationTimes? read(Object? data) =>
        parseTimes(object(data)['words'], object(data)['verses'], surah);
    return read(
      await _kept(
        'times-${code.replaceAll('/', '-')}-${surah.number}.json',
        () async {
          final at = '$_times/$code/surahs/${surah.number}';
          final verses = _json(
            '$at/ayah-timings',
          ).then<Object?>((v) => v, onError: (Object _) => null);
          return {
            'words': await _json('$at/word-timings'),
            'verses': await verses,
          };
        },
        (data) => read(data) != null,
      ),
    );
  }

  /// All there is about [surah], growing as it is found: the Arabic at once,
  /// the rest as it arrives. What cannot be had is left out.
  Stream<QuranPage> open(Surah surah, String language, {String? code}) async* {
    var page = QuranPage(surah, await verses(surah));
    yield page;
    final parts = <Future<QuranPage Function()>>[
      readings(surah).then(
        (r) =>
            () => page.copyWith(readings: r),
      ),
      translation(surah, language).then(
        (t) =>
            () => page.copyWith(translation: t),
      ),
      if (hasOpening(surah.number))
        translation(surahs.first, language).then(
          (t) =>
              () => page.copyWith(opening: t?.verses.first),
        ),
      if (code != null)
        times(code, surah).then(
          (t) =>
              () => page.copyWith(times: t),
        ),
    ];
    await for (final add in Stream.fromFutures(parts)) {
      yield page = add();
    }
    yield page = page.copyWith(complete: true);
  }

  /// Gets all of it, to be read later without a connection.
  Future<void> keep(Surah surah, String language, {String? code}) =>
      open(surah, language, code: code).drain<void>();
}
