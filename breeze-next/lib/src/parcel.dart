import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'lyrics.dart' show foldAccents;

/// One file that holds any number of locked sets of files. Words open a set.
/// The file itself only looks like noise: not how many sets there are, how many
/// words fit, nor how long either is.
///
/// salt 16 | 64 places for a key, 48 each | 16 places for an entry, 24 each |
/// the sets. What is not used is random.
abstract final class Parcel {
  static const _salt = 16, _keys = 64, _key = 48, _entries = 16, _entry = 24;
  static const _rounds = 6000;

  /// The part needed to try words, so not all of it has to be handed over.
  static const head = _salt + _keys * _key;
  static const _body = head + _entries * _entry;

  /// Only the letters count.
  static String plain(String words) => foldAccents(
    words.toLowerCase(),
  ).replaceAll(RegExp(r'[^\p{L}]', unicode: true), '');

  static Uint8List _mac(List<int> key, List<int> data) =>
      Uint8List.fromList(Hmac(sha256, key).convert(data).bytes);

  /// PBKDF2 with SHA-256, one block.
  static Uint8List stretch(List<int> secret, List<int> salt, int rounds) {
    final mac = Hmac(sha256, secret);
    var last = mac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = Uint8List.fromList(last);
    for (var n = 1; n < rounds; n++) {
      last = mac.convert(last).bytes;
      for (var i = 0; i < 32; i++) {
        out[i] ^= last[i];
      }
    }
    return out;
  }

  static bool _same(List<int> a, List<int> b) {
    var off = a.length ^ b.length;
    for (var i = 0; i < min(a.length, b.length); i++) {
      off |= a[i] ^ b[i];
    }
    return off == 0;
  }

  static Uint8List _xor(List<int> a, List<int> b) =>
      Uint8List.fromList([for (var i = 0; i < a.length; i++) a[i] ^ b[i]]);

  /// The key [words] stand for, or null. Slow on purpose: call it off the
  /// main thread. [file] may be just the [head].
  static Uint8List? key(Uint8List file, String words) {
    final secret = plain(words);
    if (secret.length < 4 || file.length < head) return null;
    final k = stretch(
      utf8.encode(secret),
      Uint8List.sublistView(file, 0, _salt),
      _rounds,
    );
    for (var i = 0; i < _keys; i++) {
      final at = _salt + i * _key;
      final locked = Uint8List.sublistView(file, at, at + 32);
      final tag = Uint8List.sublistView(file, at + 32, at + _key);
      if (_same(_mac(k, [i, 1, ...locked]).sublist(0, 16), tag)) {
        return _xor(locked, _mac(k, [i, 0]));
      }
    }
    return null;
  }

  /// The files of [part], or null when [key] does not fit or it is damaged.
  static Map<String, Uint8List>? open(Uint8List file, List<int> key, int part) {
    if (file.length < _body) return null;
    final id = _mac(key, [part, 2]).sublist(0, 16);
    for (var i = 0; i < _entries; i++) {
      final at = head + i * _entry;
      if (!_same(id, Uint8List.sublistView(file, at, at + 16))) continue;
      final place = ByteData.sublistView(
        _xor(
          Uint8List.sublistView(file, at + 16, at + _entry),
          _mac(key, [part, 3]),
        ),
      );
      final from = place.getUint32(0), size = place.getUint32(4);
      if (from + size > file.length || size < 44) return null;
      final box = Uint8List.sublistView(file, from, from + size);
      final data = Uint8List.sublistView(box, 12, size - 32);
      final tag = _mac(
        _mac(key, [part, 5]),
        Uint8List.sublistView(box, 0, size - 32),
      );
      if (!_same(tag, Uint8List.sublistView(box, size - 32))) return null;
      return _files(
        chacha20(
          _mac(key, [part, 4]),
          Uint8List.sublistView(box, 0, 12),
          data,
          counter: 1,
        ),
      );
    }
    return null;
  }

  static Map<String, Uint8List> _files(Uint8List all) {
    final read = ByteData.sublistView(all), out = <String, Uint8List>{};
    var at = 0;
    while (at < all.length) {
      final name = all[at++];
      final id = utf8.decode(Uint8List.sublistView(all, at, at += name));
      final size = read.getUint32(at);
      at += 4;
      out[id] = Uint8List.sublistView(all, at, at += size);
    }
    return out;
  }

