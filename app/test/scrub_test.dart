import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/main.dart';
import 'package:isn_workbench/study.dart';
import 'package:isn_workbench/study/reading_notation.dart';

String _nativeModule() {
  final library = Platform.isWindows
      ? 'isn_bridge.dll'
      : Platform.isMacOS
      ? 'libisn_bridge.dylib'
      : 'libisn_bridge.so';
  final path = Directory.current.uri
      .resolve('../packages/isn_core/build/$library')
      .toFilePath();
  expect(
    File(path).existsSync(),
    isTrue,
    reason: 'Build the native bridge first.',
  );
  return path;
}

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
  test(
    'generated expression adapts the core’s display to ISN notation',
    () async {
      final core = await IsnCore.open(module: _nativeModule());
      addTearDown(core.close);
      final response = await core.respond(
        studyRequest('', '1/3·a^2·b - y + 1/7', 0),
      );
      final json =
          jsonDecode((response as Responded).json) as Map<String, dynamic>;
      final display = json['reading']['value']['display'] as String;
      expect(readingNotation(display), '1/3·a^2·b − y + 1/7');
      expect(readingNotation('2ₜ + g·t²/2'), '2ₜ + g·t²/2');
    },
  );

  testWidgets(
    'a held scrub retains the completed reading without status text',
    (tester) async {
      final slider = find.byType(Slider);
      final height = find.textContaining(RegExp(r'^height  '));
      final x = find.textContaining(RegExp(r'^x  '));
      final y = find.textContaining(RegExp(r'^y  '));

      await tester.runAsync(
        () => tester.pumpWidget(WorkbenchApp(module: _nativeModule())),
      );
      await _pumpUntil(tester, () => height.evaluate().isNotEmpty);
      final source = await tester.runAsync(
        () => rootBundle.loadString(studyAsset),
      );
      expect(source, matches(RegExp(r'^turn: 2·π/5\r?$', multiLine: true)));
      expect(find.text(source!), findsOneWidget);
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
