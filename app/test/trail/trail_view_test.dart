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

  testWidgets('trail semantic activation still returns to the step', (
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
    expect((actions.single as ReturnToTrail).node, '1');
    await tester.pumpWidget(const SizedBox.shrink());
    semantics.dispose();
  });

  testWidgets('keyboard journey: preview, return, branch, switch branch', (
    tester,
  ) async {
    final session = (await tester.runAsync(_open))!;
    addTearDown(() => tester.runAsync(session.close));
    final actions = <WorkbenchAction>[];
    await tester.pumpWidget(_Host(session, actions));
    await tester.pump();
    expect(find.text('○ 01 Opened study'), findsOneWidget);

    await tester.runAsync(() => session.dispatch(EditSource(heightModel(12))));
    await tester.pump();
    await tester.runAsync(() async {
      await session.dispatch(
        EditSource(heightModel(12).replaceFirst('12 - position', '12 - ')),
      );
    });
    await tester.pump();
    expect(find.text('✎ Draft · 1 error'), findsOneWidget);
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(14))));
    await tester.pump();
    expect(find.text('✎ Draft · 1 error'), findsNothing);
    expect(find.text('● 03 Edited source'), findsOneWidget);
    await tester.runAsync(
      () => session.dispatch(const ScrubTo(two, ScrubPhase.end)),
    );
    await tester.runAsync(
      () => session.dispatch(const InspectReading('Inspected height')),
    );
    await tester.runAsync(() => session.dispatch(const UndoModelEdit()));
    await tester.pump();
    expect(find.text('◇ 04 Inspected height'), findsOneWidget);
    expect(find.text('↶ 05 Undid edited source'), findsOneWidget);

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
    expect(find.text('│ ahead'), findsOneWidget);
    expect(find.text('◇ 04 Inspected height'), findsOneWidget);

    // Branch from 02; the old line stays behind ↑/↓.
    await tester.runAsync(() => session.dispatch(EditSource(heightModel(20))));
    await tester.pump();
    expect(find.text('● 06 Edited source'), findsOneWidget);
    expect(find.text('⑂ 2/2'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(find.text('⑂ 1/2'), findsOneWidget);
    expect(find.text('● 03 Edited source'), findsOneWidget);
    expect(find.text('│ other branch'), findsOneWidget);
    expect(find.text('● 06 Edited source'), findsNothing);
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
      tester.getTopLeft(find.text('○ 01 Opened study')).dx,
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
