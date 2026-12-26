import 'dart:async';
import 'dart:convert';
import 'package:breeze_next/breeze_next.dart';
import 'package:dio/dio.dart' show RequestOptions;
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

/// Made-up values, only for these tests.
const _token = 'made-up-token-0000-1111';
final _key = 'a1' * 16, _secret = 'b2' * 16;

class _Refusing implements SecureStorage {
  @override
  Future<String?> read(String key) async => throw StateError('none');
  @override
  Future<void> write(String key, String? value) async =>
      throw StateError('none');
}

class _Rig {
  final sent = <RequestOptions>[];
  final Vault vault = Vault();
  Json? stored;
  DateTime time = DateTime.utc(2026, 12, 24, 12);
  (int, Object) Function(RequestOptions o)? answer;
  late Scrobbler s = make();

  Scrobbler make({SecureStorage? secure, String key = '', String secret = ''}) =>
      Scrobbler(
        stub((o) {
          sent.add(o);
          return answer?.call(o) ?? _yes(o);
        }),
        vault: secure ?? vault,
        load: () async => stored,
        save: (j) async => stored = jsonDecode(jsonEncode(j)) as Json,
        now: () => time,
        appKey: key,
        appSecret: secret,
      );

  (int, Object) _yes(RequestOptions o) {
    if (o.uri.path.endsWith('validate-token')) {
      return (200, {'valid': true, 'user_name': 'listener'});
    }
    return switch (o.data is Map ? (o.data as Map)['method'] : null) {
      'auth.getToken' => (200, {'token': 'tok'}),
      'auth.getSession' => (
        200,
        {
          'session': {'name': 'listener', 'key': 'made-up-session'},
        },
      ),
      _ => (200, {'status': 'ok'}),
    };
  }

  Iterable<Map<Object?, Object?>> of(String kind) => sent
      .map((o) => o.data)
      .whereType<Map<Object?, Object?>>()
      .where((d) => d['listen_type'] == kind || d['method'] == kind);

  void play(Track t, double seconds) {
    s.heard(t, started: true);
    for (var i = 0.0; i < seconds; i += 5) {
      s.heard(t, seconds: 5);
    }
  }

  /// Counts turns and not milliseconds, which pass by unused on a busy machine.
  Future<void> settle() => pumpEventQueue(times: 200);
}

Track _long(int i, int seconds) =>
    Track.fromJson({...song(i).toJson(), 'duration': seconds});

