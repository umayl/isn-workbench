import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/main.dart';

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!ready() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  });
  expect(ready(), isTrue);
}

void main() {
  testWidgets(
    'a held scrub retains the completed reading without status text',
    (tester) async {
      final library = Platform.isWindows
          ? 'isn_bridge.dll'
          : Platform.isMacOS
          ? 'libisn_bridge.dylib'
          : 'libisn_bridge.so';
      final module = Directory.current.uri
          .resolve('../packages/isn_core/build/$library')
          .toFilePath();
      expect(
        File(module).existsSync(),
        isTrue,
        reason: 'Build the native bridge first.',
      );

      final slider = find.byType(Slider);
      final height = find.textContaining(RegExp(r'^height  '));
      final x = find.textContaining(RegExp(r'^x  '));
      final y = find.textContaining(RegExp(r'^y  '));

      await tester.runAsync(
        () => tester.pumpWidget(WorkbenchApp(module: module)),
      );
      await _pumpUntil(tester, () => height.evaluate().isNotEmpty);
      final previous = [
        height,
        x,
        y,
      ].map((f) => tester.widget<Text>(f).data!).toList();
      final track = tester.getRect(slider);
      final drag = await tester.startGesture(
        Offset(track.left + 24, track.center.dy),
      );
      await drag.moveTo(Offset(track.center.dx, track.center.dy));
      await tester.pump();

      final moving = tester.widget<Slider>(slider);
      expect(moving.value, greaterThan(0));
      expect(moving.semanticFormatterCallback!(moving.value), '0.00 s');
      expect(tester.getRect(slider), track);
      expect(find.textContaining('Reading'), findsNothing);
      for (final value in previous) {
        expect(find.text(value), findsOneWidget);
      }

      await drag.up();
      await _pumpUntil(
        tester,
        () => find.text(previous.first).evaluate().isEmpty,
      );
      final settled = tester.widget<Slider>(slider);
      expect(
        settled.semanticFormatterCallback!(settled.value),
        isNot('0.00 s'),
      );
      expect(find.textContaining('Reading'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