  /// Makes the file. Each set: the words that open it, its key, its parts.
  static Uint8List seal(
    List<
      ({List<String> words, Uint8List key, List<Map<String, Uint8List>> parts})
    >
    sets, {
    Random? random,
  }) {
    final rnd = random ?? Random.secure();
    Uint8List noise(int n) =>
        Uint8List.fromList([for (var i = 0; i < n; i++) rnd.nextInt(256)]);
    final top = noise(_body), body = BytesBuilder();
    final salt = Uint8List.sublistView(top, 0, _salt);
    final keys = [for (var i = 0; i < _keys; i++) i]..shuffle(rnd);
    final entries = [for (var i = 0; i < _entries; i++) i]..shuffle(rnd);
    for (final set in sets) {
      for (final words in {...set.words.map(plain)}) {
        final i = keys.removeLast(), at = _salt + i * _key;
        final k = stretch(utf8.encode(words), salt, _rounds);
        final locked = _xor(set.key, _mac(k, [i, 0]));
        top
          ..setAll(at, locked)
          ..setAll(at + 32, _mac(k, [i, 1, ...locked]).sublist(0, 16));
      }
      for (final (part, files) in set.parts.indexed) {
        final all = BytesBuilder();
        files.forEach((id, bytes) {
          final name = utf8.encode(id);
          all
            ..addByte(name.length)
            ..add(name)
            ..add(Uint8List(4)..buffer.asByteData().setUint32(0, bytes.length))
            ..add(bytes);
        });
        final nonce = noise(12);
        final data = chacha20(
          _mac(set.key, [part, 4]),
          nonce,
          all.takeBytes(),
          counter: 1,
        );
        final box = Uint8List.fromList([...nonce, ...data]);
        body.add(noise(200 + rnd.nextInt(4000)));
        final place = Uint8List(8);
        place.buffer.asByteData()
          ..setUint32(0, _body + body.length)
          ..setUint32(4, box.length + 32);
        final at = head + entries.removeLast() * _entry;
        top
          ..setAll(at, _mac(set.key, [part, 2]).sublist(0, 16))
          ..setAll(at + 16, _xor(place, _mac(set.key, [part, 3])));
        body
          ..add(box)
          ..add(_mac(_mac(set.key, [part, 5]), box));
      }
    }
    body.add(noise(200 + rnd.nextInt(4000)));
    return Uint8List.fromList([...top, ...body.takeBytes()]);
  }
}

/// ChaCha20 as in RFC 8439.
Uint8List chacha20(
  List<int> key,
  List<int> nonce,
  Uint8List data, {
  int counter = 0,
}) {
  final k = ByteData.sublistView(Uint8List.fromList(key));
  final n = ByteData.sublistView(Uint8List.fromList(nonce));
  final start = Uint32List.fromList([
    0x61707865,
    0x3320646e,
    0x79622d32,
    0x6b206574,
    for (var i = 0; i < 8; i++) k.getUint32(i * 4, Endian.little),
    counter,
    for (var i = 0; i < 3; i++) n.getUint32(i * 4, Endian.little),
  ]);
  final x = Uint32List(16), out = Uint8List(data.length);
  void mix(int a, int b, int c, int d) {
    x[a] += x[b];
    var v = x[d] ^ x[a];
    x[d] = v << 16 | v >>> 16;
    x[c] += x[d];
    v = x[b] ^ x[c];
    x[b] = v << 12 | v >>> 20;
    x[a] += x[b];
    v = x[d] ^ x[a];
    x[d] = v << 8 | v >>> 24;
    x[c] += x[d];
    v = x[b] ^ x[c];
    x[b] = v << 7 | v >>> 25;
  }

  for (var at = 0; at < data.length; at += 64) {
    x.setAll(0, start);
    for (var i = 0; i < 10; i++) {
      mix(0, 4, 8, 12);
      mix(1, 5, 9, 13);
      mix(2, 6, 10, 14);
      mix(3, 7, 11, 15);
      mix(0, 5, 10, 15);
      mix(1, 6, 11, 12);
      mix(2, 7, 8, 13);
      mix(3, 4, 9, 14);
    }
    final end = min(64, data.length - at);
    for (var i = 0; i < 16; i++) {
      x[i] += start[i];
    }
    for (var i = 0; i < end; i++) {
      out[at + i] = data[at + i] ^ (x[i >> 2] >>> (8 * (i & 3)));
    }
    start[12]++;
  }
  return out;
}
