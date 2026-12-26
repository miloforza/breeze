import 'dart:io';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/desktop_app.dart';
import 'package:breeze_next/desktop/downloads.dart';
import 'package:breeze_next/ios/ios_host.dart';
import 'package:breeze_next/ui/components/app_icon_picker.dart';
import 'package:breeze_next/ui/components/output_button.dart';
import 'package:breeze_next/ui/state/phone_actions.dart';
import 'package:breeze_next/ui/theme/tokens.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support.dart';

/// The iPhone's Dart half against a stand-in for `HostBridge.swift`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.melo.music/host');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late Engine engine;
  late DesktopBreeze app;
  late List<MethodCall> sent;
  late Json network;

  Future<void> until(bool Function() ok, String what) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue, reason: what);
  }

  /// What iOS says to Dart.
  Future<void> ios(String method, [Object? arguments]) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );

  Future<void> boot() async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return switch (call.method) {
        'status' => {'deviceName': 'iPhone', 'version': '0.7.0'},
        'network' => network,
        _ => null,
      };
    });
    app = await DesktopBreeze.boot(
      dataDir: dir,
      engine: engine = Engine(),
      executor: NativeDatabase(File('${dir.path}/breeze.db')),
      http: stub((_) => (404, '')),
      extract: (id, token) async => [audio(id)],
      vault: Vault(),
      host: await IosHost.create(vault: Vault(), cacheDir: dir),
      mediaControls: false,
    );
  }

  Future<void> play() async {
    await app.ui.playTrack(song(1), contextTracks: [song(1), song(2)]);
    await until(() => engine.log.any((l) => l.startsWith('open')), 'opened');
    engine.signals
      ..add(AudioEvent(engine.generation, Signal.ready))
      ..add(
        AudioEvent(
          engine.generation,
          Signal.duration,
          const Duration(seconds: 200),
        ),
      )
      ..add(
        AudioEvent(
          engine.generation,
          Signal.position,
          const Duration(seconds: 1),
        ),
      );
    await until(() => app.player.state.phase == Phase.playing, 'playing');
  }

  Json? shown() {
    final last = sent.where((c) => c.method == 'publish').lastOrNull;
    return last == null ? null : Json.from(last.arguments as Map);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('breeze-ios-');
    sent = [];
    network = {'connected': true, 'metered': false};
  });
  tearDown(() async {
    await app.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });

  test('the lock screen shows the song and its buttons work', () async {
    await boot();
    expect(app.ui.phone, isA<ApplePhone>());
    expect(sent.map((c) => c.method), contains('ready'));
    await play();
    await until(() => shown()?['playing'] == true, 'shown');
    expect(shown(), containsPair('title', 'Song 1'));
    expect(shown(), containsPair('duration', 200000));
    expect(shown(), containsPair('canNext', true));

    await ios('command', {'name': 'pause'});
    expect(app.player.state.playIntent, isFalse);
    await ios('command', {'name': 'pause'});
    expect(app.player.state.playIntent, isFalse, reason: 'not a toggle');
    await ios('command', {'name': 'resume'});
    expect(app.player.state.playIntent, isTrue);
    await ios('command', {'name': 'seek', 'ms': 42000.0});
    expect(engine.log, contains('seek 42'));
    await ios('command', {'name': 'next'});
    await until(() => app.ui.localTrack?.id == song(2).id, 'next song');
  });

  test('a call pauses the music and hands it back', () async {
    await boot();
    await play();
    await ios('interrupt', 'pause');
    expect(app.player.state.playIntent, isFalse);
    await ios('interrupt', 'resume');
    expect(app.player.state.playIntent, isTrue);
  });

  test('headphones are named, and iOS switches between outputs', () async {
    await boot();
    expect(app.ui.availableDevices, ['This Device', IosHost.picker]);
    await ios('output', {'kind': 'speaker'});
    await ios('output', {'kind': 'device', 'name': 'WH-1000XM4'});
    expect(app.ui.activeDeviceName, 'WH-1000XM4');
    app.ui.selectDevice(IosHost.picker);
    await pumpEventQueue();
    expect(sent.last.method, 'output.pick');
    expect(app.ui.activeDeviceName, 'WH-1000XM4', reason: 'until iOS switches');
    await ios('output', {'kind': 'speaker'});
    expect(app.ui.activeDeviceName, 'This Device');
    expect(app.ui.availableDevices, ['This Device', IosHost.picker]);
  });

  test('downloads wait for Wi-Fi', () async {
    network = {'connected': true, 'metered': true};
    await boot();
    final host = app.host!;
    expect(await host.downloadGate(wifiOnly: true), DownloadBlock.wifi);
    expect(await host.downloadGate(wifiOnly: false), DownloadBlock.none);
    network = {'connected': false};
    expect(await host.downloadGate(wifiOnly: false), DownloadBlock.offline);
  });

  test('a profile photo is found again after an update moved the app', () async {
    await File('${dir.path}/avatar-jpg-1.jpg').writeAsBytes([1]);
    final db = BreezeDb(NativeDatabase(File('${dir.path}/breeze.db')));
    await db.saveState('settings', {
      'profileAvatarPath': '/var/mobile/Old/Library/avatar-jpg-1.jpg',
    });
    await db.close();
    await boot();
    expect(app.ui.profileAvatarPath, '${dir.path}/avatar-jpg-1.jpg');
  });

  test('a Breeze Together link opens its sheet with the code', () async {
    await boot();
    await ios('link', 'breeze://together/ABC234');
    expect(app.ui.togetherDraft, 'ABC234');
  });

  test('the icon chosen in Settings goes to iOS', () async {
    await boot();
    final phone = app.ui.phone! as ApplePhone;
    expect(phone.icon, AppIcon.glass);
    await phone.setIcon(AppIcon.night);
    expect(sent.last.method, 'icon');
    expect(sent.last.arguments, 'AppIconNight');
    expect(phone.icon, AppIcon.night);
    // Every choice exists in the iOS project, and in Settings.
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    for (final icon in AppIcon.values) {
      final id = icon.id.isEmpty ? 'AppIcon' : icon.id;
      expect(project, contains(id));
      expect(
        File(
          'ios/Runner/Assets.xcassets/$id.appiconset/$id.png',
        ).existsSync(),
        isTrue,
      );
      expect(File('assets/icons/${icon.name}.webp').existsSync(), isTrue);
    }
  });

  testWidgets('Settings shows the icons and says when iOS refuses', (
    tester,
  ) async {
    // Only for the tear-down, which closes one.
    app = await tester.runAsync(() async {
      await boot();
      return app;
    }) as DesktopBreeze;
    final phone = _Phone();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppIconPicker(
            phone: phone,
            palette: BreezePalette.of(BreezeThemeMode.dark),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('app-icon-classic')));
    await tester.pumpAndSettle();
    expect(phone.icon, AppIcon.classic);
    phone.refuses = true;
    await tester.tap(find.byKey(const ValueKey('app-icon-frosted')));
    await tester.pumpAndSettle();
    expect(phone.icon, AppIcon.classic);
    expect(find.textContaining('Could not change the icon'), findsOneWidget);
  });

  test('a sign-in code from the camera asks in Breeze', () async {
    await boot();
    await ios('link', 'breeze://tv-auth?code=ABC234');
    await pumpEventQueue();
    // Nobody is signed in here yet, so that comes first.
    expect(app.ui.signInCode, 'ABC234');
    expect(app.ui.activeSheet, BreezeSheetType.signIn);
    app.ui.closeSheet();
    await ios('link', 'breeze://tv-auth?code=nope');
    await pumpEventQueue();
    expect(app.ui.activeSheet, isNull);
  });

  test('settings that only work on Android are not offered', () async {
    await boot();
    expect(app.ui.onCacheAudioChanged, isNull);
  });

  test('plays at full signal: the iPhone sets how loud it is', () async {
    await boot();
    expect(app.ui.localVolume, 1);
  });

  test('loud songs are turned down before the effects', () {
    double level(AudioSource source) => MediaKitAudioEngine.levelOf(source);
    final uri = Uri.parse('https://x.invalid/a');
    expect(level(AudioSource(uri, loudness: 6.12, client: 'c')), -6.12);
    expect(level(AudioSource(uri, loudness: -3, client: 'c')), 0);
    expect(level(AudioSource(uri, loudness: 40, client: 'c')), -14);
    expect(level(AudioSource(uri, live: true)), -6);
    expect(level(AudioSource(uri, client: 'offline')), -6);
    expect(level(AudioSource(uri)), 0, reason: 'a podcast');
  });

  test('a computer turns loud songs down less', () {
    double level(AudioSource source) =>
        MediaKitAudioEngine.levelOf(source, allowance: 5);
    final uri = Uri.parse('https://x.invalid/a');
    expect(level(AudioSource(uri, loudness: 8, client: 'c')), -3);
    expect(level(AudioSource(uri, loudness: 4, client: 'c')), 0);
    expect(level(AudioSource(uri, loudness: 40, client: 'c')), -14);
    expect(level(AudioSource(uri, live: true)), -1);
    expect(level(AudioSource(uri)), 0, reason: 'a podcast');
  });

  test('the volume slider undoes the curve of libmpv', () {
    for (final share in [0.0, .01, .29, .5, 1.0]) {
      final told = MediaKitAudioEngine.mpvVolume(share) / 100;
      expect(told * told * told, closeTo(share, 1e-9));
    }
  });

  test('how loud a song is comes along with its stream', () async {
    final resolver = StreamResolver(
      (_, _) async => InnerTubeExtractor.parseAdaptiveAudio([
        {
          'url': 'https://x.invalid/a?itag=251',
          'mimeType': 'audio/webm',
          'bitrate': 137000,
          'loudnessDb': 6.12,
        },
      ], 'agent'),
    );
    final source = await resolver.resolve(song(1), Quality.high, CancelToken());
    expect(source.loudness, 6.12);
  });

  test('the player knows what the music comes out of', () async {
    await boot();
    final phone = app.ui.phone! as ApplePhone;
    expect(phone.output, (name: 'iPhone', port: 'phone'));
    await ios('output', {'kind': 'device', 'name': 'WH-1000XM4'});
    expect(phone.output, (name: 'WH-1000XM4', port: 'device'));
    await ios('output', {'kind': 'device', 'name': 'TV', 'port': 'airplay'});
    expect(phone.output, (name: 'TV', port: 'airplay'));
    await phone.pickOutput();
    expect(sent.last.method, 'output.pick');
  });

  test('every output gets a fitting picture', () {
    String look(String name, [String port = 'device']) =>
        outputLook((name: name, port: port)).symbols.first;
    expect(look('iPhone', 'phone'), 'iphone');
    expect(look("Somebody's AirPods"), 'airpods.gen4');
    expect(look('AirPods Pro'), 'airpods.pro');
    expect(look('AirPods Max'), 'airpods.max');
    expect(look('WH-1000XM4'), 'headphones');
    expect(look('WF-1000XM4'), 'earbuds');
    expect(look('Some Buds'), 'earbuds');
    expect(look('Kitchen Speaker'), 'hifispeaker.fill');
    expect(look('Headphones', 'wired'), 'earpods');
    expect(look('Living Room', 'airplay'), 'airplay.audio');
  });

  testWidgets('the player shows it, and a tap opens the list', (tester) async {
    final phone = _Phone();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OutputButton(phone: phone, palette: BreezePalette.oled),
        ),
      ),
    );
    expect(find.text('WH-1000XM4'), findsOneWidget);
    expect(find.byIcon(Icons.headphones_rounded), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('big-player-output')));
    expect(phone.picked, 1);
  });
}

class _Phone implements ApplePhone {
  int picked = 0;
  bool refuses = false;
  @override
  AppIcon icon = AppIcon.glass;
  @override
  Future<void> setIcon(AppIcon next) async {
    if (refuses) throw PlatformException(code: 'icon');
    icon = next;
  }

  @override
  ({String name, String port}) get output =>
      (name: 'WH-1000XM4', port: 'device');
  @override
  Future<void> pickOutput() async => picked++;
  @override
  Future<Uint8List?> symbol(List<String> names) async => null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
