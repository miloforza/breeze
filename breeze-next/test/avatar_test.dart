import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/avatar.dart';
import 'package:breeze_next/ui/components/avatar_crop.dart';
import 'package:riverpod/riverpod.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

Future<Uint8List> _picture(int w, int h) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(Rect.fromLTWH(0, 0, w * 1.0, h * 1.0), Paint()..color = Colors.teal);
  final image = await recorder.endRecording().toImage(w, h);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

/// The account's side: one picture, with a new address each time.
class _Server {
  var url = '', name = 'Sam';

  /// The name was changed less than 30 days ago.
  var tooSoon = false;
  final names = <String>[];
  List<int> kept = const [];
  var saves = 0, offline = false;

  /// This device was signed out by another one.
  var ended = false;
  final left = <Object?>[];
  Completer<void>? hold;

  Dio get dio => _answers()
    ..interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, next) async {
          if (o.uri.path.endsWith('/auth/logout')) await hold?.future;
          next.next(o);
        },
      ),
    );

  Dio _answers() => stub((o) {
    final path = o.uri.path;
    Json user() => {
      'user': {'id': 'u1', 'email': 'a@example.com', 'displayName': name, 'avatarUrl': url},
    };
    if (path.endsWith('/auth/login')) {
      return (200, {...user(), 'accessToken': 'a', 'refreshToken': 'r'});
    }
    if (offline) return (503, {'error': 'offline'});
    if (path.endsWith('/auth/logout')) {
      left.add(object(o.data)['refreshToken']);
      return (200, {'ok': true});
    }
    if (ended) return (401, {'error': 'Session expired or revoked.'});
    if (path.endsWith('/auth/avatar')) {
      if (o.method == 'DELETE') {
        url = '';
      } else {
        kept = base64Decode('${object(o.data)['image']}');
        url = 'https://cloud.example/v1/avatars/${'${++saves}' * 32}';
      }
      return (200, user());
    }
    if (path.contains('/v1/avatars/')) return (200, kept);
    if (path.endsWith('/auth/me')) {
      if (o.method != 'PUT') return (200, user());
      final asked = '${object(o.data)['displayName']}';
      names.add(asked);
      if (asked == 'Rude') return (400, {'error': 'Choose another name.'});
      if (tooSoon) return (429, {'cooldown': true, 'error': 'Too soon.'});
      name = asked;
      return (200, user());
    }
    return (404, {'error': 'no'});
  });
}