void main() {
  test('off until connected; the token is only in the password store', () async {
    final r = _Rig();
    await r.s.start();
    r.play(song(1), 400);
    await r.settle();
    expect(r.sent, isEmpty);
    await r.s.connectListenBrainz(_token);
    expect(r.s.enabled(ScrobbleService.listenbrainz), isTrue);
    expect(r.s.name(ScrobbleService.listenbrainz), 'listener');
    expect(jsonEncode(r.stored), isNot(contains(_token)));
    expect(r.vault.values.values.single, contains(_token));
  });

  test('without a password store nothing is saved anywhere', () async {
    final r = _Rig();
    r.s = r.make(secure: _Refusing());
    await expectLater(
      r.s.connectListenBrainz(_token),
      throwsA(isA<ScrobbleError>()),
    );
    expect(r.s.connected(ScrobbleService.listenbrainz), isFalse);
    expect(r.stored, isNull);
  });

  test('sent at half of the song or four minutes, and once', () async {
    final r = _Rig();
    await r.s.connectListenBrainz(_token);
    r.sent.clear();
    r.play(_long(1, 200), 95);
    await r.settle();
    expect(r.of('playing_now'), hasLength(1));
    expect(r.of('single'), isEmpty, reason: '95 of 200 seconds');
    r.s.heard(_long(1, 200), seconds: 5);
    r.s.heard(_long(1, 200), seconds: 60);
    await r.settle();
    final one = object((r.of('single').single['payload'] as List).single);
    expect(one['listened_at'], r.time.millisecondsSinceEpoch ~/ 1000);
    expect(object(one['track_metadata'])['track_name'], song(1).title);

    r.play(_long(2, 3000), 235);
    await r.settle();
    expect(r.of('single'), hasLength(1));
    r.s.heard(_long(2, 3000), seconds: 5);
    await r.settle();
    expect(r.of('single'), hasLength(2));
    // The same song again is a new listen.
    r.play(_long(2, 3000), 240);
    await r.settle();
    expect(r.of('single'), hasLength(3));
  });

  test('radio, podcasts, recitations and clips are left out', () {
    expect(Listen.of(customStation('https://radio.example/live'), 1), isNull);
    expect(
      Listen.of(parseFeed('https://radio.example/feed', rss).episodes.first, 1),
      isNull,
    );
    expect(
      Listen.of(Track.fromJson({...song(1).toJson(), 'kind': 'quran'}), 1),
      isNull,
    );
    expect(Listen.of(_long(1, 25), 1), isNull);
    expect(Listen.of(song(1), 1), isNotNull);
  });

  test('what could not be sent waits, survives a restart, and goes out', () async {
    final r = _Rig();
    await r.s.connectListenBrainz(_token);
    r.answer = (_) => throw StateError('offline');
    r
      ..play(_long(1, 100), 60)
      ..play(_long(2, 100), 60);
    await r.settle();
    expect(r.s.waiting(ScrobbleService.listenbrainz), 2);
    r.s.close();
    r
      ..answer = null
      ..sent.clear()
      ..s = r.make();
    await r.s.start();
    await r.settle();
    expect(r.of('import').single['payload'], hasLength(2));
    expect(r.s.waiting(ScrobbleService.listenbrainz), 0);
    expect(object(r.stored!['listenbrainz'])['waiting'], isEmpty);
  });

  test('a refused token says so and keeps the listens', () async {
    final r = _Rig();
    await r.s.connectListenBrainz(_token);
    r.answer = (_) => (401, {'error': 'no'});
    r.play(_long(1, 100), 60);
    await r.settle();
    expect(r.s.problem(ScrobbleService.listenbrainz), isNotEmpty);
    expect(r.s.waiting(ScrobbleService.listenbrainz), 1);
    r.answer = null;
    await r.s.disconnect(ScrobbleService.listenbrainz);
    expect(r.s.connected(ScrobbleService.listenbrainz), isFalse);
    expect(r.vault.values.values.nonNulls, isEmpty);
  });

  group('Last.fm', () {
    test('signs in name order, without the format', () {
      expect(
        Scrobbler.signature({'method': 'auth.getSession', 'api_key': 'x'}, 's'),
        // md5 of `api_keyxmethodauth.getSessions`.
        hasLength(32),
      );
      expect(
        Scrobbler.signature({'b': '2', 'a': '1'}, 's'),
        Scrobbler.signature({'a': '1', 'b': '2'}, 's'),
      );
    });

    test('the listener says yes on the page, then songs go out', () async {
      final r = _Rig();
      await expectLater(
        r.s.startLastFm(key: 'x', secret: 'y'),
        throwsA(isA<ScrobbleError>()),
      );
      expect(r.sent, isEmpty);
      final page = await r.s.startLastFm(key: _key, secret: _secret);
      expect(page, startsWith('https://www.last.fm/api/auth/?'));
      expect(page, isNot(contains(_secret)));
      r.answer = (_) => (403, {'error': 14, 'message': 'not yet'});
      expect(await r.s.finishLastFm(), isFalse);
      r.answer = null;
      expect(await r.s.finishLastFm(), isTrue);
      r.sent.clear();
      r.play(_long(1, 100), 60);
      await r.settle();
      expect(r.of('track.updateNowPlaying'), hasLength(1));
      final body = r.of('track.scrobble').single;
      expect(body['track[0]'], song(1).title);
      expect(
        body['timestamp[0]'],
        '${r.time.millisecondsSinceEpoch ~/ 1000}',
      );
      final signed = {
        for (final e in body.entries)
          if (e.key != 'api_sig' && e.key != 'format')
            '${e.key}': '${e.value}',
      };
      expect(body['api_sig'], Scrobbler.signature(signed, _secret));
      expect(jsonEncode(r.stored), isNot(contains('made-up-session')));
    });

    test('a build with its own key asks for none', () async {
      final r = _Rig();
      r.s = r.make(key: _key, secret: _secret);
      expect(r.s.needsOwnKey, isFalse);
      expect(await r.s.startLastFm(), contains(_key));
    });

    test('an old listen is dropped, a full list lets the oldest go', () async {
      final r = _Rig();
      await r.s.connectListenBrainz(_token);
      r.answer = (_) => (503, 'busy');
      for (var i = 0; i < 210; i++) {
        r.play(_long(i % 90, 40), 25);
      }
      await r.settle();
      expect(r.s.waiting(ScrobbleService.listenbrainz), 200);
      r.s.close();
      // The burst above is still on its way out.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      r
        ..time = r.time.add(const Duration(days: 14))
        ..answer = null
        ..sent.clear()
        ..s = r.make();
      await r.s.start();
      await r.settle();
      expect([for (final o in r.sent) (o.data as Map)['listen_type']], isEmpty);
      expect(object(r.stored!['listenbrainz'])['waiting'], isEmpty);
      expect(r.s.waiting(ScrobbleService.listenbrainz), 0);
    });
  });
}
