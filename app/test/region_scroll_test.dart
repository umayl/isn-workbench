import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/region_scroll.dart';

void main() {
  for (final reduceMotion in [false, true]) {
    testWidgets('notation wheel: reduced motion $reduceMotion', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduceMotion),
            child: const Center(
              child: SizedBox(
                width: 240,
                height: 120,
                child: RegionScroll(child: SizedBox(height: 400)),
              ),
            ),
          ),
        ),
      );
      final scroller = find.byType(Scrollable);
      final position = tester.state<ScrollableState>(scroller).position;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(scroller),
          scrollDelta: const Offset(0, 100),
        ),
      );
      if (reduceMotion) {
        expect(position.pixels, 100);
      } else {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 25));
        expect(position.pixels, allOf(greaterThan(0), lessThan(100)));
      }
      await tester.pumpAndSettle();
      expect(position.pixels, 100);
    });
  }
}
