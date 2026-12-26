import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/src/support_page.dart';
import 'package:breeze_next/ui/components/qr_code.dart';
import 'package:breeze_next/ui/components/whats_new.dart';
import 'package:breeze_next/ui/i18n/i18n.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';
import 'support.dart';

BreezeUiController _controller() => BreezeUiController(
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

void main() {
  tearDown(() => setLanguage('en'));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(
    WidgetTester tester,
    BreezeUiController ui, {
    Size size = const Size(412, 892),
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      BreezeApp(key: UniqueKey(), controller: ui, loadNetworkImage: false),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  final sheet = find.byKey(const ValueKey('whats-new'));

  testWidgets('it opens by itself, once', (tester) async {
    final ui = _controller();
    await show(tester, ui);
    ui.offerNews();
    await tester.pump(const Duration(milliseconds: 700));
    await settle(tester);
    expect(ui.activeSheet, BreezeSheetType.whatsNew);
    expect(sheet, findsOneWidget);
    ui.closeSheet();
    await settle(tester);

    // The next start knows.
    final again = _controller()..applySettings(ui.settingsJson);
    await show(tester, again);
    again.offerNews();
    await tester.pump(const Duration(seconds: 5));
    expect(again.activeSheet, isNull);
    await close(tester);
  });

  testWidgets('it waits for the opening and for an open sheet', (tester) async {
    final ui = _controller()..setOpeningAnimation('wave');
    ui
      ..playOpening()
      ..offerNews();
    await tester.pump(const Duration(seconds: 10));
    expect(ui.activeSheet, isNull);
    expect(ui.settingsJson['news'], 0, reason: 'not told yet');
    ui
      ..openSheet(BreezeSheetType.timer)
      ..openingDone();
    await tester.pump(const Duration(seconds: 5));
    expect(ui.activeSheet, BreezeSheetType.timer);
    ui.closeSheet();
    await tester.pump(const Duration(seconds: 1));
    expect(ui.activeSheet, BreezeSheetType.whatsNew);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('About opens it again', (tester) async {
    final ui = _controller();
    await show(tester, ui);
    ui.offerNews();
    await tester.pump(const Duration(milliseconds: 700));
    await settle(tester);
    expect(ui.activeSheet, BreezeSheetType.whatsNew);
    expect(find.byKey(const ValueKey('whats-new')), findsOneWidget);
    for (final name in ['Android', 'Android TV', 'iPhone', 'Windows', 'Linux']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('Mac · Coming Soon™'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ui
      ..closeSheet()
      ..setRoute(BreezeRoute.settings);
    await settle(tester);
    final button = find.byKey(const ValueKey('settings-whats-new'));
    await tester.scrollUntilVisible(
      button,
      400,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await settle(tester);
    await tester.ensureVisible(button);
    await settle(tester);
    await tester.tap(button);
    await settle(tester);
    expect(ui.activeSheet, BreezeSheetType.whatsNew);
    await close(tester);
  });

  testWidgets('one hint about the glass, once music plays and nothing else is open', (
    tester,
  ) async {
    final ui = _controller();
    expect(ui.glassTransparency, 1.0);
    await show(tester, ui);
    ui.offerNews();
    await tester.pump(const Duration(seconds: 3));
    expect(ui.activeSheet, BreezeSheetType.whatsNew);
    expect(ui.toast, isNull);
    ui.offerGlassHint();
    ui.closeSheet();
    await tester.pump(const Duration(seconds: 20));
    expect(ui.toast, isNull, reason: 'No music yet');
    // Not over the big player, but as soon as it is closed.
    ui
      ..openBigPlayer()
      ..offerGlassHint();
    expect(ui.toast, isNull);
    ui
      ..closeBigPlayer()
      ..offerGlassHint();
    await tester.pump(const Duration(seconds: 1));
    expect(ui.toast, contains('less clear'), reason: 'Right away');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('toast-action')));
    await settle(tester);
    expect(ui.route, BreezeRoute.settings);
    expect(
      find.byKey(const ValueKey('settings-glass-transparency')),
      findsOneWidget,
    );

    final again = _controller()..applySettings(ui.settingsJson);
    await show(tester, again);
    again
      ..offerNews()
      ..offerGlassHint();
    await tester.pump(const Duration(seconds: 6));
    expect(again.toast, isNull);
    // The old default moves along, a chosen value stays.
    again.applySettings({'glassTransparency': 0.45});
    expect(again.glassTransparency, 1.0);
    again.applySettings({'glassTransparency': 0.45, 'glassHint': true});
    expect(again.glassTransparency, 0.45);
    await close(tester);
  });

  for (final (way, by) in const [
    ('up', Offset(0, -60)),
    ('left', Offset(-200, 0)),
    ('right', Offset(200, 0)),
  ]) {
    testWidgets('the glass hint can be pushed away: $way', (tester) async {
      final ui = _controller();
      await show(tester, ui);
      ui.offerGlassHint();
      await settle(tester);
      final hint = find.byKey(const ValueKey('breeze-toast'));
      expect(hint, findsOneWidget);
      await tester.drag(hint, by);
      await settle(tester);
      expect(hint, findsNothing);
      expect(ui.toast, isNull);
      // Gone for good, and the next message still shows.
      ui.offerGlassHint();
      expect(ui.toast, isNull);
      ui.showToast('Something else');
      await settle(tester);
      expect(hint, findsOneWidget);
      await close(tester);
    });
  }

  testWidgets('support says it is coming, or opens the page', (tester) async {
    final opened = <String>[];
    final ui = _controller()
      ..supportPage = ''
      ..onOpenLink = (url) async {
        opened.add(url);
        return true;
      };
    supportBreeze(ui);
    expect(ui.toast, 'The Ko-fi page is Coming Soon™. Hold on to that coffee!');
    expect(opened, isEmpty);
    ui.supportPage = 'https://example.org/breeze';
    supportBreeze(ui);
    openWebsite(ui);
    expect(opened, ['https://example.org/breeze', breezeWebsite]);
    await tester.pump(const Duration(seconds: 5));
    // Only a safe address is ever opened.
    expect(
      breezeSupportPage.isEmpty || breezeSupportPage.startsWith('https://'),
      isTrue,
    );
  });

  testWidgets('a television opens it too, and shows a code', (
    tester,
  ) async {
    final ui = _controller()
      ..isTv = true
      ..supportPage = 'https://example.org/breeze';
    await show(tester, ui, size: const Size(960, 540));
    ui.offerNews();
    await tester.pump(const Duration(milliseconds: 700));
    await settle(tester);
    expect(find.byKey(const ValueKey('whats-new')), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The headphones and downloads are not for a television, nor is the player.
    expect(find.text('Ears looking at you, kid'), findsNothing);
    expect(find.text('Where did my buttons go?'), findsNothing);
    // A remote walks down all of it, to the button at the end.
    final end = find.byKey(const ValueKey('tv-whats-new-close'));
    bool there() => tester
        .getRect(end)
        .contains(FocusManager.instance.primaryFocus!.rect.center);
    // It opens at the top, with its title in sight.
    expect(there(), isFalse);
    final title = tester.getRect(find.text('Happy Breeze!'));
    expect(title.top, greaterThan(tester.getRect(find.text("What's new").last).bottom));
    for (var i = 0; i < 9 && !there(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
    }
    expect(there(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(ui.activeSheet, isNull);
    supportBreeze(ui);
    await settle(tester);
    expect(find.byType(BreezeQrCode), findsOneWidget);
    openWebsite(ui);
    await settle(tester);
    expect(find.text('Scan with your phone to open the website.'), findsOneWidget);
    expect(find.byType(BreezeQrCode), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('all of it is there in Portuguese', (tester) async {
    final texts = [
      'About',
      "What's new",
      'Happy Breeze!',
      '{name} · Coming Soon™',
      'The greatest hits',
      'Where did my buttons go?',
      'No pressure, no treble',
      'Support Breeze',
      'Breeze website',
      'Scan with your phone to open the website.',
      'Breeze is free. A coffee on Ko-fi keeps it blowing.',
      'The Ko-fi page is Coming Soon™. Hold on to that coffee!',
      'Scan with your phone to support Breeze.',
      for (final it in breezeHighlights) ...[it.title, it.text, ?it.tv],
      for (final (_, text) in breezePlayerMoves) text,
    ];
    setLanguage('pt-BR');
    for (final text in texts) {
      expect(t(text), isNot(text), reason: text);
    }
    // Nothing on the page itself is left in English, on any shape of screen.
    for (final (size, tv) in [
      (const Size(360, 720), false),
      (const Size(1280, 800), false),
      (const Size(960, 540), true),
    ]) {
      final ui = _controller()..isTv = tv;
      ui.applySettings({'language': 'pt-BR'});
      await show(tester, ui, size: size);
      ui.openNews();
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$size');
      final shown = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('whats-new')),
              matching: find.byType(Text),
            ),
          )
          .map((w) => w.data)
          .toSet();
      expect(shown, contains('Feliz Brisa!'));
      const names = {'Android', 'Android TV', 'iPhone', 'Windows', 'Linux'};
      expect(shown.difference(names).where((s) => texts.contains(s)), isEmpty);
      await close(tester);
    }
  });
}
