import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/canvas/orbit_instrument.dart';
import 'package:isn_workbench/canvas/orbit_reading_button.dart';
import 'package:isn_workbench/contracts/workbench.dart' show ScrubPhase;
import 'package:isn_workbench/main.dart';
import 'package:isn_workbench/shell/coordinate_display.dart';
import 'package:isn_workbench/shell/source_workspace.dart';
import 'package:isn_workbench/study.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/trail_store.dart';
import 'package:isn_workbench/trail/trail_view.dart';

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
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!ready() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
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
  testWidgets('compact header aligns chrome and keeps view action reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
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
    await _pumpUntil(
      tester,
      () => find.byType(OrbitInstrument).evaluate().isNotEmpty,
    );

    final study = find.text('Falling ball ▾');
    final axis = find.text('time, t, in seconds', findRichText: true);
    final viewLabel = find.text('View:');
    final viewButton = find.ancestor(
      of: viewLabel,
      matching: find.byType(TextButton),
    );
    expect(
      tester.getRect(study).left - tester.getRect(axis).left,
      closeTo(4, 0.1),
    );
    expect(
      tester.getRect(viewLabel).left - tester.getRect(axis).right,
      closeTo(8, 0.1),
    );
    expect(tester.getSize(viewButton).height, greaterThanOrEqualTo(48));
    await tester.tap(viewButton);
    await tester.pumpAndSettle();
    expect(find.text('Draw this differently'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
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
    await _pumpUntil(
      tester,
      () => find.byType(OrbitInstrument).evaluate().isNotEmpty,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.search')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings.search')), findsNothing);
    expect(
      tester.widget<SourceWorkspace>(find.byType(SourceWorkspace)).unwrapped,
      isTrue,
    );
    final source = find.byType(TextField).first;
    await tester.tapAt(tester.getTopLeft(source) + const Offset(20, 20));
    await tester.pump();
    expect(tester.widget<TextField>(source).focusNode!.hasFocus, isTrue);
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
      final canvas = find.byType(OrbitInstrument);
      Finder coordinate(String value) => find.byWidgetPredicate(
        (widget) => widget is CoordinateDisplay && widget.value == value,
      );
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
      await _pumpUntil(tester, () => completed.evaluate().isNotEmpty);
      final canvasRect = tester.getRect(canvas);
      expect(canvasRect.left, closeTo(33.6, 0.01));
      expect(canvasRect.right, closeTo(1339.68, 0.01));
      expect(canvasRect.top, closeTo(158.4, 0.01));
      expect(canvasRect.bottom, closeTo(1100, 0.01));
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
      tester.widget<OrbitInstrument>(canvas).onScrub!(1.5, ScrubPhase.start);
      tester.widget<OrbitInstrument>(canvas).onScrub!(1.5, ScrubPhase.move);
      await tester.pump();
      final trail = tester.widget<TrailView>(find.byType(TrailView));
      expect(trail.scrubPreview, (from: '2.25', to: '1.5'));
      expect(trail.state.trail.nodes, hasLength(1));
      expect(tester.widget<OrbitInstrument>(canvas).coordinateLabel, '2.25 s');
      expect(find.textContaining('Reading'), findsNothing);
      expect(completed, findsOneWidget);
      expect(find.text('height  0.30625', findRichText: true), findsOneWidget);

      tester.widget<OrbitInstrument>(canvas).onScrub!(1.5, ScrubPhase.end);
      await tester.pump();
      expect(
        tester.widget<TrailView>(find.byType(TrailView)).scrubPreview,
        isNull,
      );
      await _pumpUntil(tester, () => coordinate('1.5').evaluate().isNotEmpty);
      expect(
        tester.widget<OrbitInstrument>(canvas).coordinateLabel,
        isNot('2.25 s'),
      );
      expect(find.textContaining('Reading'), findsNothing);
      tester.widget<OrbitInstrument>(canvas).focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await _pumpUntil(tester, () => coordinate('0').evaluate().isNotEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await _pumpUntil(tester, () => coordinate('0.3').evaluate().isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'short workbench retains a usable canvas, reading and source access',
    (tester) async {
      tester.view.physicalSize = const Size(680, 438);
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
      await _pumpUntil(
        tester,
        () => find
            .text('height  0.30625', findRichText: true)
            .evaluate()
            .isNotEmpty,
      );
      final canvas = tester.getRect(find.byType(OrbitInstrument));
      final coordinate = tester.getRect(find.byType(CoordinateDisplay));
      expect(canvas.height, greaterThan(150));
      expect(canvas.width, greaterThan(300));
      expect(coordinate.right, lessThanOrEqualTo(canvas.left));
      expect(find.byType(Slider), findsNothing);
      expect(
        find.textContaining('Opened study', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.text('Falling ball ▾'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ISN source'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('short narrow workbench keeps the real reading reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(453, 292);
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
    await _pumpUntil(
      tester,
      () => find
          .text('height  0.30625', findRichText: true)
          .evaluate()
          .isNotEmpty,
    );
    final canvas = tester.getRect(find.byType(OrbitInstrument));
    expect(canvas.height, greaterThan(70));
    expect(
      tester.getRect(find.byType(CoordinateDisplay)).right,
      lessThanOrEqualTo(canvas.left),
    );
    expect(
      tester.getRect(find.byType(OrbitReadingButton)).right,
      lessThanOrEqualTo(canvas.left),
    );
    final readingScroll = find
        .ancestor(
          of: find.byType(OrbitReadingButton),
          matching: find.byType(SingleChildScrollView),
        )
        .first;
    await tester.ensureVisible(find.byType(OrbitReadingButton));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(OrbitReadingButton)).bottom,
      lessThanOrEqualTo(tester.getRect(readingScroll).bottom),
    );
    expect(find.byType(Slider), findsNothing);
    expect(
      find.text('height  0.30625', findRichText: true).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.text('height  0.30625', findRichText: true));
    await _pumpUntil(
      tester,
      () => find.textContaining('Inspected height').evaluate().isNotEmpty,
    );
    tester.widget<OrbitInstrument>(find.byType(OrbitInstrument)).onScrub!(
      1.7,
      ScrubPhase.start,
    );
    tester.widget<OrbitInstrument>(find.byType(OrbitInstrument)).onScrub!(
      1.7,
      ScrubPhase.end,
    );
    await _pumpUntil(
      tester,
      () => find.text('seen  no value').evaluate().isNotEmpty,
    );
    final beforeGap = tester
        .widget<TrailView>(find.byType(TrailView))
        .state
        .trail
        .nodes
        .length;
    await tester.tap(find.text('seen  no value'));
    await _pumpUntil(
      tester,
      () => find.text('seen · no value · 1.7').evaluate().isNotEmpty,
    );
    expect(find.text('seen · no value · 1.7'), findsOneWidget);
    await _pumpUntil(
      tester,
      () =>
          tester
              .widget<TrailView>(find.byType(TrailView))
              .state
              .trail
              .nodes
              .length ==
          beforeGap + 1,
    );
    tester.view.physicalSize = const Size(453, 248);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(CoordinateDisplay));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(CoordinateDisplay)).height,
      greaterThan(20),
    );
    tester.view.physicalSize = const Size(320, 180);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      await _pumpUntil(
        tester,
        () => find.byType(OrbitInstrument).evaluate().isNotEmpty,
      );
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

  testWidgets('short enlarged layout retains canvas and reading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(453, 292);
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
    await _pumpUntil(
      tester,
      () => find.byType(OrbitReadingButton).evaluate().isNotEmpty,
    );
    expect(
      tester.getSize(find.byType(OrbitInstrument)).height,
      greaterThan(48),
    );
    await tester.ensureVisible(find.byType(OrbitReadingButton));
    await tester.pumpAndSettle();
    expect(
      find.text('height  0.30625', findRichText: true).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
