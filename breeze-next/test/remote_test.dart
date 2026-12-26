import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:breeze_next/android/snapshot.dart';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/play_on.dart';
import 'package:breeze_next/desktop/together_session.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

class _Relay implements Cloud {
  final Uri uri;
  _Relay(this.uri);
  @override
  String get deviceId => 'me';
  @override
  String get relayId => 'my-sign-in';
  @override
  Future<SocketSession> playOn() => SocketSession.connect(uri);
  var asked = 0;
  @override
  Future<Json> me() async {
    asked++;
    throw const CloudError(401, 'Session expired or revoked.');
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _RealHttp extends HttpOverrides {}

(ProviderContainer, BreezeUiController, Engine) _make() {
  final engine = Engine();
  final container = ProviderContainer(
    overrides: [
      engineProvider.overrideWithValue(engine),
      dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
      clientVersionProvider.overrideWithValue('1'),
      resolverProvider.overrideWithValue(
        StreamResolver((id, token) async => [audio(id)]),
      ),
    ],
  );
  return (container, BreezeUiController(container), engine);
}

Json _playback(
  int i, {
  bool playing = true,
  num at = 30,
  int updatedAt = 1,
  List<int> queue = const [],
  Json more = const {},
}) {
  final list = queue.isEmpty ? [i] : queue;
  Json item(int n) => entry(n).toJson();
  return {
    'track': item(i),
    'queue': [for (final n in list) item(n)],
    'queueIndex': list.indexOf(i),
    'queueCount': list.length,
    'playing': playing,
    'loading': false,
    'currentTime': at,
    'duration': 180,
    'volume': .4,
    'shuffle': true,
    'repeat': 'all',
    'autoplay': true,
    'updatedAt': updatedAt,
    ...more,
  };
}

/// One relay server; the test plays the other devices.
class _Rig {
  final HttpServer server;
  final ProviderContainer container;
  final BreezeUiController ui;
  final Engine engine;
  final PlayOnRelay relay;
  final List<Json> received;
  final List<WebSocket> sockets;
  _Rig(this.server, this.container, this.ui, this.engine, this.relay, this.received, this.sockets);

  static Future<_Rig> open() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <Json>[], sockets = <WebSocket>[];
    server.listen((r) async {
      final s = await WebSocketTransformer.upgrade(r);
      sockets.add(s);
      s.listen((m) => received.add(decodeObject(m as String)));
    });
    final (container, ui, engine) = _make();
    final relay = PlayOnRelay(_Relay(Uri.parse('ws://127.0.0.1:${server.port}')), container, ui);
    ui
      ..onControlDevice = relay.control
      ..onBringHere = relay.bringHere
      ..onTransferTo = relay.transferTo;
    final rig = _Rig(server, container, ui, engine, relay, received, sockets);
    await relay.connect();
    await rig.until(() => sockets.length == 1);
    addTearDown(() async {
      await relay.close();
      await server.close(force: true);
      ui.dispose();
      container.dispose();
    });
    return rig;
  }

  Future<void> until(bool Function() ok, {int ms = 8000}) async {
    for (var i = 0; i < ms ~/ 10 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue);
  }

  void send(Json message) => sockets.last.add(jsonEncode(message));
  void devices(Json? playback, {bool online = true}) => send({
    'type': 'devices',
    'activeDeviceId': 'tv',
    'devices': [
      {'deviceId': 'my-sign-in', 'deviceName': 'This one', 'online': true},
      {
        'deviceId': 'tv',
        'deviceName': 'Living room',
        'online': online,
        'playback': ?playback,
      },
    ],
  });

  Iterable<Json> get commands => received.where((m) => m['type'] == 'command');
  Future<Json> command(String name) async {
    await until(() => commands.any((m) => m['command'] == name));
    return commands.lastWhere((m) => m['command'] == name);
  }

  Future<void> control() async {
    devices(_playback(2, queue: [1, 2, 3]));
    await until(() => ui.remoteDevices.isNotEmpty);
    expect(ui.remoteDevices.map((d) => d['deviceId']), ['tv']);
    ui.startRemote('tv');
    expect(ui.remote, isNotNull);
  }
}

void _live(String name, Future<void> Function(_Rig rig) body) => test(
  name,
  () => HttpOverrides.runZoned(
    () async => body(await _Rig.open()),
    createHttpClient: (c) => _RealHttp().createHttpClient(c),
  ),
);

/// The Together server: [reachable] is the internet, [open] the room.
class _Rooms implements Cloud {
  final Uri relay;
  bool reachable = true, open = true;
  _Rooms(this.relay);
  @override
  String get deviceId => 'me';
  @override
  String get relayId => 'my-sign-in';
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
  @override
  Future<Json> inspectRoom(String code) async {
    if (!reachable) throw const SocketException('offline');
    if (!open) throw const CloudError(404, 'Not found');
    return {};
  }

