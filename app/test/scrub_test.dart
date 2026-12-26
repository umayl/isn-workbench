import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/canvas/orbit_instrument.dart';
import 'package:isn_workbench/main.dart';
import 'package:isn_workbench/shell/coordinate_display.dart';
import 'package:isn_workbench/study.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/trail_store.dart';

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

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready, {
  Duration tick = Duration.zero,
}) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!ready() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(tick);
    }
  });
  expect(
    ready(),
    isTrue,
    reason: find
        .byType(Text)
        .evaluate()
        .take(12)
        .map((item) {
          final text = item.widget as Text;
          return text.data ?? text.textSpan?.toPlainText();
        })
        .join(' | '),
  );
}

void main() {
  testWidgets('source pane paints core semantics for the current draft', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(
      () => tester.pumpWidget(
        WorkbenchApp(
          module: _nativeModule(),
          trail: PersistentTrailStore(MemoryTrailStorage()),
        ),
      ),
    );
    await _pumpUntil(tester, () => find.byType(Slider).evaluate().isNotEmpty);
    final fieldFinder = find.byType(TextField).first;
    final field = tester.widget<TextField>(fieldFinder);
    final controller = field.controller!;
    bool declarationPainted(String name) {
      final span = controller.buildTextSpan(
        context: tester.element(fieldFinder),
        style: field.style,
        withComposing: false,
      );
      return span.children!.any(
        (child) =>
            child is TextSpan &&
            child.toPlainText() == name &&
            child.style?.fontVariations?.any(
                  (variation) =>
                      variation.axis == 'wght' && variation.value == 700,
                ) ==
                true,
      );
    }

    await _pumpUntil(
      tester,
      () => declarationPainted('height'),
      tick: const Duration(milliseconds: 20),
    );
    final changed = controller.text.replaceFirst('height', 'altitude');
    await tester.enterText(fieldFinder, changed);
    expect(controller.text, changed);
    expect(declarationPainted('altitude'), isFalse);
    await tester.pump(const Duration(milliseconds: 121));
    await _pumpUntil(
      tester,
      () => declarationPainted('altitude'),
      tick: const Duration(milliseconds: 20),
    );
    expect(controller.text, changed);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('Settings shortcuts work before and after focusing source', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(
      () => tester.pumpWidget(
        WorkbenchApp(
          module: _nativeModule(),
          trail: PersistentTrailStore(MemoryTrailStorage()),
        ),
      ),
    );
    await _pumpUntil(tester, () => find.byType(Slider).evaluate().isNotEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.search')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.search')), findsNothing);
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.search')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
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
      tester.view.physicalSize = const Size(1920, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final slider = find.byType(Slider);
      final completed = find.byWidgetPredicate(
        (widget) => widget is CoordinateDisplay && widget.value == '2.25',
      );

      await tester.runAsync(
        () => tester.pumpWidget(
          WorkbenchApp(
            module: _nativeModule(),
            trail: PersistentTrailStore(MemoryTrailStorage()),
          ),
        ),
      );
      await _pumpUntil(tester, () => slider.evaluate().isNotEmpty);
      final canvasRect = tester.getRect(find.byType(OrbitInstrument));
      expect(canvasRect.left, closeTo(33.6, 0.01));
      expect(canvasRect.right, closeTo(1339.68, 0.01));
      expect(canvasRect.top, closeTo(158.4, 0.01));
      expect(canvasRect.bottom, closeTo(1114, 0.01));
      expect(completed, findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.controller!.text, fallingBallSource);
      expect(fallingBallSource, contains('g·position²/2'));
      expect(find.text('height  0.30625', findRichText: true), findsOneWidget);
      final semantics = tester.ensureSemantics();
      final viewButton = find.ancestor(
        of: find.text('Orbit'),
        matching: find.byType(TextButton),
      );
      expect(tester.getSemantics(viewButton).label, 'View: Orbit');
      semantics.dispose();
      await tester.tap(viewButton);
      await tester.pumpAndSettle();
      expect(find.text('Draw this differently'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final track = tester.getRect(slider);
      final drag = await tester.startGesture(
        Offset(track.left + track.width * 0.75, track.center.dy),
      );
      await drag.moveTo(Offset(track.center.dx, track.center.dy));
      await tester.pump();

      final moving = tester.widget<Slider>(slider);
      expect(moving.value, lessThan(225));
      expect(moving.semanticFormatterCallback!(moving.value), '2.25 s');
      expect(tester.getRect(slider), track);
      expect(find.textContaining('Reading'), findsNothing);
      expect(completed, findsOneWidget);
      expect(find.text('height  0.30625', findRichText: true), findsOneWidget);

      await drag.up();
      await _pumpUntil(tester, () => completed.evaluate().isEmpty);
      final settled = tester.widget<Slider>(slider);
      expect(
        settled.semanticFormatterCallback!(settled.value),
        isNot('2.25 s'),
      );
      expect(find.textContaining('Reading'), findsNothing);
      settled.focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await _pumpUntil(tester, () => tester.widget<Slider>(slider).value == 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await _pumpUntil(tester, () => tester.widget<Slider>(slider).value == 30);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'narrow enlarged text keeps source and scrub controls reachable',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.binding.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(
        tester.binding.platformDispatcher.clearTextScaleFactorTestValue,
      );
      await tester.runAsync(
        () => tester.pumpWidget(
          WorkbenchApp(
            module: _nativeModule(),
            trail: PersistentTrailStore(MemoryTrailStorage()),
          ),
        ),
      );
      await _pumpUntil(tester, () => find.byType(Slider).evaluate().isNotEmpty);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Falling ball ▾'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ISN source'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
