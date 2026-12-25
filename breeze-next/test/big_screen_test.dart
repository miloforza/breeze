import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/desktop/big_screen.dart';
import 'package:breeze_next/desktop/gamepad.dart';
import 'package:breeze_next/ui/tv/tv_focus.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

/// The Steam Deck's Game Mode: its screen, and controllers.
void main() {
  test('Game Mode is recognised, the desktop is not', () {
    expect(onBigScreen({}), isFalse);
    expect(onBigScreen({'XDG_CURRENT_DESKTOP': 'KDE'}), isFalse);
    // Steam sets this one on the Deck's desktop too.
    expect(onBigScreen({'SteamDeck': '1'}), isFalse);
    expect(onBigScreen({'XDG_CURRENT_DESKTOP': 'gamescope'}), isTrue);
    expect(onBigScreen({'GAMESCOPE_WAYLAND_DISPLAY': 'gamescope-0'}), isTrue);
    expect(onBigScreen({'BREEZE_BIG_SCREEN': '1'}), isTrue);
    expect(
      onBigScreen({
        'BREEZE_BIG_SCREEN': '0',
        'XDG_CURRENT_DESKTOP': 'gamescope',
      }),
      isFalse,
    );
  });

  test('a stick points one way and lets go near its middle', () {
    expect(stickDirection(9000, -4000, null), isNull);
    expect(stickDirection(30000, -4000, null), Pad.right);
    expect(stickDirection(-30000, 0, null), Pad.left);
    expect(stickDirection(1000, -25000, null), Pad.up);
    expect(stickDirection(1000, 25000, null), Pad.down);
    expect(stickDirection(14000, 0, null), isNull);
    expect(stickDirection(14000, 0, Pad.right), Pad.right);
    expect(stickDirection(9000, 0, Pad.right), isNull);
  });

  test('held arrows repeat, held buttons do not', () {
    final sent = <(ui.KeyEventType, int)>[];
    final pad = PadKeys((k) => sent.add((k.type, k.logical)));
    Duration ms(int n) => Duration(milliseconds: n);
    final arrow = LogicalKeyboardKey.arrowDown.keyId;
    final ok = LogicalKeyboardKey.gameButtonA.keyId;
    pad.update({Pad.down, Pad.a}, ms(0));
    pad.update({Pad.down, Pad.a}, ms(400));
    expect(sent, [
      (ui.KeyEventType.down, arrow),
      (ui.KeyEventType.down, ok),
    ]);
    sent.clear();
    pad.update({Pad.down, Pad.a}, ms(430));
    pad.update({Pad.down, Pad.a}, ms(480));
    pad.update({Pad.down, Pad.a}, ms(545));
    expect(sent, [
      (ui.KeyEventType.repeat, arrow),
      (ui.KeyEventType.repeat, arrow),
    ]);
    sent.clear();
    pad.update({}, ms(560));
    expect(sent, [
      (ui.KeyEventType.up, arrow),
      (ui.KeyEventType.up, ok),
    ]);
  });

  group('on the Deck', () {
    late BreezeUiController app;
    var clock = Duration.zero;
    final pad = PadKeys();

    Future<void> rest(WidgetTester tester, [int times = 14]) async {
      for (var i = 0; i < times; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> press(WidgetTester tester, Pad button) async {
      pad.update({button}, clock += const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      pad.update({}, clock += const Duration(milliseconds: 50));
      await rest(tester);
      final e = tester.takeException();
      expect(e, isNull, reason: e is FlutterError ? e.toStringDeep() : null);
    }

    String? focused() {
      final node = FocusManager.instance.primaryFocus;
      if (node is! TvNode) return null;
      String? found;
      node.context!.visitAncestorElements((e) {
        if (e.widget.key case ValueKey<String>(:final value)) {
          found = value;
          return false;
        }
        return true;
      });
      return found;
    }

    Future<void> open(WidgetTester tester, Size screen) async {
      tester.view
        ..physicalSize = screen
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [
          engineProvider.overrideWithValue(Engine()),
          dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
          clientVersionProvider.overrideWithValue('1'),
          resolverProvider.overrideWithValue(
            StreamResolver((id, token) async => throw StateError('offline')),
          ),
        ],
      );
      // No phone and no window: exactly what main.dart leaves out there.
      app = BreezeUiController(container)
        ..isTv = true
        ..setHome(
          sections: [
            CatalogSection('Fresh', [
              for (var i = 0; i < 12; i++) song(i),
            ], const []),
          ],
          genres: const [],
        );
      container
          .read(queueProvider.notifier)
          .replace(Timeline([for (var i = 0; i < 4; i++) entry(i)], index: 1));
      await tester.pumpWidget(
        BigScreen(child: BreezeApp(controller: app, loadNetworkImage: false)),
      );
      await rest(tester, 30);
      expect(tester.takeException(), isNull);
    }

    for (final (screen, inside) in const [
      (Size(1280, 800), Size(960, 600)),
      (Size(1920, 1080), Size(960, 540)),
      (Size(3840, 2160), Size(960, 540)),
      (Size(2560, 1080), Size(1280, 540)),
    ]) {
      testWidgets('fills $screen and looks like a television', (tester) async {
        await open(tester, screen);
        final shell = find.byKey(const ValueKey('breeze-tv-shell'));
        expect(tester.getRect(shell).size, screen);
        expect(tester.getTopLeft(shell), Offset.zero);
        final media = MediaQuery.of(tester.element(shell));
        expect(media.size.width, closeTo(inside.width, .01));
        expect(media.size.height, closeTo(inside.height, .01));
        expect(
          media.devicePixelRatio * media.size.width,
          closeTo(screen.width, .01),
          reason: 'covers are read for the real pixels',
        );
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a click lands on what is under the pointer', (tester) async {
      await open(tester, const Size(1280, 800));
      final card = find.byKey(ValueKey('tv-track-${song(2).id}'));
      final mouse = await tester.startGesture(
        tester.getCenter(card),
        kind: ui.PointerDeviceKind.mouse,
      );
      await mouse.up();
      await rest(tester);
      expect(app.currentTrack?.id, song(2).id);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a controller moves, opens the player and leaves', (
      tester,
    ) async {
      await open(tester, const Size(1280, 800));
      var left = 0;
      app.onLeave = () => left++;
      expect(focused(), 'tv-home-playing');
      await press(tester, Pad.down);
      expect(focused(), 'tv-track-${song(0).id}');
      await press(tester, Pad.right);
      expect(focused(), 'tv-track-${song(1).id}');
      await press(tester, Pad.y);
      expect(app.contextMenuTrack, isNotNull);
      await press(tester, Pad.b);
      expect(app.contextMenuTrack, isNull);

      await press(tester, Pad.start);
      expect(app.bigPlayerOpen, isTrue);
      await press(tester, Pad.start);
      expect(app.bigPlayerOpen, isFalse);

      // To the rail, a warning, then out.
      await press(tester, Pad.b);
      expect(focused(), startsWith('tv-rail'));
      await press(tester, Pad.b);
      expect(left, 0);
      await press(tester, Pad.b);
      expect(left, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  });

  /// A controller that SDL makes up, so nothing else on the computer sees it.
  /// `BREEZE_RUN_NATIVE=1 flutter test …`.
  test(
    'SDL reads a real button press',
    () async {
      final sent = <(ui.KeyEventType, int)>[];
      final pads = Gamepads.start(
        keys: PadKeys((k) => sent.add((k.type, k.logical))),
      );
      expect(pads, isNotNull);
      final sdl = DynamicLibrary.open('libSDL2-2.0.so.0');
      final at = sdl
          .lookupFunction<
            Int32 Function(Int32, Int32, Int32, Int32),
            int Function(int, int, int, int)
          >('SDL_JoystickAttachVirtual')(1, 6, 15, 0);
      expect(at, greaterThanOrEqualTo(0));
      final stick = sdl
          .lookupFunction<
            Pointer<Void> Function(Int32),
            Pointer<Void> Function(int)
          >('SDL_JoystickOpen')(at);
      final push = sdl
          .lookupFunction<
            Int32 Function(Pointer<Void>, Int32, Uint8),
            int Function(Pointer<Void>, int, int)
          >('SDL_JoystickSetVirtualButton');
      final lean = sdl
          .lookupFunction<
            Int32 Function(Pointer<Void>, Int32, Int16),
            int Function(Pointer<Void>, int, int)
          >('SDL_JoystickSetVirtualAxis');
      Future<void> wait([int ms = 100]) =>
          Future<void>.delayed(Duration(milliseconds: ms));
      // Triggers rest at one end.
      lean(stick, 4, -32768);
      lean(stick, 5, -32768);
      await wait(1300);
      expect(pads!.connected, greaterThan(0));
      sent.clear();
      push(stick, 0, 1);
      await wait();
      push(stick, 0, 0);
      await wait();
      lean(stick, 0, 32000);
      await wait();
      lean(stick, 0, 0);
      await wait();
      final ok = LogicalKeyboardKey.gameButtonA.keyId;
      final right = LogicalKeyboardKey.arrowRight.keyId;
      expect(sent, [
        (ui.KeyEventType.down, ok),
        (ui.KeyEventType.up, ok),
        (ui.KeyEventType.down, right),
        (ui.KeyEventType.up, right),
      ]);
      pads.stop();
    },
    skip: Platform.environment['BREEZE_RUN_NATIVE'] != '1',
  );
}
