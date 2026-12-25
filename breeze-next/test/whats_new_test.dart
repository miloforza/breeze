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

  final pill = find.descendant(
    of: find.byKey(const ValueKey('breeze-toast')),
    matching: find.text('New Breeze, who dis?'),
  );

  testWidgets('it is told once, and goes away by itself', (tester) async {
    final ui = _controller();
    await show(tester, ui);
    ui.offerNews();
    await tester.pump(const Duration(seconds: 1));
    expect(pill, findsNothing);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(pill, findsOneWidget);
    expect(ui.activeSheet, isNull, reason: 'nothing opens by itself');
    await tester.pump(const Duration(seconds: 9));
    expect(pill, findsNothing);

    // The next start knows.
    final again = _controller()..applySettings(ui.settingsJson);
    await show(tester, again);
    again.offerNews();
    await tester.pump(const Duration(seconds: 5));
    expect(pill, findsNothing);
    await close(tester);
  });

  testWidgets('it waits for the opening and for an open sheet', (tester) async {
    final ui = _controller()..setOpeningAnimation('wave');
    ui
      ..playOpening()
      ..offerNews();
    await tester.pump(const Duration(seconds: 10));
    expect(ui.toast, isNull);
    expect(ui.settingsJson['news'], 0, reason: 'not told yet');
    ui
      ..openSheet(BreezeSheetType.timer)
      ..openingDone();
    await tester.pump(const Duration(seconds: 5));
    expect(ui.toast, isNull);
    ui.closeSheet();
    await tester.pump(const Duration(seconds: 3));
    expect(ui.toast, 'New Breeze, who dis?');
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the pill opens it, and so does About', (tester) async {
    final ui = _controller();
    await show(tester, ui);
    ui.offerNews();
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.tap(find.byKey(const ValueKey('toast-action')));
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
    expect(opened, ['https://example.org/breeze']);
    await tester.pump(const Duration(seconds: 5));
    // Only a safe address is ever opened.
    expect(
      breezeSupportPage.isEmpty || breezeSupportPage.startsWith('https://'),
      isTrue,
    );
  });

  testWidgets('a television points to Settings and shows a code', (
    tester,
  ) async {
    final ui = _controller()
      ..isTv = true
      ..supportPage = 'https://example.org/breeze';
    await show(tester, ui, size: const Size(960, 540));
    ui.offerNews();
    await tester.pump(const Duration(milliseconds: 2100));
    expect(find.text("New Breeze, who dis? See what's new in Settings → About"), findsOneWidget);
    expect(ui.toastAction, isNull);
    ui.openNews();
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
    await close(tester);
  });

  testWidgets('all of it is there in Portuguese', (tester) async {
    final texts = [
      'About',
      "What's new",
      "New Breeze, who dis? See what's new in Settings → About",
      'Happy Breeze!',
      'New Breeze, who dis?',
      '{name} · Coming Soon™',
      'The greatest hits',
      'Where did my buttons go?',
      'No pressure, no treble',
      'Support Breeze',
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
