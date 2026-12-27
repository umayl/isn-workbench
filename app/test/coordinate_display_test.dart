import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/shell/coordinate_display.dart';

void main() {
  testWidgets('fraction is lowered and the coordinate is announced once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CoordinateDisplay(
            value: '2.25',
            unit: ' seconds',
            style: TextStyle(fontSize: 210),
          ),
        ),
      ),
    );
    expect(
      tester.getBottomLeft(find.text('.25')).dy,
      greaterThan(tester.getBottomLeft(find.text('2')).dy),
    );
    expect(find.bySemanticsLabel('Coordinate 2.25 seconds'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('long coordinates fit without dropping digits at large text', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SizedBox(
              width: 180,
              child: CoordinateDisplay(
                value: '-123456789.123456789',
                unit: '',
                style: TextStyle(fontSize: 100),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('-123456789'), findsOneWidget);
    expect(find.text('.123456789'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Coordinate -123456789.123456789'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('motion follows real values and reverses without stale text', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    Widget display(String value) => MaterialApp(
      home: CoordinateDisplay(
        value: value,
        unit: ' seconds',
        style: const TextStyle(fontSize: 100),
      ),
    );
    double offset() => tester
        .widget<Transform>(find.byKey(const ValueKey('coordinate-motion')))
        .transform
        .storage[13];

    await tester.pumpWidget(display('1.0'));
    await tester.pumpWidget(display('1.1'));
    await tester.pump(const Duration(milliseconds: 60));
    final rising = offset();
    expect(rising, lessThan(0));
    expect(find.text('.1'), findsOneWidget);
    expect(find.text('.0'), findsNothing);
    expect(find.bySemanticsLabel('Coordinate 1.1 seconds'), findsOneWidget);

    await tester.pumpWidget(display('1.0'));
    await tester.pump(const Duration(milliseconds: 60));
    expect(offset(), greaterThan(rising));
    expect(find.bySemanticsLabel('Coordinate 1.0 seconds'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 110));
    await tester.pump(const Duration(milliseconds: 180));
    expect(offset(), closeTo(0, 0.001));
    semantics.dispose();
  });

  testWidgets(
    'reduced motion presents the current value without displacement',
    (tester) async {
      Widget display(String value) => MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: CoordinateDisplay(
            value: value,
            unit: '',
            style: const TextStyle(fontSize: 100),
          ),
        ),
      );
      await tester.pumpWidget(display('2.25'));
      await tester.pumpWidget(display('1.7'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('1'), findsOneWidget);
      expect(find.text('.7'), findsOneWidget);
      expect(
        tester
            .widget<Transform>(find.byKey(const ValueKey('coordinate-motion')))
            .transform
            .storage[13],
        0,
      );
    },
  );
}
