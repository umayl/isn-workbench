import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/shell/workbench_controller.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/trail_store.dart';
import 'package:isn_workbench/trail/trail_view.dart';

import 'fakes.dart';

const _study = 'view';

Future<WorkbenchController> _open() => WorkbenchController.open(
  initial: initialContext(_study),
  engine: FakeStudyEngine(),
  trail: PersistentTrailStore(MemoryTrailStorage()),
  editPause: Duration.zero,
);

/// The trail bound to a live session, as the shell would host it.
class _Host extends StatelessWidget {
  const _Host(this.session, this.actions, {this.reduceMotion});

  final WorkbenchSession session;
  final List<WorkbenchAction> actions;
  final bool? reduceMotion;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: StreamBuilder(
          stream: session.changes,
          initialData: session.state,
          builder: (context, snapshot) => TrailView(
            state: snapshot.data!,
            reduceMotion: reduceMotion,
            onAction: actions.add,
          ),
        ),
      ),
    ),
  );
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

void main() {
  testWidgets('a single real stop has no boxed button or invented steps', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.pumpWidget(_Host(session, []));
    await tester.pump();
    final current = find.bySemanticsLabel(
      'Step 1, Start: Opened study, current step',
    );
    expect(current, findsOneWidget);
    expect(
      find.descendant(of: current, matching: find.byType(DecoratedBox)),
      findsNothing,
    );
    expect(find.bySemanticsLabel(RegExp(r'^Step 2,')), findsNothing);
    expect(session.state.trail.nodes, hasLength(1));
  });

  testWidgets('node markers are centered on the connecting line', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.pumpWidget(_Host(session, []));
    await tester.pumpAndSettle();
    final stop = find.bySemanticsLabel(
      'Step 1, Start: Opened study, earlier step',
    );
    final marker = find.descendant(
      of: stop,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter.runtimeType.toString() == '_TrailMarker',
      ),
    );
    final connector = find
        .byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter.runtimeType.toString() == '_LinePainter',
        )
        .first;
    final painter = tester.widget<CustomPaint>(connector).painter as dynamic;
    final lineY = tester.getTopLeft(connector).dy + (painter.y as double);
    final center = tester.getCenter(marker);
    final ordinal = tester.getRect(find.text('01'));
    expect(center.dy, closeTo(lineY, 0.01));
    expect(ordinal.right, closeTo(center.dx - 4, 0.1));
    expect(ordinal.bottom, closeTo(center.dy - 14, 0.2));
  });

  testWidgets('hover detail tracks the pointer and stays within the viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    for (final height in [12, 14, 16]) {
      await tester.runAsync(
        () => session.dispatch(EditSource(heightModel(height))),
      );
    }
    await tester.pumpWidget(_Host(session, [], reduceMotion: true));
    await tester.pumpAndSettle();
    final stop = find.bySemanticsLabel(
      'Step 3, Model edit: Edited source, earlier step',
    );
    final bounds = tester.getRect(stop);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final first = Offset(bounds.left + 12, bounds.center.dy);
    await mouse.addPointer(location: first);
    await tester.pump();
    final card = find
        .ancestor(
          of: find.textContaining('revision 3'),
          matching: find.byType(FadeTransition),
        )
        .first;
    expect(tester.getCenter(card).dx, closeTo(first.dx, 0.1));
    final second = Offset(bounds.right - 12, bounds.center.dy);
    await mouse.moveTo(second);
    await tester.pump();
    expect(tester.getCenter(card).dx, closeTo(second.dx, 0.1));
    expect(tester.getRect(card).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(card).right, lessThanOrEqualTo(800));
    await mouse.removePointer();

    tester.view.physicalSize = const Size(300, 600);
    await tester.pumpAndSettle();
    final firstStop = find.bySemanticsLabel(
      'Step 1, Start: Opened study, earlier step',
    );
    await tester.ensureVisible(firstStop);
    await tester.pumpAndSettle();
    final narrowMouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await narrowMouse.addPointer(location: tester.getCenter(firstStop));
    await tester.pump();
    final narrowCard = find
        .ancestor(
          of: find.textContaining('Start · revision 1'),
          matching: find.byType(FadeTransition),
        )
        .first;
    expect(tester.getRect(narrowCard).left, greaterThanOrEqualTo(0));
    expect(tester.getRect(narrowCard).right, lessThanOrEqualTo(300));
    await narrowMouse.removePointer();
  });

  testWidgets('a scrub preview is provisional and disappears without a step', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    final actions = <WorkbenchAction>[];
    Widget show(({String from, String to})? preview) => MaterialApp(
      home: Scaffold(
        body: TrailView(
          state: session.state,
          onAction: actions.add,
          scrubPreview: preview,
        ),
      ),
    );
    await tester.pumpWidget(show((from: '2.25', to: '1.7')));
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        'Scrubbing from 2.25 to 1.7, provisional, not a trail step',
      ),
      findsOneWidget,
    );
    expect(session.state.trail.nodes, hasLength(1));
    expect(actions, isEmpty);
    await tester.pumpWidget(show(null));
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        'Scrubbing from 2.25 to 1.7, provisional, not a trail step',
      ),
      findsNothing,
    );
    expect(session.state.trail.nodes, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
  });

  for (final reduced in [false, true]) {
    testWidgets('scrub trace responds to movement, reduced=$reduced', (
      tester,
    ) async {
      final session = (await tester.runAsync(_open))!;
      addTearDown(() => tester.runAsync(session.close));
      Widget show(({String from, String to})? preview) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: TrailView(
              state: session.state,
              onAction: (_) {},
              scrubPreview: preview,
              reduceMotion: reduced,
            ),
          ),
        ),
      );
      await tester.pumpWidget(show(null));
      await tester.pump();
      await tester.pumpWidget(show((from: '2.25', to: '1.7')));
      await tester.pump();
      final trace = find
          .ancestor(
            of: find.text('scrubbing 2.25 → 1.7'),
            matching: find.byType(SizeTransition),
          )
          .first;
      await tester.pump(const Duration(milliseconds: 60));
      final underway = tester.getSize(trace).width;
      await tester.pump(const Duration(milliseconds: 180));
      final complete = tester.getSize(trace).width;
      expect(complete, greaterThan(0));
      if (reduced) {
        expect(underway, closeTo(complete, 0.01));
      } else {
        expect(underway, greaterThan(0));
        expect(underway, lessThan(complete));
      }

      await tester.pumpWidget(show((from: '2.25', to: '1.9')));
      await tester.pump();
      expect(find.text('scrubbing 2.25 → 1.9'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Scrubbing from 2.25 to 1.9, provisional, not a trail step',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(show(null));
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp(r'^Scrubbing from ')), findsNothing);
      expect(session.state.trail.nodes, hasLength(1));
    });
  }

  testWidgets('a provisional scrub is revealed on a long trail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => session.dispatch(InspectReading('Inspected height $i')),
      );
    }
    Widget show(({String from, String to})? preview) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: TrailView(
            state: session.state,
            onAction: (_) {},
            reduceMotion: true,
            scrubPreview: preview,
          ),
        ),
      ),
    );
    await tester.pumpWidget(show(null));
    await tester.pumpWidget(show((from: '2.25', to: '1.7')));
    await tester.pumpAndSettle();
    final provisional = find.textContaining('scrubbing 2.25');
    final bounds = tester.getRect(provisional);
    expect(bounds.right, lessThanOrEqualTo(390));
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(session.state.trail.nodes, hasLength(11));
  });

  for (final brightness in Brightness.values) {
    testWidgets('trail remains reachable at 200% text in ${brightness.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final session = (await tester.runAsync(_open))!;
      addTearDown(() => tester.runAsync(session.close));
      await tester.runAsync(
        () => session.dispatch(EditSource(heightModel(12))),
      );
      final actions = <WorkbenchAction>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: TrailView(state: session.state, onAction: actions.add),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final earlier = find.bySemanticsLabel(
        'Step 1, Start: Opened study, earlier step',
      );
      expect(tester.getSize(earlier).height, greaterThanOrEqualTo(44));
      await tester.ensureVisible(earlier);
      await tester.pumpAndSettle();
      await tester.tap(earlier);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Return here:'), findsOneWidget);
      expect(actions, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a real alternate branch can be previewed by touch', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.runAsync(() => session.dispatch(const ReturnToTrail('1')));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions));
    await tester.pumpAndSettle();
    final alternative = find.bySemanticsLabel(
      'Step 2, Model edit: Edited source, on another branch',
    );
    expect(alternative, findsOneWidget);
    await tester.tap(alternative);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Return here:'), findsOneWidget);
    expect(actions, isEmpty);
    expect(session.state.trail.nodes, hasLength(3));
    expect(session.state.trail.cursor, '3');
    await tester.tap(alternative);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(alternative);
    await tester.pump();
    expect((actions.single as ReturnToTrail).node, '2');
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('a branch tap survives focus changing during the pointer press', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(13))));
    await tester.runAsync(() => session.dispatch(const ReturnToTrail('1')));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    final first = FocusNode();
    addTearDown(first.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Focus(focusNode: first, child: const SizedBox()),
              TrailView(state: session.state, onAction: (_) {}),
            ],
          ),
        ),
      ),
    );
    first.requestFocus();
    await tester.pumpAndSettle();
    final alternative = find.bySemanticsLabel(
      'Step 2, Model edit: Edited source, on another branch',
    );
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: tester.getCenter(alternative));
    await pointer.down(tester.getCenter(alternative));
    first.unfocus();
    await tester.pump();
    await pointer.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.bySemanticsLabel(
        'Step 3, Model edit: Edited source, on another branch',
      ),
      findsOneWidget,
    );
    await pointer.removePointer();
  });

  testWidgets('every actual sibling remains reachable on a wide fork', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    for (final height in [12, 14, 16, 18]) {
      await tester.runAsync(
        () => session.dispatch(EditSource(heightModel(height))),
      );
      if (height != 18) {
        await tester.runAsync(() => session.dispatch(const ReturnToTrail('1')));
      }
    }
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions, reduceMotion: true));
    await tester.pump();
    for (final ordinal in [2, 3, 4]) {
      expect(
        find.bySemanticsLabel(
          'Step $ordinal, Model edit: Edited source, on another branch',
        ),
        findsOneWidget,
      );
    }
    final last = find.bySemanticsLabel(
      'Step 4, Model edit: Edited source, on another branch',
    );
    await tester.ensureVisible(last);
    await tester.pump();
    await tester.tap(last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(actions, isEmpty);
    expect(session.state.trail.nodes, hasLength(5));
    expect(session.state.trail.cursor, '5');
    expect(find.textContaining('Return here:'), findsOneWidget);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'branch reveal ${reduced ? 'respects reduced motion' : 'animates'}',
      (tester) async {
        final session = (await tester.runAsync(_open))!;
        addTearDown(() => tester.runAsync(session.close));
        await tester.runAsync(
          () => session.dispatch(EditSource(heightModel(12))),
        );
        await tester.runAsync(() => session.dispatch(const ReturnToTrail('1')));
        await tester.runAsync(
          () => session.dispatch(EditSource(heightModel(14))),
        );
        await tester.pumpWidget(_Host(session, [], reduceMotion: reduced));
        await tester.pump();
        expect(tester.hasRunningAnimations, !reduced);
        await tester.pumpAndSettle();
      },
    );
  }

  for (final commitReturn in [true, false]) {
    testWidgets(
      commitReturn
          ? 'a pending trail tap cannot steal focus after Return here'
          : 'a pending trail tap cannot steal focus from the editor',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final session = (await tester.runAsync(_open))!;
        addTearDown(() => tester.runAsync(session.close));
        await tester.runAsync(
          () => session.dispatch(EditSource(heightModel(12))),
        );
        final editorFocus = FocusNode();
        addTearDown(editorFocus.dispose);
        final actions = <WorkbenchAction>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  TextField(focusNode: editorFocus),
                  Expanded(
                    child: StreamBuilder(
                      stream: session.changes,
                      initialData: session.state,
                      builder: (context, snapshot) => TrailView(
                        state: snapshot.data!,
                        onAction: actions.add,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        final earlier = find.bySemanticsLabel(
          'Step 1, Start: Opened study, earlier step',
        );
        final earlierCenter = tester.getCenter(earlier);
        await mouse.addPointer(location: earlierCenter);
        await tester.pump();
        await mouse.down(earlierCenter);
        await mouse.up();
        await tester.pump();
        if (commitReturn) {
          final returnButton = tester.getSemantics(
            find.bySemanticsLabel('Return here ⏎'),
          );
          returnButton.owner!.performAction(
            returnButton.id,
            SemanticsAction.tap,
          );
          await tester.pump();
          expect(actions.single, isA<ReturnToTrail>());
        } else {
          expect(actions, isEmpty);
        }
        editorFocus.requestFocus();
        await tester.pump();
        expect(editorFocus.hasFocus, isTrue);
        await tester.pump(const Duration(milliseconds: 400));
        expect(editorFocus.hasFocus, isTrue);
        await tester.tapAt(earlierCenter, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 400));
        expect(editorFocus.hasFocus, isFalse);
        await mouse.removePointer();
        await tester.pumpWidget(const SizedBox.shrink());
        semantics.dispose();
      },
    );
  }

  testWidgets('trail pointer taps still preview and double-tap returns', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions));
    await tester.pump();
    final earlier = find.bySemanticsLabel(
      'Step 1, Start: Opened study, earlier step',
    );
    final point = tester.getCenter(earlier);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: point);
    await tester.pump();
    await mouse.down(point);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 400));
    await mouse.moveTo(const Offset(10, 10));
    await tester.pump();
    expect(find.textContaining('Return here:'), findsOneWidget);
    expect(actions, isEmpty);

    await mouse.moveTo(point);
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(actions.single, isA<ReturnToTrail>());
    expect((actions.single as ReturnToTrail).node, '1');
    await tester.pump(const Duration(milliseconds: 400));
    expect(actions, hasLength(1));
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('physical hover previews and retargets real branch provenance', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.runAsync(() => session.dispatch(const ReturnToTrail('1')));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions));
    await tester.pump();

    final branch = find.bySemanticsLabel(
      'Step 2, Model edit: Edited source, on another branch',
    );
    final current = find.bySemanticsLabel(
      'Step 3, Model edit: Edited source, current step',
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(branch));
    await tester.pump();
    expect(find.textContaining('revision 2'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 55));
    final visible = tester.widget<FadeTransition>(
      find.byWidgetPredicate(
        (widget) => widget is FadeTransition && widget.alwaysIncludeSemantics,
      ),
    );
    expect(visible.opacity.value, greaterThan(0));
    expect(visible.opacity.value, lessThan(1));

    await tester.pump(const Duration(milliseconds: 55));
    await mouse.moveTo(tester.getCenter(current));
    await tester.pump();
    expect(find.textContaining('revision 3'), findsOneWidget);
    expect(actions, isEmpty);
    expect(session.state.trail.cursor, '3');

    final provenance = find.textContaining('revision 3');
    final from = tester.getCenter(current);
    final to = tester.getCenter(provenance);
    for (var step = 1; step <= 8; step++) {
      await mouse.moveTo(Offset.lerp(from, to, step / 8)!);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.textContaining('Current step'), findsOneWidget);
    expect(find.textContaining('revision 3'), findsOneWidget);

    final cardFade = find
        .ancestor(
          of: find.textContaining('revision 3'),
          matching: find.byType(FadeTransition),
        )
        .first;
    final beforeLeave = tester.widget<FadeTransition>(cardFade).opacity.value;
    await mouse.moveTo(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 55));
    final duringLeave = tester.widget<FadeTransition>(cardFade).opacity.value;
    expect(duringLeave, lessThan(beforeLeave));
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.textContaining('revision 3'), findsNothing);
    expect(actions, isEmpty);
    await mouse.removePointer();
  });

  testWidgets('keyboard preview supersedes a stationary pointer', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    await tester.pumpWidget(_Host(session, []));
    await tester.pumpAndSettle();
    final first = find.bySemanticsLabel(
      'Step 1, Start: Opened study, earlier step',
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final point = tester.getCenter(first);
    await mouse.addPointer(location: point);
    await tester.pump();
    await mouse.down(point);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 400));
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.textContaining('revision 2'), findsOneWidget);

    final current = find.bySemanticsLabel(
      'Step 3, Model edit: Edited source, current step',
    );
    await mouse.moveTo(tester.getCenter(current));
    await tester.pump();
    expect(find.textContaining('revision 3'), findsOneWidget);
    await mouse.removePointer();
  });

  for (final (compact, focused, reduced, interrupt) in [
    (false, false, false, 'none'),
    (false, true, false, 'none'),
    (true, false, false, 'none'),
    (true, true, false, 'none'),
    (true, true, true, 'none'),
    (true, true, false, 'keyboard'),
    (true, true, false, 'touch'),
    (true, true, false, 'away'),
    (true, true, false, 'remove'),
    (true, true, false, 'zero-before'),
    (true, true, false, 'zero-after'),
  ]) {
    testWidgets(
      'a slow pointer reaches a branch card, compact=$compact focused=$focused reduced=$reduced interrupt=$interrupt',
      (tester) async {
        if (compact) {
          tester.view.physicalSize = const Size(453, 292);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
        }
        final session = (await tester.runAsync(_open))!;
        addTearDown(() => tester.runAsync(session.close));
        if (compact) {
          for (final height in [10, 12, 14, 16]) {
            await tester.runAsync(
              () => session.dispatch(EditSource(heightModel(height))),
            );
          }
          await tester.runAsync(
            () => session.dispatch(const ReturnToTrail('3')),
          );
          await tester.runAsync(
            () => session.dispatch(EditSource(heightModel(18))),
          );
        } else {
          await tester.runAsync(
            () => session.dispatch(EditSource(heightModel(12))),
          );
          await tester.runAsync(
            () => session.dispatch(const ReturnToTrail('1')),
          );
          await tester.runAsync(
            () => session.dispatch(EditSource(heightModel(14))),
          );
        }
        final actions = <WorkbenchAction>[];
        await tester.pumpWidget(_Host(session, actions, reduceMotion: reduced));
        await tester.pumpAndSettle();
        if (focused) {
          await _key(tester, LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        final branch = find.bySemanticsLabel(
          'Step ${compact ? 4 : 2}, Model edit: Edited source, on another branch',
        );
        await tester.ensureVisible(branch);
        await tester.pumpAndSettle();
        if (compact) {
          final scroller = tester.state<ScrollableState>(
            find.ancestor(of: branch, matching: find.byType(Scrollable)).first,
          );
          final position = scroller.position;
          position.jumpTo(
            (position.pixels - (270 - tester.getCenter(branch).dx)).clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            ),
          );
          await tester.pump();
        }
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        final from = tester.getCenter(branch);
        await mouse.addPointer(location: const Offset(5, 5));
        await mouse.moveTo(from);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));
        final button = find.text('Return here ⏎');
        final to = tester.getCenter(button);
        if (compact) {
          expect((from.dx - to.dx).abs(), greaterThan((from.dy - to.dy).abs()));
        }
        for (var step = 1; step <= 20; step++) {
          await mouse.moveTo(Offset.lerp(from, to, step / 20)!);
          await tester.pump(const Duration(milliseconds: 120));
          if (step == 5 || step == 10 || step == 14) {
            await tester.pump(const Duration(seconds: 1));
            expect(
              find.textContaining('revision ${compact ? 4 : 2}'),
              findsOneWidget,
            );
          }
          if (step == 10 && interrupt != 'none') {
            if (interrupt == 'keyboard') {
              await _key(tester, LogicalKeyboardKey.home);
              expect(find.textContaining('Start · revision 1'), findsOneWidget);
            } else if (interrupt == 'touch') {
              final earlier = find.bySemanticsLabel(
                'Step 3, Model edit: Edited source, earlier step',
              );
              await tester.tap(earlier);
              await tester.pump(const Duration(milliseconds: 400));
              expect(find.textContaining('revision 3'), findsOneWidget);
            } else if (interrupt == 'away') {
              await mouse.moveTo(const Offset(449, 10));
              await tester.pumpAndSettle();
              expect(find.textContaining('Current step'), findsOneWidget);
            } else if (interrupt == 'remove') {
              await mouse.removePointer();
              await tester.pump(const Duration(milliseconds: 500));
              await tester.pumpAndSettle();
              expect(find.textContaining('Current step'), findsOneWidget);
            } else {
              final earlier = find.bySemanticsLabel(
                'Step 3, Model edit: Edited source, earlier step',
              );
              final region = tester.widget<MouseRegion>(
                find
                    .ancestor(of: earlier, matching: find.byType(MouseRegion))
                    .first,
              );
              final current = Offset.lerp(from, to, step / 20)!;
              final next = Offset.lerp(from, to, (step + 1) / 20)!;
              final entry = interrupt == 'zero-before' ? next : current;
              region.onEnter!(PointerEnterEvent(position: entry));
              await tester.pump();
              expect(find.textContaining('revision 4'), findsOneWidget);
              if (interrupt == 'zero-before') {
                await mouse.moveTo(next);
                await tester.pump();
              }
              final exit = interrupt == 'zero-before'
                  ? Offset.lerp(from, to, (step + 2) / 20)!
                  : next;
              region.onExit!(PointerExitEvent(position: exit));
              await tester.pump();
              expect(find.textContaining('revision 4'), findsOneWidget);
              await tester.pump(const Duration(seconds: 1));
              expect(find.textContaining('revision 4'), findsOneWidget);
            }
            expect(actions, isEmpty);
            if (interrupt != 'remove') await mouse.removePointer();
            return;
          }
        }
        expect(
          find.textContaining('revision ${compact ? 4 : 2}'),
          findsOneWidget,
        );
        await mouse.down(to);
        await mouse.up();
        await tester.pump();
        expect((actions.single as ReturnToTrail).node, compact ? '4' : '2');
        await mouse.removePointer();
      },
    );
  }

  testWidgets('reduced motion keeps hover provenance without animation', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions, reduceMotion: true));
    await tester.pump();

    final earlier = find.bySemanticsLabel(
      'Step 1, Start: Opened study, earlier step',
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(earlier));
    await tester.pump();
    expect(find.textContaining('Start · revision 1'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
    expect(actions, isEmpty);
    await mouse.removePointer();
  });

  testWidgets('touch taps preview and double-tap returns', (tester) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions));
    await tester.pump();
    final point = tester.getCenter(
      find.bySemanticsLabel('Step 1, Start: Opened study, earlier step'),
    );
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Return here:'), findsOneWidget);
    expect(actions, isEmpty);
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(point);
    await tester.pump();
    expect((actions.single as ReturnToTrail).node, '1');
    await tester.pump(const Duration(milliseconds: 400));
    expect(actions, hasLength(1));
  });

  testWidgets('a newer trail tap supersedes an older pending tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    await tester.pumpWidget(_Host(session, []));
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.tab);
    final first = find.bySemanticsLabel(
      'Step 1, Start: Opened study, earlier step',
    );
    final second = find.bySemanticsLabel(
      'Step 2, Model edit: Edited source, earlier step',
    );
    await tester.tap(first);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(second);
    await tester.pump(const Duration(milliseconds: 210));
    expect(
      tester.getSemantics(first).flagsCollection.isFocused,
      isNot(Tristate.isTrue),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.getSemantics(second).flagsCollection.isFocused,
      Tristate.isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
  });

  testWidgets('keyboard navigation supersedes a pending trail tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    await tester.pumpWidget(_Host(session, []));
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.tab);
    final first = find.bySemanticsLabel(
      'Step 1, Start: Opened study, earlier step',
    );
    final second = find.bySemanticsLabel(
      'Step 2, Model edit: Edited source, earlier step',
    );
    await tester.tap(first);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(
      tester.getSemantics(second).flagsCollection.isFocused,
      Tristate.isTrue,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.getSemantics(second).flagsCollection.isFocused,
      Tristate.isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
  });

  testWidgets('trail semantic activation previews before explicit return', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions));
    await tester.pump();
    final step = tester.getSemantics(
      find.bySemanticsLabel('Step 1, Start: Opened study, earlier step'),
    );
    step.owner!.performAction(step.id, SemanticsAction.tap);
    await tester.pump();
    expect(actions, isEmpty);
    expect(find.textContaining('Return here:'), findsOneWidget);
    final confirm = tester.getSemantics(find.bySemanticsLabel('Return here ⏎'));
    confirm.owner!.performAction(confirm.id, SemanticsAction.tap);
    await tester.pump();
    expect((actions.single as ReturnToTrail).node, '1');
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
  });

  testWidgets(
    'trail step and scroll semantics remain independently reachable',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      final session = (await tester.runAsync(_open))!;
      addTearDown(() => tester.runAsync(session.close));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => session.dispatch(EditSource(heightModel(12 + i))),
        );
      }
      await tester.pumpWidget(_Host(session, []));
      await tester.pumpAndSettle();
      final step = tester.getSemantics(
        find.bySemanticsLabel(
          'Step 5, Model edit: Edited source, earlier step',
        ),
      );
      expect(step.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      final titles = <String>[];
      step.visitChildren((child) {
        titles.add(child.label);
        return true;
      });
      expect(titles, contains('Edited source'));
      var hasScrollAction = false;
      void visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        hasScrollAction |=
            data.hasAction(SemanticsAction.scrollLeft) ||
            data.hasAction(SemanticsAction.scrollRight);
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(step.owner!.rootSemanticsNode!);
      expect(hasScrollAction, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      semantics.dispose();
    },
  );

  testWidgets('keyboard journey: preview, return, branch, switch branch', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions));
    await tester.pump();
    expect(find.text('Opened study'), findsOneWidget);

    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.pump();
    await tester.runAsync(() async {
      await session.dispatch(
        EditSource(heightModel(12).replaceFirst('12 - position', '12 - ')),
      );
    });
    await tester.pump();
    expect(find.text('Draft · 1 error'), findsOneWidget);
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    await tester.pump();
    expect(find.text('Draft · 1 error'), findsNothing);
    expect(find.text('03'), findsOneWidget);
    await tester.runAsync(
      () => session.dispatch(const ScrubTo(two, ScrubPhase.end)),
    );
    await tester.runAsync(
      () => session.dispatch(const InspectReading('Inspected height')),
    );
    await tester.runAsync(() => session.dispatch(const UndoModelEdit()));
    await tester.pump();
    expect(find.text('Inspected height'), findsOneWidget);
    expect(find.text('Undid edited source'), findsOneWidget);

    // Tab into the trail: the current step is focused and its Undo target named.
    await _key(tester, LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      find.textContaining('Undo adds a step reverting 02 Edited source'),
      findsOneWidget,
    );

    // Walk back to 02 and read what a return would change before committing.
    for (var i = 0; i < 3; i++) {
      await _key(tester, LogicalKeyboardKey.arrowLeft);
    }
    expect(
      find.textContaining('Return here: Every reading moves from 2 to 0'),
      findsOneWidget,
    );
    expect(find.textContaining('3 later steps stay'), findsOneWidget);
    expect(actions, isEmpty, reason: 'moving focus is not a decision');

    await _key(tester, LogicalKeyboardKey.enter);
    await tester.runAsync(() => session.dispatch(actions.single));
    await tester.pump();
    expect(actions.single, isA<ReturnToTrail>());
    expect(session.state.trail.cursor, '2');
    expect(
      session.state.trail.nodes,
      hasLength(5),
      reason: 'a return removes nothing',
    );
    expect(
      find.bySemanticsLabel(
        'Step 4, Observation: Inspected height, ahead of the current step',
      ),
      findsOneWidget,
    );

    // Branch from 02; the old line stays behind ↑/↓.
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(20))));
    await tester.pump();
    expect(find.text('06'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Step 3, Model edit: Edited source, on another branch',
      ),
      findsOneWidget,
    );
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(
      find.bySemanticsLabel(
        'Step 3, Model edit: Edited source, on another branch',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Step 6, Model edit: Edited source, current step'),
      findsOneWidget,
    );
    await _key(tester, LogicalKeyboardKey.escape);
    expect(find.textContaining('Current step'), findsOneWidget);
  });

  testWidgets('reduced motion moves through a long trail without animating', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => session.dispatch(InspectReading('Inspected height $i')),
      );
    }
    await tester.pumpWidget(_Host(session, [], reduceMotion: true));
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    expect(
      tester.getTopLeft(find.text('Opened study')).dx,
      greaterThanOrEqualTo(0),
    );
  });

  testWidgets('every step is announced with its kind and place', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.runAsync(() => session.dispatch(const ReturnToTrail('1')));
    await tester.pumpWidget(_Host(session, []));
    await tester.pump();
    expect(
      find.bySemanticsLabel('Step 1, Start: Opened study, current step'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Step 2, Model edit: Edited source, ahead of the current step',
      ),
      findsOneWidget,
    );
    handle.dispose();
  });
}
