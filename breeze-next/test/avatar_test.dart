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
  var url = '';
  List<int> kept = const [];
  var saves = 0, offline = false;

  Dio get dio => stub((o) {
    final path = o.uri.path;
    Json user() => {'user': {'id': 'u1', 'email': 'a@example.com', 'avatarUrl': url}};
    if (path.endsWith('/auth/login')) {
      return (200, {...user(), 'accessToken': 'a', 'refreshToken': 'r'});
    }
    if (offline) return (503, {'error': 'offline'});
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
    if (path.endsWith('/auth/me')) return (200, user());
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

    // Taken away on the PC: gone from the phone too.
    pc.ui.removeProfileAvatar();
    await pc.syncAvatar();
    expect(server.url, isEmpty);
    await phone.syncAvatar();
    expect(phone.ui.profileAvatarPath, isNull);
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

  test('signing out takes the account picture along, and leaves an own one', () async {
    final server = _Server();
    final app = await _boot(server);
    app.ui.setProfileAvatarPath('/own.png');
    app.ui.forgetSyncedAvatar();
    expect(app.ui.profileAvatarPath, '/own.png');
    app.ui
      ..setSyncedAvatar('/account.png', 'https://cloud.example/v1/avatars/1')
      ..forgetSyncedAvatar();
    expect(app.ui.profileAvatarPath, isNull);
    expect(app.ui.syncedAvatar, isEmpty);
  });
}
