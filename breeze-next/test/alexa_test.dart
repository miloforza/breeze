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

  /// The skill lost this phone, while the socket itself still seems fine.
  bool deaf = false;
  int forgetStatus = 204;
  final forgotten = <String?>[];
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
      if (r.uri.path == '/forget') {
        skill.forgotten.add(r.headers.value('authorization'));
        r.response.statusCode = skill.forgetStatus;
        return r.response.close();
      }
      skill.tokens.add(r.headers.value('authorization'));
      final socket = await WebSocketTransformer.upgrade(r);
      skill.sockets.add(socket);
      socket.listen((m) {
        if (m != 'ping') return skill.got.add(decodeObject('$m'));
        if (!skill.deaf) socket.add('pong');
      });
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

class Keeper implements AlexaKeeper {
  final opened = <String>[];
  AlexaPower now;
  Keeper(this.now);
  @override
  Future<AlexaPower> power() async => now;
  @override
  Future<void> open(String page) async => opened.add(page);
}

class Songs extends Catalog {
  Songs() : super(Dio(), '1');
  @override
  Future<SearchOverview> overview(String query, {CancelToken? token}) async => (
    top: null,
    best: 'UC7',
    artists: <Json>[
      {'id': 'UC7', 'title': 'Artist & 7'},
    ],
    albums: <Json>[],
  );
  @override
  Future<CatalogPage> search(
    String query, {
    String filter = 'songs',
    String? continuation,
    CancelToken? token,
  }) async => (
    tracks: [
      for (var i = 1; i < 9; i++)
        Track.fromJson({...song(i).toJson(), 'artist': 'Artist and 7'}),
    ],
    entities: <Json>[],
    continuation: null,
  );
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
      '${echoStream([f(aac, 48000), f(aac, 128000), f(aac, 500000), f('audio/mp4; codecs="ec-3"', 200000), f('audio/webm; codecs="opus"', 160000), f(aac, 256000, 'http://a.b/')])}',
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

  test('the name of an artist brings more than one song', () async {
    final finder = AlexaFinder(
      Songs(),
      (id, _) async => [
        // The first ones cannot be played.
        if (id != song(1).id)
          {
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 1,
            'url': '$stream',
          },
      ],
    );
    for (final said in ['artist e 7', 'umas músicas do Artist 7']) {
      final found = (await finder(said, CancelToken()))!;
      expect((found.mix, found.next.length), ('Artist & 7', found.next.length));
      expect(found.next.length, greaterThan(4));
      expect(found.next, isNot(contains(found.track)));
    }
    final one = (await finder('song 3', CancelToken()))!;
    expect((one.track.id, one.mix, one.next.length), (song(3).id, '', 0));
  });

  test('asking for music brings what they like, or what is popular', () async {
    var library = Library.empty();
    final asked = <String>[];
    final taste = AlexaTaste(
      library: () => library,
      radio: (seed) async {
        asked.add(seed.id);
        if (seed.id == song(2).id) return Completer<List<Track>>().future;
        return [for (var i = 20; i < 40; i++) song(i)];
      },
      search: (query) async => [for (var i = 50; i < 60; i++) song(i)],
      popular: () async => [for (var i = 80; i < 99; i++) song(i)],
      allowed: (tracks) => [
        for (final t in tracks)
          if (t.id != song(21).id) t,
      ],
      patience: const Duration(milliseconds: 50),
    );
    final finder = AlexaFinder(
      Songs(),
      (_, _) async => [
        {
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 1,
          'url': '$stream',
        },
      ],
      taste: taste.call,
    );
    Future<AlexaSong> ask(String said) async =>
        (await finder(said, CancelToken()))!;
    int number(Track t) => int.parse(t.id);

    var found = await ask('música');
    expect(found.mix, 'as músicas mais tocadas');
    expect(number(found.track), inInclusiveRange(80, 98));

    library = library.follow('UCx', 'Artist 50');
    found = await ask('qualquer coisa');
    expect(found.mix, 'músicas do seu gosto');
    expect(number(found.track), inInclusiveRange(50, 59));

    final plays = AlexaPlays((
      track, {
      double seconds = 0,
      bool started = false,
      bool completed = false,
    }) {
      if (started) library = library.recordPlay(track);
      library = library.recordListening(
        track,
        seconds: seconds,
        started: started,
        completed: completed,
        now: DateTime.now().millisecondsSinceEpoch,
      );
    });
    for (final i in [1, 2, 3, 4, 21]) {
      plays
        ..report(song(i), 'PlaybackStarted', 0)
        ..report(song(i), 'PlaybackStopped', 100000)
        // Another song's news does not count here.
        ..report(song(9), 'PlaybackStopped', 100000)
        ..report(song(i), 'PlaybackStarted', 100000)
        ..report(song(i), 'PlaybackFinished', 700000);
    }
    final heard = library.listening[song(1).id] as Json;
    expect(
      (heard['plays'], heard['seconds'], heard['completions'], heard['skips']),
      (1, 700.0, 1, 0),
    );
    expect(library.listening, isNot(contains(song(9).id)));
    expect(library.history.length, 5);

    for (final said in [
      'algo que eu gosto', 'uma música que eu gosto', 'que eu gosto', //
      'músicas que eu gosto de ouvir', 'uma música qualquer', 'uma música aí',
      'minhas músicas', 'umas músicas', 'alguma coisa', 'me surpreenda',
    ]) {
      asked.clear();
      found = await ask(said);
      expect(found.mix, 'músicas do seu gosto', reason: said);
      expect(asked, isNotEmpty, reason: said);
      final all = [found.track, ...found.next].map(number).toSet();
      expect(all, containsAll([20, 22]));
      expect(all.intersection({1, 2, 3, 4}), isNotEmpty);
      expect(all, isNot(contains(21)));
    }
    for (final said in [
      'som de cristal',
      'alguma coisa acontece',
      'música de amor nunca mais',
    ]) {
      expect((await ask(said)).mix, isEmpty, reason: said);
    }
  });

