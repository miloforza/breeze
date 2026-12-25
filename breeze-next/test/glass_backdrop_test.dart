import 'package:breeze_next/ui/theme/glass_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('glass looks again only when what is behind it changes', (
    tester,
  ) async {
    final backdrop = GlassBackdrop();
    final behind = ValueNotifier(Colors.red);
    final elsewhere = ValueNotifier(Colors.red);
    addTearDown(behind.dispose);
    addTearDown(elsewhere.dispose);
    Widget colour(ValueNotifier<Color> of) => ValueListenableBuilder(
      valueListenable: of,
      builder: (_, value, _) => ColoredBox(color: value),
    );
    var looks = 0;
    Rect? glass;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            SizedBox(
              height: 40,
              child: RepaintBoundary(child: colour(elsewhere)),
            ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GlassSource(backdrop: backdrop, child: colour(behind)),
                  Center(
                    child: GlassPane(
                      backdrop: backdrop,
                      borderRadius: BorderRadius.circular(8),
                      reach: 10,
                      look: 0,
                      paint: (canvas, image, at) {
                        looks++;
                        glass = at;
                        canvas.drawImage(image, Offset.zero, Paint());
                      },
                      child: const SizedBox(width: 100, height: 50),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    expect(looks, 1);
    final dpr = tester.view.devicePixelRatio;
    expect(glass!.size, const Size(100, 50) * dpr);
    expect(glass!.left, closeTo(10 * dpr, dpr));

    elsewhere.value = Colors.blue;
    await tester.pump();
    expect(looks, 1);

    behind.value = Colors.blue;
    await tester.pump();
    expect(looks, 2);
    await tester.pump();
    expect(looks, 2);
  });
}
