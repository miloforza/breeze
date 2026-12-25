import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/breeze_ui.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

BreezeUiController _make() => BreezeUiController(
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
);

Uint8List _pixels(List<Color> colors) => Uint8List.fromList([
  for (final c in colors)
    for (final v in [c.r, c.g, c.b, c.a]) (v * 255).round(),
]);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('every accent is readable in every theme', () {
    const covers = [
      Color(0xFFFFFFFF), Color(0xFF000000), Color(0xFF808080),
      Color(0xFFFFFF00), Color(0xFF0000FF), Color(0xFFFF0000),
      Color(0xFF00FF00), Color(0xFF3A1F66), Color(0xFFC8502E),
    ];
    for (final mode in BreezeThemeMode.values) {
      final base = BreezePalette.of(mode);
      void check(String name, Color accent) {
        for (final on in [base.canvas, base.surface, accentInkFor(mode)]) {
          expect(
            contrastOf(accent, on),
            greaterThanOrEqualTo(4.5),
            reason: '$name $mode on $on',
          );
        }
      }

      for (final a in BreezeAccent.values) {
        if (a.of(mode, null) case final color?) check(a.name, color);
      }
      for (final c in covers) {
        check('cover $c', BreezeAccent.artwork.of(mode, c)!);
      }
    }
  });

  test('a cover gives its vivid colour, a grey one its average', () {
    const red = Color(0xFFC03020), grey = Color(0xFF909090);
    final vivid = vividColor(_pixels([red, ...List.filled(9, grey)]))!;
    expect(HSLColor.fromColor(vivid).hue, closeTo(HSLColor.fromColor(red).hue, 2));
    expect(vividColor(_pixels([grey, grey])), grey);
    expect(vividColor(_pixels([const Color(0x00000000)])), isNull);
    expect(vividColor(Uint8List(0)), isNull);
  });

  test('two strong colours give the stronger one, not the mud between', () {
    const sky = Color(0xFF8CC4DC), shirt = Color(0xFFC03028);
    final color = vividColor(
      _pixels([...List.filled(60, sky), ...List.filled(8, shirt)]),
    )!;
    expect(HSLColor.fromColor(color).hue, closeTo(HSLColor.fromColor(sky).hue, 3));
    // A small, intense guitar in front of a big, pale sky.
    const guitar = Color(0xFFD07020);
    final pale = vividColor(
      _pixels([...List.filled(30, sky), ...List.filled(8, guitar)]),
    )!;
    expect(HSLColor.fromColor(pale).hue, closeTo(HSLColor.fromColor(sky).hue, 3));
    // Reds sit on both sides of the colour wheel's start.
    final red = vividColor(
      _pixels([const Color(0xFFD02030), const Color(0xFFD03020), sky]),
    )!;
    expect((HSLColor.fromColor(red).hue + 30) % 360, closeTo(30, 6));
  });

  test('white words stay readable on any cover wash', () {
    for (var hue = 0.0; hue < 360; hue += 15) {
      final cover = HSLColor.fromAHSL(1, hue, 1, 0.6).toColor();
      final wash = ArtworkPalette.fromCover(cover)
          .ambientDecoration(themeMode: BreezeThemeMode.dark)
          .gradient!
          .colors;
      for (final c in wash) {
        expect(contrastOf(Colors.white, c), greaterThan(4.5), reason: '$hue');
      }
    }
  });

  test('choices are saved, and old or broken settings change nothing', () {
    final ui = _make();
    final blue = BreezePalette.dark.accent;
    expect(ui.accent, BreezeAccent.artwork);
    expect(ui.glassAppearance, GlassAppearance.clearGlass);
    expect(ui.glassTint, isFalse);
    expect(ui.palette.accent, blue);
    ui.applySettings({'theme': 'oled', 'accent': 'nonsense', 'glassTint': 3});
    expect((ui.themeMode, ui.accent, ui.glassTint), (
      BreezeThemeMode.oled,
      BreezeAccent.artwork,
      false,
    ));
    ui
      ..setAccent(BreezeAccent.teal)
      ..setGlassTint(true)
      ..setFollowSystem(true);
    final next = _make()..applySettings(ui.settingsJson);
    expect(next.accent, BreezeAccent.teal);
    expect(next.glassTint, isTrue);
    expect(next.followSystem, isTrue);
    expect(next.palette.accent, BreezeAccent.teal.dark);
    // Whoever kept Breeze blue before Artwork became the default keeps it.
    final kept = _make()..applySettings({'accent': 'breeze'});
    expect(kept.accent, BreezeAccent.breeze);
  });

  test('an update without new colours keeps the very same theme', () {
    final ui = _make()..setArtColor(const Color(0xFFC8502E));
    final theme = ui.palette.toThemeData();
    ui.setGlassTint(true);
    expect(ui.palette.toThemeData(), same(theme));
    ui.setAccent(BreezeAccent.teal);
    expect(ui.palette.toThemeData(), isNot(same(theme)));
  });

  test('System follows the device, and picking a theme stops it', () {
    final ui = _make()..setFollowSystem(true);
    var told = 0;
    ui.addListener(() => told++);
    ui.setSystemBrightness(Brightness.light);
    expect((ui.themeMode, told), (BreezeThemeMode.light, 1));
    ui.setSystemBrightness(Brightness.dark);
    expect((ui.themeMode, told), (BreezeThemeMode.dark, 2));
    ui.setThemeMode(BreezeThemeMode.oled);
    ui.setSystemBrightness(Brightness.light);
    expect((ui.themeMode, ui.followSystem), (BreezeThemeMode.oled, false));
  });

  test('Artwork uses the cover, and Breeze blue until there is one', () {
    final ui = _make()..setAccent(BreezeAccent.artwork);
    expect(ui.palette.accent, BreezePalette.dark.accent);
    ui.setArtColor(const Color(0xFFC8502E));
    expect(ui.palette.accent, isNot(BreezePalette.dark.accent));
    ui.setArtColor(null);
    expect(ui.palette.accent, BreezePalette.dark.accent);
  });

  testWidgets('reads the colour of a real picture', (tester) async {
    final color = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFF2060C0), BlendMode.src);
      final image = await recorder.endRecording().toImage(60, 60);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return coverColor(MemoryImage(png!.buffer.asUint8List()));
    });
    expect(color, const Color(0xFF2060C0));
    final broken = await tester.runAsync(
      () => coverColor(MemoryImage(Uint8List.fromList([1, 2, 3]))),
    );
    expect(broken, isNull);
  });

  testWidgets('Settings offers the accents and the glass tint', (tester) async {
    tester.view
      ..physicalSize = const Size(1280, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final ui = _make();
    await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
    ui
      ..openSettings.add('appearance')
      ..setRoute(BreezeRoute.settings);
    await tester.pumpAndSettle();
    Finder key(String id) => find.byKey(ValueKey(id));

    await tester.tap(key('settings-accent'));
    await tester.pumpAndSettle();
    await tester.tap(key('settings-accent-Purple'));
    await tester.pumpAndSettle();
    expect(ui.accent, BreezeAccent.purple);
    final theme = Theme.of(tester.element(key('settings-scroll')));
    expect(theme.colorScheme.primary, BreezeAccent.purple.dark);

    await tester.tap(key('settings-glass-tint'));
    await tester.pumpAndSettle();
    expect(ui.glassTint, isTrue);

    await tester.tap(key('settings-theme'));
    await tester.pumpAndSettle();
    await tester.tap(key('settings-theme-System'));
    await tester.pumpAndSettle();
    expect((ui.followSystem, ui.themeMode), (true, BreezeThemeMode.light));
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(ui.themeMode, BreezeThemeMode.dark);

    for (final mode in BreezeThemeMode.values) {
      for (final glass in GlassAppearance.values) {
        ui
          ..setThemeMode(mode)
          ..setGlassAppearance(glass)
          ..setAccent(BreezeAccent.artwork);
        await tester.pump(const Duration(milliseconds: 20));
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpAndSettle();
  });
}
