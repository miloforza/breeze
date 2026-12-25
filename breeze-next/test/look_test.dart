import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/src/parcel.dart';
import 'package:breeze_next/ui/components/genre_card.dart';
import 'package:breeze_next/ui/components/look_change.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

final _key = Uint8List.fromList(List.generate(32, (i) => i));
final _picture = File('assets/genres/jazz.webp').readAsBytesSync();
final _pack = Parcel.seal([
  (
    words: ['blue teapot'],
    key: _key,
    parts: [
      {
        'jazz': _picture,
        'anime': _picture,
        'rock': _picture,
        'radio': _picture,
      },
      {'a': Uint8List(16), 'b': utf8.encode('{"shapes":[]}')},
    ],
  ),
], random: Random(3));

BreezeUiController _controller([List<String>? log]) =>
    BreezeUiController(
        ProviderContainer(
          overrides: [
            engineProvider.overrideWithValue(Engine()),
            dbProvider.overrideWithValue(BreezeDb(NativeDatabase.memory())),
            clientVersionProvider.overrideWithValue('1'),
            resolverProvider.overrideWithValue(
              StreamResolver((id, token) async => throw StateError('offline')),
            ),
          ],
        ),
      )
      ..loadPack = (() async => _pack)
      ..onClip = ((sound, volume) async => log?.add('clip ${sound.length}'))
      ..onClipStop = (() async => log?.add('stop'));