Future<DesktopBreeze> _boot(_Server server) async {
  final dir = await Directory.systemTemp.createTemp('breeze-avatar');
  final app = await DesktopBreeze.boot(
    dataDir: dir,
    engine: Engine(),
    executor: NativeDatabase.memory(),
    http: server.dio,
    cloudEndpoint: 'https://cloud.example',
    vault: Vault(),
    extract: (id, token) async => [],
    mediaControls: false,
  );
  addTearDown(() async {
    await app.dispose();
    await dir.delete(recursive: true);
  });
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a large photo becomes a small square', () async {
    final small = await smallAvatar(await _picture(1600, 900));
    final frame = await (await ui.instantiateImageCodec(small)).getNextFrame();
    expect((frame.image.width, frame.image.height), (384, 384));
    expect(small.length, lessThan(700000));
    final tiny = await smallAvatar(await _picture(40, 60));
    final same = await (await ui.instantiateImageCodec(tiny)).getNextFrame();
    expect((same.image.width, same.image.height), (40, 40), reason: 'never enlarged');
  });

  test('a picture chosen on one device shows on the other', () async {
    final server = _Server();
    final phone = await _boot(server), pc = await _boot(server);
    for (final app in [phone, pc]) {
      await app.cloud.login('a@example.com', 'password');
      app.ui.setCloudUser(await app.cloud.user());
    }
    final chosen = await _picture(300, 300);

    // Without a connection it waits for the next try.
    server.offline = true;
    await phone.ui.setProfilePicture(chosen);
    await phone.syncAvatar();
    expect(phone.ui.avatarPending, isTrue);
    expect(File(phone.ui.profileAvatarPath!).readAsBytesSync(), chosen);
    server.offline = false;
    await phone.syncAvatar();
    expect(phone.ui.avatarPending, isFalse);
    expect(server.saves, 1);

    await pc.syncAvatar();
    expect(File(pc.ui.profileAvatarPath!).readAsBytesSync(), server.kept);
    expect(pc.ui.cloudUser!['avatarUrl'], server.url);

    // Taken away on the PC: gone from the phone as soon as the server says so,
    // even if the phone was just asking.
    final asking = phone.syncAvatar();
    pc.ui.removeProfileAvatar();
    await pc.syncAvatar();
    expect(server.url, isEmpty);
    phone.ui.onAccountChanged!();
    await asking;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(phone.ui.profileAvatarPath, isNull);
  });

  test('a name changed on one device shows on the other', () async {
    final server = _Server();
    final phone = await _boot(server), tv = await _boot(server);
    for (final app in [phone, tv]) {
      await app.cloud.login('a@example.com', 'password');
      app.ui.setCloudUser(await app.cloud.user());
      await app.syncAvatar();
    }
    Future<void> settle() async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await phone.syncAvatar();
    }

    // One from before, kept only on the TV, makes way for the new one.
    tv.ui.applySettings({...tv.ui.settingsJson, 'profileName': 'Living room'});
    expect(tv.ui.displayProfileName, 'Living room');

    server.offline = true;
    phone.ui.setProfileName('Mar');
    await settle();
    expect(phone.ui.namePending, isTrue);
    expect(phone.ui.displayProfileName, 'Mar');
    server.offline = false;
    await phone.syncAvatar();
    expect(phone.ui.namePending, isFalse);
    expect((server.name, phone.ui.displayProfileName), ('Mar', 'Mar'));
    tv.ui.onAccountChanged!();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(tv.ui.displayProfileName, 'Mar');

    // Saving it as it is does not use up the one change in 30 days.
    phone.ui.setProfileName('Mar');
    await settle();
    expect(server.names, ['Mar']);

    // Too soon, or one the account refuses: it stays on this device, is not
    // asked for again, and the picture still goes through.
    server.tooSoon = true;
    phone.ui.setProfileName('Marina');
    await settle();
    expect(phone.ui.displayProfileName, 'Marina');
    expect(phone.ui.namePending, isFalse);
    expect(server.name, 'Mar');
    server.tooSoon = false;
    phone.ui.setProfileName('Rude');
    await phone.ui.setProfilePicture(await _picture(60, 60));
    await settle();
    expect(server.names, ['Mar', 'Marina', 'Rude']);
    expect((phone.ui.namePending, phone.ui.avatarPending), (false, false));
    expect(server.saves, 1);
  });

  testWidgets('a picture is moved and zoomed before it is kept', (tester) async {
    // Red, green and blue from left to right.
    final bytes = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
      for (final (i, c) in const [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF)].indexed) {
        canvas.drawRect(Rect.fromLTWH(i * 600, 0, 600, 600), Paint()..color = c);
      }
      final image = await recorder.endRecording().toImage(1800, 600);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    final container = ProviderContainer();
    final app = BreezeUiController(container);
    addTearDown(app.dispose);
    final kept = <Uint8List>[];
    app
      ..onPickAvatar = (() async => bytes)
      ..onKeepAvatar = ((png) async {
        kept.add(png);
        return '/kept.png';
      });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) => TextButton(
          onPressed: () => chooseAvatar(context, app),
          child: const Text('pick'),
        )),
      ),
    ));
    Finder key(String k) => find.byKey(ValueKey(k));
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    Future<(int, Color)> save() async {
      await tester.tap(key('avatar-save'));
      await settle();
      return (await tester.runAsync(() async {
        final image = (await (await ui.instantiateImageCodec(kept.last)).getNextFrame()).image;
        final raw = (await image.toByteData())!;
        final at = (image.height ~/ 2 * image.width + image.width ~/ 2) * 4;
        expect(image.width, image.height);
        return (image.width, Color.fromARGB(raw.getUint8(at + 3), raw.getUint8(at), raw.getUint8(at + 1), raw.getUint8(at + 2)));
      }))!;
    }

    // Left alone it is the middle.
    await tester.tap(find.text('pick'));
    await settle();
    expect(await save(), (384, const Color(0xFF00FF00)));
    expect(app.profileAvatarPath, '/kept.png');

    // Pulled to the right, the left part shows, and never past its edge.
    await tester.tap(find.text('pick'));
    await settle();
    await tester.drag(key('avatar-place'), const Offset(900, 0));
    await tester.pump(const Duration(milliseconds: 50));
    expect((await save()).$2, const Color(0xFFFF0000));

    // Zoomed all the way in it is still the middle.
    await tester.tap(find.text('pick'));
    await settle();
    await tester.drag(key('avatar-zoom'), const Offset(400, 0));
    await tester.pump();
    expect(await save(), (120, const Color(0xFF00FF00)));

    // Called off, nothing changes.
    await tester.tap(find.text('pick'));
    await settle();
    await tester.tap(key('avatar-cancel'));
    await settle();
    expect(kept, hasLength(3));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  test('signing out takes the picture along at once, whoever does it', () async {
    final server = _Server();
    final app = await _boot(server);
    Future<void> signIn() async {
      server.ended = false;
      await app.cloud.login('a@example.com', 'password');
      app.ui.setCloudUser(await app.cloud.user());
      // Chosen before pictures were synced: only on this device.
      final own = File('${app.dataDir.path}/avatar-1.png')..writeAsBytesSync([1]);
      app.ui.setProfileAvatarPath(own.path);
    }

    Future<void> gone() async {
      expect(app.ui.cloudUser, isNull);
      expect(app.ui.profileAvatarPath, isNull);
      expect(app.ui.syncedAvatar, isEmpty);
      expect(app.ui.avatarPending, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(File('${app.dataDir.path}/avatar-1.png').existsSync(), isFalse);
    }

    // The server is slow to answer; the window does not wait for it.
    await signIn();
    server.hold = Completer<void>();
    await app.ui.cloud!.signOut().timeout(const Duration(seconds: 1));
    await gone();
    expect(server.left, isEmpty);
    server.hold!.complete();
    server.hold = null;
    await app.cloud.finishLogout();
    expect(server.left, ['r']);

    // Another device did it, and Settings opens.
    await signIn();
    server.ended = true;
    app.ui.setRoute(BreezeRoute.settings);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await gone();
    expect(app.ui.accountMessage, isNotNull);

    // Without a connection nobody is signed out.
    await signIn();
    server.offline = true;
    app.checkAccount();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(app.ui.cloudUser, isNotNull);
    expect(app.ui.profileAvatarPath, isNotNull);
  });
}