  test('pairs, finds a song, and keeps what the Echo said', () async {
    final skill = await Skill.start();
    final vault = Vault();
    final heard = <Track>[];
    final link = AlexaLink(
      plays: AlexaPlays(
        (track, {seconds = 0, started = false, completed = false}) =>
            heard.add(track),
      ),
      server: skill.address,
      vault: vault,
      find: (query, _) async => query == 'nada'
          ? null
          : AlexaSong(
              song(1),
              stream,
              mix: query == 'pagode' ? query : '',
              next: [if (query == 'pagode') song(2)],
            ),
    );
    addTearDown(() async {
      link.dispose();
      await skill.server.close(force: true);
    });
    await link.start();
    expect(link.phase, AlexaPhase.unpaired);
    await expectLater(link.pair('000000'), throwsA(isA<AlexaRefusedCode>()));
    await link.pair('123 456');
    await until(() => link.phase == AlexaPhase.ready);
    expect(skill.tokens, ['Bearer home.secret']);
    expect(vault.values['alexa'], 'home.secret');

    var answer = skill.got.stream.first;
    skill.say({'type': 'find', 'id': 'q', 'query': 'song'});
    expect(await answer, {
      'type': 'song',
      'id': 'q',
      'url': '$stream',
      'track': song(1).id,
      'title': 'Song 1',
      'artist': 'Artist 1',
    });
    answer = skill.got.stream.first;
    skill.say({'type': 'find', 'id': 'r', 'query': 'nada'});
    expect(await answer, {'type': 'song', 'id': 'r'});
    answer = skill.got.stream.first;
    skill.say({'type': 'find', 'id': 'm', 'query': 'pagode'});
    final mix = await answer;
    expect(mix['mix'], 'pagode');
    expect(mix['items'], [
      {'track': song(2).id, 'title': 'Song 2', 'artist': 'Artist 2'},
    ]);

    skill.say({
      'type': 'report',
      'kind': 'PlaybackStarted',
      'track': song(2).id,
      'title': 'Song 2',
      'artist': 'Artist 2',
      'offset': 0,
    });
    await until(() => heard.isNotEmpty);
    // With everything Breeze knew about it.
    expect(heard.single.catalog, isNotNull);

    skill.say({
      'type': 'report',
      'kind': 'PlaybackFailed',
      'title': 'Song 1',
      'error': 'MEDIA_ERROR_UNKNOWN: x',
    });
    await until(() => link.notes.length == 6);
    expect(link.notes.first, contains('PlaybackFailed · Song 1 · MEDIA_ERROR'));

    // Lost: back by itself. Replaced: not until it is paired again.
    await skill.sockets.last.close(1011);
    await until(() => link.phase == AlexaPhase.connecting);
    expect(link.notes.first, contains('1011'));
    expect(link.paired, isTrue);
    link.wake();
    // Android often says so twice.
    link.wake();
    await until(() => link.phase == AlexaPhase.ready);
    link.wake();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(link.phase, AlexaPhase.ready);
    expect(skill.sockets, hasLength(2));
    await skill.sockets.last.close(4001);
    await until(() => link.phase == AlexaPhase.replaced);
    expect(link.paired, isFalse);
    link.wake();
    expect(link.phase, AlexaPhase.replaced);
    await link.forget();
    expect(vault.values['alexa'], isNull);
  });