void main() {
  Future<void> step(WidgetTester tester, [int ms = 50]) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 6)),
    );
    await tester.pump(Duration(milliseconds: ms));
  }

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await step(tester, 33);
    }
    expect(done(), isTrue);
  }

  Future<BreezeUiController> open(
    WidgetTester tester, {
    List<String>? log,
    bool calm = false,
  }) async {
    tester.view
      ..physicalSize = const Size(412, 892)
      ..devicePixelRatio = 1;
    if (calm) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
    }
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final ui = _controller(log);
    await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
    ui.setRoute(BreezeRoute.search);
    for (var i = 0; i < 12; i++) {
      await step(tester);
    }
    return ui;
  }

  Future<void> hold(
    WidgetTester tester, [
    Duration long = const Duration(milliseconds: 5100),
  ]) async {
    final finger = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('search-anime'))),
    );
    await tester.pump(long);
    await finger.up();
  }

  Future<void> ask(WidgetTester tester, BreezeUiController ui) async {
    for (var i = 0; i < 11; i++) {
      ui.registerWordmarkTap();
    }
    await step(tester);
    await hold(tester);
    await step(tester);
    expect(ui.lookAsking, isTrue);
  }

  final words = find.byKey(const ValueKey('look-words'));
  Future<void> type(WidgetTester tester, String text) async {
    for (var i = 1; i <= text.length; i++) {
      await tester.enterText(words, text.substring(0, i));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 70));
  }

  testWidgets('a hold does nothing without the taps, or a minute after', (
    tester,
  ) async {
    final ui = await open(tester);
    final felt = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      },
    );
    for (var i = 0; i < 10; i++) {
      ui.registerWordmarkTap();
    }
    expect(ui.lookReady, isFalse);
    ui.registerWordmarkTap();
    expect(ui.lookReady, isTrue);
    expect(felt, ['HapticFeedbackType.mediumImpact']);
    await tester.pump(const Duration(seconds: 61));
    expect(ui.lookReady, isFalse);
    await tester.pump();
    await hold(tester);
    await step(tester);
    expect(ui.lookAsking, isFalse);
    await close(tester);
  });

  testWidgets('a short hold is not enough', (tester) async {
    final ui = await open(tester);
    for (var i = 0; i < 11; i++) {
      ui.registerWordmarkTap();
    }
    await step(tester);
    final finger = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('search-anime'))),
    );
    await tester.pump(const Duration(milliseconds: 4800));
    expect(ui.lookAsking, isFalse);
    await tester.pump(const Duration(milliseconds: 300));
    expect(ui.lookAsking, isTrue);
    await finger.up();
    await close(tester);
  });

  testWidgets('a television wants the same long hold, by button or touch', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(960, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final card = find.byKey(const ValueKey('tv-search-anime'));
    for (final touch in [false, true]) {
      final ui = _controller()..isTv = true;
      await tester.pumpWidget(
        BreezeApp(key: UniqueKey(), controller: ui, loadNetworkImage: false),
      );
      ui.setRoute(BreezeRoute.search);
      for (var i = 0; i < 12; i++) {
        await step(tester);
      }
      for (var i = 0; i < 11; i++) {
        ui.registerWordmarkTap();
      }
      await step(tester);
      bool there() => tester
          .getRect(card)
          .contains(FocusManager.instance.primaryFocus!.rect.center);
      for (var i = 0; i < 20 && !there(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await step(tester);
      }
      expect(there(), isTrue);
      // The Menu button is no short cut.
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      expect(ui.lookAsking, isFalse);
      TestGesture? finger;
      if (touch) {
        finger = await tester.startGesture(tester.getCenter(card));
      } else {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.gameButtonA);
      }
      await tester.pump(const Duration(milliseconds: 4800));
      expect(ui.lookAsking, isFalse);
      await tester.pump(const Duration(milliseconds: 300));
      expect(ui.lookAsking, isTrue);
      await finger?.up();
      if (!touch) await tester.sendKeyUpEvent(LogicalKeyboardKey.gameButtonA);
      await step(tester);
      expect(ui.route, BreezeRoute.search, reason: 'letting go opens nothing');
      await close(tester);
    }
  });

  testWidgets('other words change nothing; Back, Escape and a touch close it', (
    tester,
  ) async {
    final ui = await open(tester);
    await ask(tester, ui);
    // It says nothing about itself.
    expect(
      find.descendant(
        of: find.byType(LookChange),
        matching: find.byWidgetPredicate((w) => w is Text),
      ),
      findsNothing,
    );
    await tester.enterText(words, 'green teapot');
    for (var i = 0; i < 20; i++) {
      await step(tester);
    }
    expect(ui.lookAsking, isTrue);
    expect(ui.lookOn, isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await until(tester, () => !ui.lookAsking);
    expect(ui.lookOn, isFalse);

    await ask(tester, ui);
    expect(ui.handleBack(), isTrue);
    expect(ui.lookAsking, isFalse);
    await step(tester);
    await ask(tester, ui);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(ui.lookAsking, isFalse);
    await step(tester);
    await ask(tester, ui);
    await tester.tapAt(const Offset(200, 40));
    expect(ui.lookAsking, isFalse);
    await close(tester);
  });

  testWidgets('the words work by themselves, last, and work back', (
    tester,
  ) async {
    final log = <String>[];
    final ui = await open(tester, log: log);
    ui.onVolumeChanged = (v) async => log.add('v');
    await ask(tester, ui);
    await type(tester, 'Blue, TEAPOT');
    await until(tester, () => log.contains('clip 16'));
    // To the end, untouched.
    await until(tester, () => !ui.lookAsking);
    expect(tester.takeException(), isNull);
    expect(ui.lookArt.keys, containsAll(['jazz', 'anime']));
    expect(ui.lookVeiled, isEmpty);
    final volume = <double>[];
    ui.onVolumeChanged = (v) async => volume.add(v);
    await tester.pump(const Duration(seconds: 1));
    expect(volume, isEmpty, reason: 'the music is as loud as before');

    // Kept for the next start.
    late final BreezeUiController again;
    await tester.runAsync(() async {
      again = _controller()..applySettings(ui.settingsJson);
      for (var i = 0; i < 200 && !again.lookOn; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(again.lookArt, hasLength(4));

    log.clear();
    await ask(tester, ui);
    await type(tester, 'blue teapot');
    await until(tester, () => log.contains('clip 16'));
    for (var i = 0; i < 10; i++) {
      await step(tester);
    }
    // A touch ends it early, and the change still counts.
    await tester.tapAt(const Offset(200, 300));
    await until(tester, () => !ui.lookAsking);
    expect(log, contains('stop'));
    expect(ui.lookOn, isFalse);
    expect(ui.settingsJson.containsKey('look'), isFalse);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('words put in all at once do nothing until typed', (
    tester,
  ) async {
    final ui = await open(tester, calm: true);
    Future<void> waits() async {
      for (var i = 0; i < 20; i++) {
        await step(tester);
      }
      expect(ui.lookAsking, isTrue);
      expect(ui.lookOn, isFalse);
    }

    await ask(tester, ui);
    await tester.enterText(words, 'blue teapot');
    await waits();
    // Changing a letter of them by hand does not make them typed.
    await tester.enterText(words, 'blue teapo');
    await tester.enterText(words, 'blue teapot');
    await waits();
    // Nor does typing the start.
    await tester.enterText(words, '');
    await tester.enterText(words, 'b');
    await tester.enterText(words, 'blue teapot');
    await waits();
    // A keyboard that composes puts whole words in, and that is typing.
    await tester.enterText(words, '');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'blue teapot',
        selection: TextSelection.collapsed(offset: 11),
        composing: TextRange(start: 0, end: 11),
      ),
    );
    await until(tester, () => !ui.lookAsking);
    expect(ui.lookOn, isTrue);
    await close(tester);
  });

  testWidgets('who asked for less motion gets a quiet change', (tester) async {
    final log = <String>[];
    final ui = await open(tester, log: log, calm: true);
    await ask(tester, ui);
    await type(tester, 'blue teapot');
    await until(tester, () => !ui.lookAsking);
    expect(ui.lookOn, isTrue);
    expect(log.where((l) => l.startsWith('clip')), isEmpty);
    await close(tester);
  });

  test('a saved key that fits nothing leaves the usual pictures', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final bad in ['%%%', base64Encode(List.filled(32, 7)), 5]) {
      final ui = _controller()..applySettings({'look': bad});
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(ui.lookOn, isFalse);
    }
  });

  testWidgets('a card takes the other picture, and J-Rock has its own', (
    tester,
  ) async {
    late BuildContext at;
    final ui = _controller();
    await tester.pumpWidget(
      BreezeScope(
        controller: ui,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              at = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    ImageProvider? of(String? art) =>
        (GenreCard.picture(at, art, 90) as ResizeImage?)?.imageProvider;
    String asset(String art) => (of(art)! as AssetImage).assetName;
    expect(asset('rock'), 'assets/genres/rock.webp');
    expect(asset('jrock'), 'assets/genres/rock.webp');
    expect(of(null), isNull);
    expect(of('nothing'), isNull);
    final a = Uint8List.fromList(_picture), b = Uint8List.fromList(_picture);
    ui.wearLook(_key, {'rock': a});
    expect((of('jrock')! as MemoryImage).bytes, same(a));
    ui.wearLook(_key, {'rock': a, 'jrock': b});
    expect((of('rock')! as MemoryImage).bytes, same(a));
    expect((of('jrock')! as MemoryImage).bytes, same(b));
    expect(asset('jazz'), 'assets/genres/jazz.webp');
    ui.wearLook(const [], const {});
    expect(asset('rock'), 'assets/genres/rock.webp');
    await close(tester);
  });

  test('the file in the app is whole and says nothing', () {
    final file = File('assets/pack.bin').readAsBytesSync();
    expect(file.length, inInclusiveRange(Parcel.head, 4 << 20));
    // As good as random: every byte about as often as the others.
    final seen = List.filled(256, 0);
    for (final b in file) {
      seen[b]++;
    }
    final each = file.length / 256;
    expect(seen.every((n) => (n - each).abs() < each * .1), isTrue);
  });
}
