import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:breeze_next/src/parcel.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

void main() {
  final key = Uint8List.fromList(List.generate(32, (i) => i * 7 & 255));
  final file = Parcel.seal([
    (
      words: ['Correct horse!', 'cavalo certo', '正しい馬'],
      key: key,
      parts: [
        {'a': utf8.encode('first'), 'b': Uint8List(0)},
        {'c': Uint8List.fromList(List.generate(5000, (i) => i & 255))},
      ],
    ),
    (
      words: ['battery staple'],
      key: Uint8List.fromList(List.filled(32, 9)),
      parts: [
        {'a': utf8.encode('other')},
      ],
    ),
  ], random: Random(5));

  test('the cipher and the stretching are the standard ones', () {
    // RFC 8439, 2.4.2.
    final out = chacha20(
      List.generate(32, (i) => i),
      hex('000000000000004a00000000'),
      utf8.encode(
        "Ladies and Gentlemen of the class of '99: If I could offer you only "
        'one tip for the future, sunscreen would be it.',
      ),
      counter: 1,
    );
    expect(out.sublist(0, 16), hex('6e2e359a2568f98041ba0728dd0d6981'));
    expect(
      out.sublist(out.length - 10),
      hex('b40b8eedf2785e42874d'.substring(0, 20)),
    );
    // RFC 7914, 11: PBKDF2-HMAC-SHA-256.
    expect(
      Parcel.stretch(utf8.encode('passwd'), utf8.encode('salt'), 1),
      hex('55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc'),
    );
  });

  test('words open their set, however they are written', () {
    for (final words in [
      'correct horse',
      'CORRECT  HORSE',
      'correcthorse.',
      'Cavalo, certo',
      '「正しい馬。」',
    ]) {
      expect(Parcel.key(file, words), key, reason: words);
    }
    expect(
      Parcel.key(Uint8List.sublistView(file, 0, Parcel.head), 'correct horse'),
      key,
    );
    final other = Parcel.key(file, 'battery staple')!;
    expect(utf8.decode(Parcel.open(file, other, 0)!['a']!), 'other');
    for (final words in ['', 'cor', 'correct hors', 'correct horses', '1234']) {
      expect(Parcel.key(file, words), isNull, reason: words);
    }
  });

  test('a set gives its files back, and nothing without its key', () {
    final first = Parcel.open(file, key, 0)!;
    expect(first.keys, ['a', 'b']);
    expect(utf8.decode(first['a']!), 'first');
    expect(first['b'], isEmpty);
    expect(Parcel.open(file, key, 1)!['c'], hasLength(5000));
    expect(Parcel.open(file, key, 2), isNull);
    expect(Parcel.open(file, List.filled(32, 1), 0), isNull);
    // One changed byte anywhere in a set is noticed.
    final bad = Uint8List.fromList(file);
    for (var i = Parcel.head + 16 * 24; i < bad.length; i++) {
      bad[i] ^= 1;
    }
    expect(Parcel.open(bad, key, 0), isNull);
    expect(Parcel.open(Uint8List(40), key, 0), isNull);
    expect(Parcel.key(Uint8List(40), 'correct horse'), isNull);
  });

  test('the file says nothing about itself', () {
    final text = latin1.decode(file);
    for (final word in ['first', 'other', 'horse', 'certo']) {
      expect(text.contains(word), isFalse);
    }
  });
}