  test('sends links and the songs that come next', () async {
    final skill = await Skill.start();
    final link = AlexaLink(
      server: skill.address,
      vault: Vault(),
      find: (_, _) async => null,
      link: (id, _) async => id == song(1).id
          ? stream
          : id == song(2).id
          ? null
          : throw const SocketException('offline'),
      related: (seed) async => [seed, song(4), song(5)],
    );
    addTearDown(() async {
      link.dispose();
      await skill.server.close(force: true);
    });
    await link.pair('123456');
    Future<Json> ask(Json message) {
      final answer = skill.got.stream.first;
      skill.say(message);
      return answer;
    }

    Json asked(int i) => {'type': 'link', 'id': '$i', 'track': song(i).id};
    await until(() => skill.sockets.isNotEmpty);
    expect(await ask(asked(1)), {'type': 'song', 'id': '1', 'url': '$stream'});
    expect(await ask(asked(2)), {'type': 'song', 'id': '2'});
    // Out of reach is not the same as impossible to play.
    expect(await ask(asked(3)), {'type': 'song', 'id': '3', 'busy': true});
    final queue = await ask({
      'type': 'more',
      'id': 'q',
      'track': song(1).id,
      'title': 'Song 1',
      'artist': 'Artist 1',
    });
    expect(queue['id'], 'q');
    expect((queue['items'] as List).last, {
      'track': song(5).id,
      'title': 'Song 5',
      'artist': 'Artist 5',
    });
    expect(queue['items'], hasLength(3));
  });

  test('the skill hears that a phone left, later if need be', () async {
    final skill = await Skill.start();
    final vault = Vault();
    final link = AlexaLink(
      server: skill.address,
      vault: vault,
      find: (_, _) async => null,
    );
    addTearDown(() async {
      link.dispose();
      await skill.server.close(force: true);
    });
    await link.pair('123456');
    await until(() => link.phase == AlexaPhase.ready);
    skill.forgetStatus = 503;
    await link.forget();
    expect(link.phase, AlexaPhase.unpaired);
    expect(vault.values['alexa'], isNull);
    expect(vault.values['alexa-left'], 'home.secret');

    skill.forgetStatus = 204;
    link.wake();
    await until(() => vault.values['alexa-left'] == null);
    expect(skill.forgotten, ['Bearer home.secret', 'Bearer home.secret']);
    link.wake();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(skill.forgotten, hasLength(2));
  });

  test('a line only the socket believes in is replaced', () async {
    final skill = await Skill.start();
    final link = AlexaLink(
      server: skill.address,
      vault: Vault(),
      find: (_, _) async => null,
      pulse: const Duration(milliseconds: 100),
      grace: const Duration(milliseconds: 100),
    );
    addTearDown(() async {
      link.dispose();
      await skill.server.close(force: true);
    });
    await link.pair('123456');
    await until(() => link.phase == AlexaPhase.ready);
    // A working line stays.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(skill.sockets, hasLength(1));
    skill.deaf = true;
    await until(() => skill.sockets.length == 2);
    // Never "ready" without an answer from the skill itself.
    expect(link.phase, AlexaPhase.connecting);
    skill.deaf = false;
    await until(() => link.phase == AlexaPhase.ready);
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

  testWidgets('the panel asks for what a Poco needs, and says why it closed', (
    tester,
  ) async {
    final keeper = Keeper(
      AlexaPower(
        xiaomi: true,
        exits: [AlexaExit(DateTime(2026, 12, 26, 16, 9, 22), 3)],
      ),
    );
    // Paired, with nobody to answer: it stays "connecting".
    final link = AlexaLink(
      server: Uri.parse('http://127.0.0.1:1'),
      vault: Vault()..values['alexa'] = 'home.secret',
      find: (_, _) async => null,
      keeper: keeper,
    );
    await tester.runAsync(link.start);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AlexaPanel(alexa: link, palette: BreezePalette.dark),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('12-26 16:09:22  low memory'), findsOneWidget);
    for (final page in ['battery', 'autostart', 'saver']) {
      await tester.tap(find.byKey(ValueKey('alexa-$page')));
    }
    expect(keeper.opened, ['battery', 'autostart', 'saver']);

    // Back from Android's settings, with the first one granted.
    keeper.now = const AlexaPower(unrestricted: true, xiaomi: true);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('alexa-battery')), findsNothing);
    expect(find.byKey(const ValueKey('alexa-autostart')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    link.dispose();
  });
}
