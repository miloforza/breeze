import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/alexa_panel.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

/// The skill's server, as far as Breeze sees it.
class Skill {
  final HttpServer server;
  final sockets = <WebSocket>[];
  final got = StreamController<Json>.broadcast();
  final tokens = <String?>[];
  Skill(this.server);
  Uri get address => Uri.parse('http://127.0.0.1:${server.port}');

  static Future<Skill> start() async {
    final skill = Skill(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    skill.server.listen((r) async {
      if (r.uri.path == '/pair') {
        final code = decodeObject(await utf8.decodeStream(r))['code'];
        r.response.statusCode = code == '123456' ? 200 : 403;
        r.response.write(jsonEncode({'token': 'home.secret'}));
        return r.response.close();
      }
      skill.tokens.add(r.headers.value('authorization'));
      final socket = await WebSocketTransformer.upgrade(r);
      skill.sockets.add(socket);
      socket.listen((m) => skill.got.add(decodeObject('$m')));
    });
    return skill;
  }

  void say(Json message) => sockets.last.add(jsonEncode(message));
}

Future<void> until(bool Function() ready) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ready(), isTrue);
}

final stream = Uri.parse('https://a.googlevideo.com/videoplayback?itag=140');

void main() {
  // The widget test would otherwise turn every connection down.
  setUp(() => HttpOverrides.global = null);

  test('an Echo gets the best AAC, never Opus', () {
    Json f(String mime, int rate, [String url = 'https://a.b/']) => {
      'mimeType': mime,
      'bitrate': rate,
      'url': '$url$rate',
    };
    const aac = 'audio/mp4; codecs="mp4a.40.2"';
    expect(
      '${echoStream([
        f(aac, 48000),
        f(aac, 128000),
        f(aac, 500000),
        f('audio/mp4; codecs="ec-3"', 200000),
        f('audio/webm; codecs="opus"', 160000),
        f(aac, 256000, 'http://a.b/'),
      ])}',
      'https://a.b/128000',
    );
    expect(echoStream([f('audio/webm; codecs="opus"', 160000)]), isNull);
  });

  test('a search YouTube turns down is asked again, once', () async {
    var asked = 0;
    final finder = AlexaFinder(
      Catalog(
        stub((options) {
          asked++;
          throw DioException(requestOptions: options);
        }),
        '1',
      ),
      (_, _) async => const [],
    );
    await finder('song', CancelToken()).then((_) {}, onError: (Object _) {});
    // The overview is asked for once, the songs twice.
    expect(asked, 3);
  });

  test('pairs, finds a song, and keeps what the Echo said', () async {
    final skill = await Skill.start();
    final vault = Vault();
    final link = AlexaLink(
      server: skill.address,
      vault: vault,
      find: (query, _) async =>
          query == 'nada' ? null : (track: song(1), url: stream),
    );
    addTearDown(() async {
      link.dispose();
      await skill.server.close(force: true);
    });
    await link.start();
    expect(link.phase, AlexaPhase.unpaired);
    await expectLater(link.pair('000000'), throwsA(isA<AlexaRefusedCode>()));
    await link.pair('123 456');
    expect(link.phase, AlexaPhase.ready);
    expect(skill.tokens, ['Bearer home.secret']);
    expect(vault.values['alexa'], 'home.secret');

    var answer = skill.got.stream.first;
    skill.say({'type': 'find', 'id': 'q', 'query': 'song'});
    expect(await answer, {
      'type': 'song',
      'id': 'q',
      'url': '$stream',
      'title': 'Song 1',
      'artist': 'Artist 1',
    });
    answer = skill.got.stream.first;
    skill.say({'type': 'find', 'id': 'r', 'query': 'nada'});
    expect(await answer, {'type': 'song', 'id': 'r'});

    skill.say({
      'type': 'report',
      'kind': 'PlaybackFailed',
      'title': 'Song 1',
      'error': 'MEDIA_ERROR_UNKNOWN: x',
    });
    await until(() => link.notes.length == 3);
    expect(link.notes.first, contains('PlaybackFailed · Song 1 · MEDIA_ERROR'));

    // Lost: back by itself. Replaced: not until it is paired again.
    await skill.sockets.last.close(1011);
    await until(() => link.phase == AlexaPhase.connecting);
    link.wake();
    await until(() => link.phase == AlexaPhase.ready);
    await skill.sockets.last.close(4001);
    await until(() => link.phase == AlexaPhase.replaced);
    link.wake();
    expect(link.phase, AlexaPhase.replaced);
    await link.forget();
    expect(vault.values['alexa'], isNull);
  });

  test('a search that takes too long still gets an answer', () async {
    final skill = await Skill.start();
    CancelToken? given;
    final link = AlexaLink(
      server: skill.address,
      vault: Vault(),
      patience: const Duration(milliseconds: 50),
      find: (_, token) {
        given = token;
        return Completer<AlexaSong?>().future;
      },
    );
    addTearDown(() async {
      link.dispose();
      await skill.server.close(force: true);
    });
    await link.pair('123456');
    final answer = skill.got.stream.first;
    skill.say({'type': 'find', 'id': 'q', 'query': 'song'});
    expect(await answer, {'type': 'song', 'id': 'q'});
    expect(given!.isCancelled, isTrue);
  });

  testWidgets('the panel takes a code only while nothing is paired', (
    tester,
  ) async {
    final link = AlexaLink(
      server: Uri.parse('http://127.0.0.1:1'),
      vault: Vault(),
      find: (_, _) async => null,
    );
    addTearDown(link.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlexaPanel(alexa: link, palette: BreezePalette.dark),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('alexa-code')), findsOneWidget);
    expect(find.byKey(const ValueKey('alexa-forget')), findsNothing);
    expect(alexaAddress, isEmpty);
  });
}
