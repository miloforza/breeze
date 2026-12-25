import 'dart:async';
import 'package:dio/dio.dart';
import 'json.dart';

/// Writing systems whose words many listeners cannot read aloud.
final _foreign = RegExp(
  r'[\u0370-\u03FF\u0400-\u04FF\u0590-\u06FF\u0900-\u0E7F\u3040-\u30FF'
  r'\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF]',
);
bool needsRomanization(Iterable<String> lines) => lines.any(_foreign.hasMatch);

const _initial = [
  'g', 'kk', 'n', 'd', 'tt', 'r', 'm', 'b', 'pp', 's', 'ss', '', 'j', //
  'jj', 'ch', 'k', 't', 'p', 'h',
];
const _vowel = [
  'a', 'ae', 'ya', 'yae', 'eo', 'e', 'yeo', 'ye', 'o', 'wa', 'wae', 'oe', //
  'yo', 'u', 'wo', 'we', 'wi', 'yu', 'eu', 'ui', 'i',
];
const _final = [
  '', 'k', 'k', 'k', 'n', 'n', 'n', 't', 'l', 'k', 'm', 'l', 'l', 'l', //
  'p', 'l', 'm', 'p', 'p', 't', 't', 'ng', 't', 't', 'k', 't', 'p', 't',
];

/// A final consonant moves on to a following vowel: 음악 is eumak.
const _linked = {
  1: 'g', 2: 'kk', 4: 'n', 7: 'd', 8: 'r', 16: 'm', 17: 'b', 19: 's', //
  20: 'ss', 22: 'j', 23: 'ch', 24: 'k', 25: 't', 26: 'p',
};

const _kana = {
  'あ': 'a', 'い': 'i', 'う': 'u', 'え': 'e', 'お': 'o', 'か': 'ka', 'き': 'ki', //
  'く': 'ku', 'け': 'ke', 'こ': 'ko', 'さ': 'sa', 'し': 'shi', 'す': 'su',
  'せ': 'se', 'そ': 'so', 'た': 'ta', 'ち': 'chi', 'つ': 'tsu', 'て': 'te',
  'と': 'to', 'な': 'na', 'に': 'ni', 'ぬ': 'nu', 'ね': 'ne', 'の': 'no',
  'は': 'ha', 'ひ': 'hi', 'ふ': 'fu', 'へ': 'he', 'ほ': 'ho', 'ま': 'ma',
  'み': 'mi', 'む': 'mu', 'め': 'me', 'も': 'mo', 'や': 'ya', 'ゆ': 'yu',
  'よ': 'yo', 'ら': 'ra', 'り': 'ri', 'る': 'ru', 'れ': 're', 'ろ': 'ro',
  'わ': 'wa', 'を': 'o', 'ん': 'n', 'が': 'ga', 'ぎ': 'gi', 'ぐ': 'gu',
  'げ': 'ge', 'ご': 'go', 'ざ': 'za', 'じ': 'ji', 'ず': 'zu', 'ぜ': 'ze',
  'ぞ': 'zo', 'だ': 'da', 'ぢ': 'ji', 'づ': 'zu', 'で': 'de', 'ど': 'do',
  'ば': 'ba', 'び': 'bi', 'ぶ': 'bu', 'べ': 'be', 'ぼ': 'bo', 'ぱ': 'pa',
  'ぴ': 'pi', 'ぷ': 'pu', 'ぺ': 'pe', 'ぽ': 'po', 'ゔ': 'vu', 'ぁ': 'a',
  'ぃ': 'i', 'ぅ': 'u', 'ぇ': 'e', 'ぉ': 'o', 'ゃ': 'ya', 'ゅ': 'yu',
  'ょ': 'yo',
};
const _letters = {
  // Cyrillic
  'а': 'a', 'б': 'b', 'в': 'v', 'г': 'g', 'д': 'd', 'е': 'e', 'ё': 'yo', //
  'ж': 'zh', 'з': 'z', 'и': 'i', 'й': 'y', 'к': 'k', 'л': 'l', 'м': 'm',
  'н': 'n', 'о': 'o', 'п': 'p', 'р': 'r', 'с': 's', 'т': 't', 'у': 'u',
  'ф': 'f', 'х': 'kh', 'ц': 'ts', 'ч': 'ch', 'ш': 'sh', 'щ': 'shch',
  'ъ': '', 'ы': 'y', 'ь': '', 'э': 'e', 'ю': 'yu', 'я': 'ya', 'і': 'i',
  'ї': 'yi', 'є': 'ye', 'ґ': 'g',
  // Greek
  'α': 'a', 'ά': 'a', 'β': 'v', 'γ': 'g', 'δ': 'd', 'ε': 'e', 'έ': 'e',
  'ζ': 'z', 'η': 'i', 'ή': 'i', 'θ': 'th', 'ι': 'i', 'ί': 'i', 'ϊ': 'i',
  'κ': 'k', 'λ': 'l', 'μ': 'm', 'ν': 'n', 'ξ': 'x', 'ο': 'o', 'ό': 'o',
  'π': 'p', 'ρ': 'r', 'σ': 's', 'ς': 's', 'τ': 't', 'υ': 'y', 'ύ': 'y',
  'φ': 'f', 'χ': 'ch', 'ψ': 'ps', 'ω': 'o', 'ώ': 'o',
};