  @override
  Future<SocketSession> together(String code, String name, {bool host = false, String? memberId}) {
    if (!reachable || !open) throw const SocketException('offline');
    return SocketSession.connect(relay);
  }
}

void main() {
  _live('a sign-out by another device is noticed at once', (rig) async {
    final cloud = rig.relay.cloud as _Relay;
    // A lost connection says nothing about the sign-in. Coming back to the app
    // connects again without waiting.
    await rig.sockets.last.close(1001);
    await rig.until(() => rig.ui.remoteDevices.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    rig.relay.wake();
    await rig.until(() => rig.sockets.length == 2, ms: 1000);
    rig.devices(null);
    await rig.until(() => rig.ui.remoteDevices.isNotEmpty, ms: 1000);
    expect(cloud.asked, 0);
    // Twice in a row makes no second connection.
    rig.relay.wake();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(rig.sockets, hasLength(2));

    await rig.sockets.last.close(4001, 'Device removed');
    await rig.until(() => cloud.asked == 1, ms: 1000);
  });

  group('Breeze Together after the internet drops', () {
    late HttpServer server;
    late List<WebSocket> sockets;
    late _Rooms cloud;
    late BreezeUiController ui;
    late TogetherSession session;
    var closed = false;

    Future<void> until(bool Function() ok, String what) async {
      for (var i = 0; i < 600 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ok(), isTrue, reason: what);
    }

    void welcome() => sockets.last.add(
      jsonEncode({
        'type': 'welcome',
        'protocol': 2,
        'state': {
          'code': 'ABC234',
          'rev': 1,
          'hostId': 'tv',
          'guestsCanControl': true,
          'participants': [
            {'id': 'tv', 'displayName': 'TV', 'isHost': true},
            {'id': 'me-guest', 'displayName': 'Phone', 'isHost': false},
          ],
        },
      }),
    );

    setUp(() async {
      closed = false;
      sockets = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final s = await WebSocketTransformer.upgrade(r);
        sockets.add(s);
        s.listen((_) {});
      });
      final (container, controller, _) = _make();
      ui = controller;
      cloud = _Rooms(Uri.parse('ws://127.0.0.1:${server.port}'));
      session = await TogetherSession.join(
        cloud,
        container,
        ui,
        code: 'ABC234',
        name: 'Phone',
        onClosed: () => closed = true,
      );
      await until(() => sockets.isNotEmpty, 'joined');
      welcome();
      await until(() => ui.togetherActive, 'in the room');
      addTearDown(() async {
        TogetherSession.patience = const Duration(minutes: 5);
        await session.leave();
        await server.close(force: true);
        ui.dispose();
        container.dispose();
      });
    });

    test('it goes back to the same room by itself', () async {
      cloud.reachable = false;
      await sockets.last.close(WebSocketStatus.goingAway);
      await until(() => ui.togetherReconnecting, 'reconnecting');
      expect(ui.togetherActive, isTrue);
      expect(ui.togetherCode, 'ABC234');
      expect(session.relay('next', {}), isFalse);
      cloud.reachable = true;
      await until(() => sockets.length == 2, 'connected again');
      welcome();
      await until(() => !ui.togetherReconnecting, 'back');
      expect(ui.togetherActive, isTrue);
      expect(ui.togetherCount, 2);
      expect(session.canControl, isTrue);
      expect(closed, isFalse);
    });

    test('without internet for long, it offers to rejoin', () async {
      TogetherSession.patience = const Duration(milliseconds: 600);
      cloud.reachable = false;
      await sockets.last.close(WebSocketStatus.goingAway);
      await until(() => closed, 'gave up');
      expect(ui.togetherActive, isFalse);
      expect(ui.togetherRejoin, 'ABC234');
      expect(ui.toastAction?.label, 'Rejoin');
      String? joined;
      ui.onJoinTogether = (code) async => joined = code;
      ui.runToastAction();
      expect(joined, 'ABC234');
    });

    test('a room that is over is not offered again', () async {
      cloud.open = false;
      await sockets.last.close(WebSocketStatus.goingAway);
      await until(() => closed, 'over');
      expect(ui.togetherActive, isFalse);
      expect(ui.togetherRejoin, isEmpty);
    });

    test('a room that closes, or removes someone, is left at once', () async {
      await sockets.last.close(4003);
      await until(() => closed, 'left');
      expect(ui.togetherReconnecting, isFalse);
      expect(ui.togetherRejoin, isEmpty);
      expect(sockets.length, 1);
    });
  });

