import 'package:breeze_next/breeze_next.dart';
import 'package:breeze_next/ui/components/genre_card.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide Page;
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
  testWidgets('a held card can be hidden and brought back', (tester) async {
    tester.view
      ..physicalSize = const Size(412, 892)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ui = _controller()..setRoute(BreezeRoute.search);
    await tester.pumpWidget(BreezeApp(controller: ui, loadNetworkImage: false));
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    final card = find.byKey(const ValueKey('search-anime'));
    await tester.longPress(card);
    await settle();
    await tester.tap(find.byKey(const ValueKey('card-menu-hide')));
    await settle();
    expect(card, findsNothing);
    expect(ui.hiddenCards, {'anime'});
    final back = find.byKey(const ValueKey('search-show-hidden-cards'));
    final page = find.byKey(const ValueKey('search-scroll'));
    expect(back, findsNothing);
    // Up to the end of the page, then further.
    for (var i = 0; i < 6 && back.evaluate().isEmpty; i++) {
      await tester.drag(page, const Offset(0, -500));
      await settle();
    }
    await tester.tap(back);
    await settle();
    expect(ui.hiddenCards, isEmpty);
    expect(find.byType(GenreTile), findsWidgets);
    ui.setCardHidden('anime', true);
    ui.clearData(interests: true);
    await settle();
    expect(ui.hiddenCards, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