/// Katakana reads like hiragana.
String _hiragana(int code) =>
    String.fromCharCode(code >= 0x30A1 && code <= 0x30F6 ? code - 0x60 : code);

/// Reads Hangul, kana, Cyrillic and Greek aloud in Latin letters, on the
/// device. Null when the line has other scripts, such as kanji, whose reading
/// needs a dictionary.
String? romanizeLocally(String line) {
  final out = StringBuffer();
  final chars = line.runes.toList();
  var double = false;
  for (var i = 0; i < chars.length; i++) {
    final code = chars[i];
    if (code >= 0xAC00 && code <= 0xD7A3) {
      final n = code - 0xAC00;
      final before = i > 0 ? chars[i - 1] - 0xAC00 : -1;
      final carried = before >= 0 && before < 11172 && n ~/ 588 == 11
          ? _linked[before % 28]
          : null;
      final next = i + 1 < chars.length ? chars[i + 1] - 0xAC00 : -1;
      final moves =
          next >= 0 && next < 11172 && next ~/ 588 == 11 && _linked[n % 28] != null;
      out
        ..write(carried ?? _initial[n ~/ 588])
        ..write(_vowel[n % 588 ~/ 28])
        ..write(moves ? '' : _final[n % 28]);
      continue;
    }
    final c = _hiragana(code);
    if (c == 'っ') {
      double = true;
      continue;
    }
    if (c == 'ー') {
      final said = out.toString();
      if (said.isNotEmpty) out.write(said[said.length - 1]);
      continue;
    }
    if (_kana[c] case var sound?) {
      final said = out.toString();
      // トゥ is tu, ファ fa and チェ che; せぇ only holds the vowel.
      if ('ぁぃぅぇぉ'.contains(c) &&
          RegExp(r'(?:f|v|w|t|d|sh|ch|j|ts)[aiueo]$').hasMatch(said) &&
          !said.endsWith(sound) &&
          const {'ふ', 'ゔ', 'て', 'で', 'と', 'ど', 'し', 'ち', 'じ', 'つ'}.contains(
            i > 0 ? _hiragana(chars[i - 1]) : '',
          )) {
        out
          ..clear()
          ..write(said.substring(0, said.length - 1))
          ..write(sound);
        continue;
      }
      if ('ぃぇぉ'.contains(c) &&
          i > 0 &&
          _hiragana(chars[i - 1]) == 'う' &&
          said.endsWith('u')) {
        out
          ..clear()
          ..write('${said.substring(0, said.length - 1)}w$sound');
        continue;
      }
      if ('ゃゅょ'.contains(c) && said.endsWith('i')) {
        // き + ゃ is kya, but し + ゃ is sha.
        final base = said.substring(0, said.length - 1);
        final soft = RegExp(r'(sh|ch|j)$').hasMatch(base);
        out
          ..clear()
          ..write(base)
          ..write(soft ? sound.substring(1) : sound);
        continue;
      }
      if (double) sound = (sound.startsWith('ch') ? 't' : sound[0]) + sound;
      double = false;
      out.write(sound);
      continue;
    }
    final lower = c.toLowerCase();
    if (_letters[lower] case final sound?) {
      out.write(
        lower == c || sound.isEmpty
            ? sound
            : sound[0].toUpperCase() + sound.substring(1),
      );
      continue;
    }
    if (_foreign.hasMatch(c)) return null;
    out.write(c);
  }
  return out.toString();
}

final _hira = RegExp(r'[\u3041-\u3096]');

/// Words Google reads wrongly on their own, written as they sound. Only for
/// asking how a line is read; the lyrics themselves stay.
final _readAs = [
  (RegExp(r'(?<![\u4E00-\u9FFF\d０-９々])日(?![\u4E00-\u9FFF々])'), 'ひ'),
  (RegExp(r'(?<![\u4E00-\u9FFF\d])[二2２]人(?![\u4E00-\u9FFF])'), 'ふたり'),
  (RegExp(r'(?<![\u4E00-\u9FFF\d])[一1１]人(?![\u4E00-\u9FFF])'), 'ひとり'),
  (RegExp('一つ'), 'ひとつ'),
  (RegExp('二つ'), 'ふたつ'),
  (RegExp('社会人'), 'シャカイジン'),
  (RegExp('[逢会遭]いた'), 'あいた'),
  (RegExp('[逢会遭]え'), 'あえ'),
];
String _asSaid(String line) =>
    _readAs.fold(line, (l, r) => l.replaceAll(r.$1, r.$2));

/// Google writes づ as dzu, everyone else as zu.
String _tidy(String read) =>
    read.replaceAll('dzu', 'zu').replaceAll('Dzu', 'Zu');

/// What to show under each line; empty where nothing is needed.
typedef LyricExtras = ({List<String> translations, List<String> romanizations});