  group('Relay', () {
    _live('a controlled device fills the player; local state stays apart', (rig) async {
      final ui = rig.ui;
      await ui.playTrack(song(9));
      ui.setLocalVolume(.9);
      await rig.control();
      expect(ui.remote!.deviceName, 'Living room');
      expect(ui.currentTrack!.id, song(2).id);
      expect(ui.isPlaying, isTrue);
      expect(ui.timeline.history.single.track.id, song(1).id);
      expect(ui.timeline.upcoming.single.track.id, song(3).id);
      expect((ui.shuffle, ui.repeatMode, ui.volume), (true, BreezeRepeatMode.all, .4));
      expect(ui.totalDuration, const Duration(seconds: 180));
      expect(ui.qualityLabel, 'Playing on Living room');
      // Local playback pauses and is not what the settings remember.
      await rig.until(() => rig.engine.log.last == 'pause');
      expect(ui.localTrack!.id, song(9).id);
      expect((ui.localShuffle, ui.localRepeatMode, ui.localVolume), (false, BreezeRepeatMode.off, .9));
      expect(ui.settingsJson['volume'], .9);
      expect(ui.settingsJson['repeat'], 'off');
      // The phone's notification and widgets follow as well.
      expect(hostSnapshot(ui), containsPair('title', 'Song 2'));
      // Time goes on without news, by this device's clock.
      final from = ui.playback.position;
      expect(from.inSeconds, inInclusiveRange(30, 31));
      var ticks = 0;
      ui.progress.addListener(() => ticks++);
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(ticks, greaterThan(0));
      expect((ui.playback.position - from).inMilliseconds, greaterThan(1000));
      // Songs change there, songs change here.
      rig.devices(_playback(3, queue: [1, 2, 3], updatedAt: 2, playing: false));
      await rig.until(() => ui.currentTrack!.id == song(3).id);
      expect(ui.isPlaying, isFalse);
      expect(ui.timeline.upcoming, isEmpty);
    });

    _live('every player control goes to the device', (rig) async {
      final ui = rig.ui;
      await rig.control();
      await ui.togglePlayPause();
      expect(ui.isPlaying, isFalse, reason: 'shown before the device confirms');
      await rig.command('pause');
      await ui.togglePlayPause();
      await rig.command('resume');
      await ui.nextTrack();
      await rig.command('next');
      await ui.previousTrack();
      await rig.command('previous');
      await ui.seekTo(const Duration(seconds: 90));
      expect(ui.playback.position.inSeconds, 90);
      expect((await rig.command('seek'))['payload'], {'seconds': 90.0});
      ui.toggleShuffle();
      expect(ui.shuffle, isFalse);
      expect((await rig.command('shuffle'))['payload'], {'value': false});
      ui.cycleRepeat();
      expect(ui.repeatMode, BreezeRepeatMode.one);
      expect((await rig.command('repeat'))['payload'], {'value': 'one'});
      ui.toggleAutoplay();
      expect((await rig.command('autoplay'))['payload'], {'value': false});
      expect(ui.localTimeline.autoplay, isTrue);
      Future<Json> edit(String action) async {
        await rig.until(() => rig.commands.any((m) => object(m['payload'])['action'] == action));
        return object(rig.commands.last['payload']);
      }

      ui.addToQueue(song(7));
      expect(rows((await edit('enqueue'))['tracks']).single['id'], song(7).id);
      ui.playNext(song(8));
      await edit('playNext');
      await ui.selectQueueEntry('q3');
      expect((await edit('select'))['queueId'], 'q3');
      ui.removeFromQueue('q3');
      await edit('remove');
      ui.removeFromQueue('q1');
      await edit('removePlayed');
      ui.clearHistory();
      await edit('clearPlayed');
      final many = [for (var i = 0; i < 300; i++) song(i)];
      await ui.playTrack(song(250), contextTracks: many);
      final play = object((await rig.command('play'))['payload']);
      expect(rows(play['queue']), hasLength(100));
      expect(rows(play['queue'])[play['index'] as int]['id'], song(250).id);
      expect(ui.currentTrack!.id, song(250).id);
      // None of it touched this device.
      expect(rig.engine.log.where((l) => l.startsWith('open')), isEmpty);
      expect(ui.localTimeline.entries, isEmpty);
      // A drag sends the first and the last value, not every step.
      for (var i = 0; i < 40; i++) {
        ui.setVolume(i / 39);
      }
      expect(ui.volume, 1);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final volumes = rig.commands.where((m) => m['command'] == 'volume').toList();
      expect(volumes.length, lessThan(4));
      expect(volumes.last['payload'], {'value': 1.0});
    });

    _live('an unconfirmed control is taken back after a moment', (rig) async {
      await rig.control();
      await rig.ui.togglePlayPause();
      expect(rig.ui.isPlaying, isFalse);
      await rig.until(() => rig.ui.isPlaying, ms: 4000);
    });

    _live('Play on this device brings the music along at its position', (rig) async {
      final ui = rig.ui;
      await rig.control();
      ui.stopRemote(take: true);
      expect(ui.remote, isNull);
      expect(ui.currentTrack!.id, song(2).id);
      expect(ui.timeline.entries, hasLength(3));
      expect((ui.localShuffle, ui.localRepeatMode), (true, BreezeRepeatMode.all));
      await rig.command('pause');
      await rig.until(() => rig.engine.log.contains('play'));
      expect(rig.engine.log, contains('seek 30'));
    });

    _live('stopping control leaves the other device playing', (rig) async {
      await rig.control();
      rig.ui.stopRemote();
      expect(rig.ui.remote, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(rig.commands, isEmpty);
      expect(rig.engine.log.where((l) => l.startsWith('open')), isEmpty);
    });

    _live('sending music away shows it there; reports stay quiet meanwhile', (rig) async {
      final ui = rig.ui;
      rig.devices(null);
      await rig.until(() => ui.remoteDevices.isNotEmpty);
      await ui.playTrack(song(5));
      ui.transferTo('tv');
      await rig.until(() => rig.received.any((m) => m['type'] == 'transfer'));
      expect(ui.remote!.deviceId, 'tv');
      expect(ui.currentTrack!.id, song(5).id);
      await rig.until(() => rig.engine.log.last == 'pause');
      rig.devices(_playback(5, updatedAt: 9));
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final reports = rig.received.where((m) => m['type'] == 'state').length;
      ui.setLocalVolume(.1);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(rig.received.where((m) => m['type'] == 'state'), hasLength(reports));
      ui.stopRemote();
      await rig.until(() => rig.received.where((m) => m['type'] == 'state').length > reports);
    });

    _live('a dropped connection keeps control; a device that left ends it', (rig) async {
      final ui = rig.ui;
      await rig.control();
      await rig.sockets.last.close();
      await rig.until(() => rig.sockets.length == 2);
      expect(ui.remote, isNotNull);
      rig.devices(_playback(3, updatedAt: 5));
      await rig.until(() => ui.currentTrack?.id == song(3).id);
      rig.devices(null, online: false);
      await rig.until(() => ui.remote == null);
      expect(ui.toast, 'Living room disconnected. Playing on this device.');
      expect(ui.remoteDevices, isEmpty);
    });

    _live('the server says that the account changed', (rig) async {
      var asked = 0;
      rig.ui.onAccountChanged = () => asked++;
      rig.send({'type': 'account'});
      await rig.until(() => asked == 1);
    });

    _live('another device taking over is followed; a command ends control', (rig) async {
      final ui = rig.ui;
      rig.devices(_playback(2));
      await rig.until(() => ui.remoteDevices.isNotEmpty);
      await ui.playTrack(song(5));
      rig.send({'type': 'yield', 'toDeviceId': 'tv', 'toDeviceName': 'Living room'});
      await rig.until(() => ui.remote != null);
      expect(ui.toast, 'Playing on Living room');
      expect(rig.engine.log.last, 'pause');
      rig.send({'type': 'command', 'command': 'resume', 'payload': <String, dynamic>{}});
      await rig.until(() => ui.remote == null);
      await rig.until(() => rig.engine.log.last == 'play');
    });

    _live('this device obeys queue edits from others and reports them', (rig) async {
      final ui = rig.ui;
      await ui.playTrack(song(1), contextTracks: [song(1), song(2)]);
      void edit(Json payload) =>
          rig.send({'type': 'command', 'command': 'queueEdit', 'payload': payload});
      List<String> titles() => [for (final e in ui.timeline.upcoming) e.track.title];
      edit({'action': 'enqueue', 'tracks': [song(3).toJson()]});
      await rig.until(() => ui.timeline.entries.length == 3);
      edit({'action': 'playNext', 'tracks': [song(4).toJson(), song(5).toJson()]});
      await rig.until(() => ui.timeline.entries.length == 5);
      expect(titles(), ['Song 4', 'Song 5', 'Song 2', 'Song 3']);
      edit({'action': 'move', 'queueId': ui.timeline.entries[4].queueId, 'beforeId': ui.timeline.entries[1].queueId});
      await rig.until(() => titles().first == 'Song 3');
      edit({'action': 'remove', 'queueId': ui.timeline.entries[1].queueId});
      edit({'action': 'remove', 'queueId': 'gone'});
      await rig.until(() => ui.timeline.entries.length == 4);
      edit({'action': 'clear'});
      await rig.until(() => ui.timeline.upcoming.isEmpty);
      await rig.until(() {
        final last = object(rig.received.lastWhere((m) => m['type'] == 'state')['playback']);
        return last['queueCount'] == 1 && object(last['track'])['id'] == song(1).id;
      });
      ui.setVolume(.33);
      await rig.until(
        () => object(rig.received.lastWhere((m) => m['type'] == 'state')['playback'])['volume'] == .33,
      );
    });
  });

  group('On screen', () {
    Finder key(String k) => find.byKey(ValueKey(k));
    RemotePlayback tv({int i = 2, bool playing = false}) => RemotePlayback.fromJson(
      'tv',
      'Living room',
      _playback(i, playing: playing, queue: [1, 2, 3]),
      at: DateTime.now().millisecondsSinceEpoch,
    );

    Future<(BreezeUiController, List<String>)> app(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ui = _make().$2, log = <String>[];
      ui
        ..onControlDevice = ((id, command, payload) => log.add('$id $command'))
        ..onStopRemote = ({bool take = false}) {
          log.add(take ? 'take' : 'stop');
          ui.setRemote(null);
        }
        ..onStartRemote = ((id) => log.add('start $id'))
        ..onSelectDevice = ((d) async => log.add('output $d'));
      ui.addToQueue(song(9));
      container(ui).replace(Timeline([entry(9)]));
      await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
      await tester.pumpAndSettle();
      return (ui, log);
    }

    for (final (name, size) in [
      ('phone', const Size(412, 915)),
      ('PC', const Size(1440, 900)),
    ]) {
      final mini = name == 'phone' ? 'mobile-mini-player' : 'desktop-floating-pill';
      testWidgets('$name: mini player and Big Player mirror, and switch back', (tester) async {
        final (ui, log) = await app(tester, size);
        Finder inside(String parent, Finder what) => find.descendant(of: key(parent), matching: what);
        expect(inside(mini, find.text('Song 9')), findsOneWidget);
        expect(key('remote-banner-mini'), findsNothing);

        ui.setRemote(tv());
        await tester.pumpAndSettle();
        expect(inside(mini, find.text('Song 2')), findsOneWidget);
        expect(inside('remote-banner-mini', find.text('Living room')), findsOneWidget);
        // The banner floats clear of the mini player.
        expect(
          tester.getRect(key('remote-banner-mini')).bottom,
          lessThan(tester.getRect(key(mini)).top),
        );

        ui.openBigPlayer(region: BigPlayerRegion.cover);
        await tester.pumpAndSettle();
        Finder big(Finder what) => inside('breeze-big-player', what);
        expect(big(find.text('Song 2')), findsWidgets);
        expect(big(find.text('0:30')), findsOneWidget);
        expect(big(find.text('Playing on Living room')), findsOneWidget);
        await tester.tap(key('big-player-play-pause'));
        await tester.tap(key('big-player-next'));
        await tester.tap(key('big-player-mode'));
        await tester.pump();
        // It was shuffling and repeating; one tap ends both.
        expect(log, ['tv resume', 'tv next', 'tv shuffle', 'tv repeat']);
        ui.setBigPlayerRegion(BigPlayerRegion.queue);
        await tester.pumpAndSettle();
        expect(big(find.text('Song 1')), findsOneWidget);
        expect(big(find.text('Song 3')), findsOneWidget);
        expect(big(find.text('Song 9')), findsNothing);
        for (final tool in ['queue', 'timer', 'together']) {
          expect(key('big-player-tool-$tool'), findsOneWidget, reason: tool);
        }
        expect(
          find.descendant(
            of: key('big-player-playon'),
            matching: find.text('Living room'),
          ),
          findsOneWidget,
        );

        await tester.tap(inside('remote-banner-player', find.text('Play on this device')));
        await tester.pumpAndSettle();
        expect(log.last, 'take');
        expect(key('remote-banner-player'), findsNothing);
        expect(big(find.text('Song 9')), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Play On keeps the local outputs next to the other devices', (tester) async {
      final (ui, log) = await app(tester, const Size(412, 915));
      ui
        ..setAvailableDevices(['This Device', 'Galaxy Buds'])
        ..setCloudUser({'displayName': 'Mar'})
        ..setLocalVolume(.9)
        ..setRemoteDevices([
          {'deviceId': 'tv', 'deviceName': 'Living room', 'playback': _playback(2)},
        ])
        ..openSheet(BreezeSheetType.playOn);
      await tester.pumpAndSettle();
      for (final k in ['playon-device-This Device', 'playon-device-Galaxy Buds', 'playon-remote-tv', 'playon-pause-tv', 'playon-send-tv', 'playon-bring-tv']) {
        expect(key(k), findsOneWidget, reason: k);
      }
      await tester.ensureVisible(key('playon-control-tv'));
      await tester.tap(key('playon-control-tv'));
      await tester.pumpAndSettle();
      expect(log, ['start tv']);
      expect(ui.activeSheet, isNull);

      ui.setRemote(tv());
      ui.openSheet(BreezeSheetType.playOn);
      await tester.pumpAndSettle();
      expect(key('playon-device-This Device'), findsOneWidget);
      expect(key('playon-device-Galaxy Buds'), findsOneWidget);
      expect(key('playon-stop-tv'), findsOneWidget);
      // Their volume stays this phone's own.
      final slider = find.descendant(of: key('playon-device-Galaxy Buds'), matching: find.byType(Slider));
      if (slider.evaluate().isNotEmpty) {
        expect(tester.widget<Slider>(slider).value, .9);
      }
      await tester.tap(key('playon-device-Galaxy Buds'));
      await tester.pumpAndSettle();
      expect(log.skip(1), ['output Galaxy Buds', 'take']);
      expect(ui.remote, isNull);
    });

    testWidgets('Play On names the system output once', (tester) async {
      final (ui, log) = await app(tester, const Size(1280, 820));
      ui
        ..setAvailableDevices([
          'This Device',
          'Speaker',
          'G522 LIGHTSPEED',
        ], system: 'G522 LIGHTSPEED')
        ..openSheet(BreezeSheetType.playOn);
      await tester.pumpAndSettle();
      Finder row(String d) => key('playon-device-$d');
      Finder within(String d, String text) =>
          find.descendant(of: row(d), matching: find.text(text));
      expect(row('G522 LIGHTSPEED'), findsNothing);
      expect(within('This Device', 'G522 LIGHTSPEED'), findsOneWidget);
      expect(within('This Device', 'System default'), findsOneWidget);
      expect(
        tester.getCenter(within('Speaker', 'Speaker')).dy,
        closeTo(tester.getCenter(row('Speaker')).dy, 1),
      );
      // Picked by name before: it is the same output, so the same row.
      ui.selectDevice('G522 LIGHTSPEED');
      expect(ui.chosenOutput, 'This Device');
      // The system moves on, Breeze stays on what was picked.
      ui.setAvailableDevices([
        'This Device',
        'Speaker',
        'G522 LIGHTSPEED',
      ], system: 'Speaker');
      expect(ui.chosenOutput, 'G522 LIGHTSPEED');
      expect(ui.outputChoices, ['This Device', 'G522 LIGHTSPEED']);
      await tester.pumpAndSettle();
      await tester.tap(row('This Device'));
      await tester.pumpAndSettle();
      expect(log, contains('output This Device'));
    });

    testWidgets('the banner reads well in every theme, glass and language', (tester) async {
      final (ui, _) = await app(tester, const Size(360, 740));
      ui.setRemote(tv(playing: true));
      ui.setLanguage('pt-BR');
      addTearDown(() => ui.setLanguage('en'));
      for (final theme in BreezeThemeMode.values) {
        for (final glass in GlassAppearance.values) {
          ui
            ..setThemeMode(theme)
            ..setGlassAppearance(glass);
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
        }
      }
      expect(find.text('Tocar neste dispositivo'), findsOneWidget);
      ui.setMobileNavCollapsed(true);
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.getRect(key('remote-banner-mini')).bottom,
        lessThan(tester.getRect(key('mobile-mini-player')).top),
      );
      ui.setRemote(null);
      await tester.pumpAndSettle();
    });
  });
}

QueueController container(BreezeUiController ui) =>
    ui.container.read(queueProvider.notifier);
