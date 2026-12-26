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
}