/// Translates and romanizes lyrics through Google Translate's public page
/// service, without any account. Only used after the listener turns it on.
class LyricsTranslator {
  static const timeout = Duration(seconds: 8);
  static const _split = ' | ', _together = 5;
  final Dio http;
  final _cache = <String, Future<({List<String> said, List<String> read, String from})>>{};
  LyricsTranslator(this.http);

  Future<({List<String> said, List<String> read, String from})> _ask(
    List<String> lines,
    String target, {
    bool aloud = false,
  }) {
    final key = '$target$aloud\n${lines.join('\n')}';
    if (_cache.length > 20) _cache.remove(_cache.keys.first);
    return _cache[key] ??= (aloud ? _aloud(lines) : _fetch(lines, target))
      ..ignore();
  }

  /// Google reads a few lines at a time far better than a whole song. A line
  /// that comes back is asked once.
  Future<({List<String> said, List<String> read, String from})> _aloud(
    List<String> lines,
  ) async {
    final once = lines.where(_foreign.hasMatch).toSet().toList();
    final from = lines.any(_hira.hasMatch) ? 'ja' : 'auto';
    final parts = [
      for (var i = 0; i < once.length; i += _together)
        once.skip(i).take(_together).toList(),
    ];
    final read = <String, String>{};
    // A handful of requests at once, not one for every group.
    for (var i = 0; i < parts.length; i += 4) {
      final four = parts.skip(i).take(4).toList();
      final answers = await Future.wait([
        for (final p in four) _fetch(p, 'en', from: from),
      ]);
      for (final (n, a) in answers.indexed) {
        read.addAll(Map.fromIterables(four[n], a.read));
      }
    }
    return (
      said: const <String>[],
      read: [for (final l in lines) read[l] ?? ''],
      from: from,
    );
  }

  Future<({List<String> said, List<String> read, String from})> _fetch(
    List<String> lines,
    String target, {
    String from = 'auto',
  }) async {
    final said = <String>[], read = <String>[];
    final source = from;
    from = '';
    // Long texts are refused, so several lines travel together.
    for (var i = 0; i < lines.length;) {
      final part = <String>[];
      var size = 0;
      while (i < lines.length && (part.isEmpty || size + lines[i].length < 1200)) {
        final line = lines[i++].replaceAll('|', '/');
        size += line.length + 3;
        part.add(line);
      }
      final response = await http.get<Object?>(
        'https://translate.googleapis.com/translate_a/single',
        queryParameters: {
          'client': 'gtx',
          'sl': source,
          'tl': target,
          'dt': ['t', 'rm'],
          'q': part.join(_split),
        },
        options: Options(
          listFormat: ListFormat.multi,
          responseType: ResponseType.json,
        ),
      ).timeout(timeout);
      final data = response.data;
      final body = data is String ? decodeList(data) : data as List;
      if (body.length > 2 && body[2] is String) from = body[2] as String;
      final a = StringBuffer(), b = StringBuffer();
      for (final row in (body[0] as List).whereType<List<Object?>>()) {
        if (row.isNotEmpty && row[0] is String) a.write(row[0]);
        if (row.length > 3 && row[3] is String) b.write(row[3]);
      }
      List<String> cut(StringBuffer text) {
        final parts = text.toString().split('|').map((s) => s.trim()).toList();
        return parts.length == part.length
            ? parts
            : List.filled(part.length, '');
      }

      said.addAll(cut(a));
      read.addAll(cut(b));
    }
    return (said: said, read: read, from: from);
  }

  Future<List<String>> translate(List<String> lines, String target) async {
    final answer = await _ask(lines, target);
    if (answer.from.isNotEmpty &&
        answer.from.split('-').first == target.split('-').first) {
      return List.filled(lines.length, '');
    }
    return [
      for (final (i, line) in lines.indexed)
        answer.said[i].toLowerCase() == line.trim().toLowerCase()
            ? ''
            : answer.said[i],
    ];
  }

  /// On the device where possible. Lines with hiragana are sentences: Google
  /// parts their words and knows は as wa, so it is asked first.
  Future<List<String>> romanize(List<String> lines) async {
    final out = [
      for (final line in lines)
        _foreign.hasMatch(line) ? romanizeLocally(line) : '',
    ];
    // Google spells トゥルル out letter by letter.
    final sentences = [
      for (final line in lines)
        _hira.hasMatch(line) && !RegExp('[トドとど][ゥぅ]').hasMatch(line),
    ];
    if (!out.contains(null) && !sentences.contains(true)) {
      return [for (final s in out) s!];
    }
    final List<String> read;
    try {
      // Any target gives the same reading; English is the most complete.
      read = (await _ask([for (final l in lines) _asSaid(l)], 'en', aloud: true)).read;
    } catch (_) {
      // Without a connection, lines in kana can still be read.
      if (out.contains(null)) rethrow;
      return [for (final s in out) s!];
    }
    return [
      for (final (i, s) in out.indexed)
        s == null || sentences[i] && read[i].isNotEmpty ? _tidy(read[i]) : s,
    ];
  }
}
