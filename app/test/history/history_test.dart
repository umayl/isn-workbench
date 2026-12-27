import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/history/history.dart';
import 'package:isn_workbench/history/history_panel.dart';

import '../study/support.dart';

/// Reads `v: <text>` as the reading `<text>`; a source containing `!` has an error.
final class _FakeEngine implements StudyEngine {
  int reads = 0;

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) =>
      throw UnimplementedError();

  @override
  Future<ReadFrame> read(ReadRequest request) async {
    reads++;
    final source = request.context.model.source;
    final broken = source.contains('!');
    final value = RegExp(r'^v: (.*)$', multiLine: true).firstMatch(source);
    return (
      request: request,
      marks: const <SceneMark>[],
      readings: <String, ReadingValue>{
        if (!broken && value != null)
          'v': (
            kind: ReadingKind.value,
            display: value.group(1)!,
            exact: !value.group(1)!.contains('.'),
            key: null,
            from: null,
          ),
      },
      diagnostics: [
        if (broken)
          (
            severity: DiagnosticSeverity.error,
            fixes: const <DiagnosticFix>[],
            code: 'syntax',
            message: 'expected an expression',
            range: null,
          ),
      ],
    );
  }
}

const _view = (
  id: 'lanes',
  label: 'View: Lanes',
  source: '',
  query: 'lanes()',
  origin: null,
  acceptedBindings: null,
  spread: null,
);

const _cursor = (key: '3/2', display: '1.5', number: 1.5);

const HistoryQuery _query = HistoryQuery(
  stream: 'v',
  cursor: _cursor,
  view: _view,
);

/// A trail whose branch has one model edit per source, root first, cursor at the end.
TrailGraph _trail(List<String> sources, {String study = 's'}) {
  final nodes = <TrailId, TrailNode>{};
  for (final (i, source) in sources.indexed) {
    nodes['n$i'] = (
      id: 'n$i',
      parent: i == 0 ? null : 'n${i - 1}',
      kind: i == 0 ? TrailKind.initial : TrailKind.modelEdit,
      context: (
        model: (
          study: study,
          id: i + 1,
          source: source,
          inputs: const <String, String>{},
          imports: const <ImportArtifact>[],
        ),
        view: _view,
        coordinate: _cursor,
      ),
      reverts: null,
      label: 'Edit $i',
      touched: const [],
    );
  }
  return (cursor: 'n${sources.length - 1}', nodes: nodes);
}

void main() {
  test('does not silently ignore explicit queries on another engine', () async {
    final engine = _FakeEngine();
    final replay = HistoryReplay(engine);
    final step = HistoryReplay.steps(_trail(['v: 1'])).first;
    final result = await replay.readAt(
      step,
      const HistoryQuery(
        stream: 'v',
        expression: 'v + 1',
        cursor: _cursor,
        view: _view,
      ),
    );
    expect(result.why, 'the engine cannot read an explicit query');
    expect(engine.reads, 0);
  });

  test('replays each program once and reads repeats from the cache', () async {
    final engine = _FakeEngine();
    final replay = HistoryReplay(engine);
    final trail = _trail(['v: 1', 'v: 1', 'v: 2', 'v: 1']);
    final steps = HistoryReplay.steps(trail);
    final first = await replay.readAll(steps, _query);
    expect(first.map((r) => r.display), ['1', '1', '2', '1']);
    // Steps 0, 1 and 3 share one program.
    expect(engine.reads, 2);
    await replay.readAll(steps, _query);
    await replay.everyChange(steps, _query);
    expect(engine.reads, 2);
    // Another cursor is another reading.
    await replay.readAt(
      steps.first,
      HistoryQuery(
        stream: 'v',
        cursor: (key: '0', display: '0', number: 0),
        view: _view,
      ),
    );
    expect(engine.reads, 3);
  });

  test(
    'a step whose program has errors has no reading, not the one before',
    () async {
      final replay = HistoryReplay(_FakeEngine());
      final steps = HistoryReplay.steps(_trail(['v: 1', 'v: 1 +!', 'v: 2']));
      final readings = await replay.readAll(steps, _query);
      expect(readings[0].display, '1');
      expect(readings[1].hasReading, isFalse);
      expect(readings[1].why, contains('expected an expression'));
      expect(readings[2].display, '2');
      final changes = await replay.everyChange(steps, _query);
      expect(changes.map((c) => c.step.index), [1, 2]);
    },
  );

  test('binary search finds the first change in a monotone history', () async {
    final engine = _FakeEngine();
    final replay = HistoryReplay(engine);
    final sources = [
      for (var i = 0; i < 16; i++) i < 11 ? 'v: 1/3\n// $i' : 'v: 1/2\n// $i',
    ];
    final steps = HistoryReplay.steps(_trail(sources));
    final search = await replay.findChange(steps, 15, _query);
    expect(search.unchangedFromStart, isFalse);
    expect(search.change!.step.index, 11);
    expect(search.change!.previous.index, 10);
    expect(search.change!.before.display, '1/3');
    expect(search.change!.after.display, '1/2');
    expect(search.change!.edit, [
      (kind: DiffKind.removed, text: 'v: 1/3'),
      (kind: DiffKind.removed, text: '// 10'),
      (kind: DiffKind.added, text: 'v: 1/2'),
      (kind: DiffKind.added, text: '// 11'),
    ]);
    // log₂ 16 + the two ends, not every step.
    expect(search.probes, lessThanOrEqualTo(6));
    expect(engine.reads, search.probes);
  });

  test('every change lists each change of a non-monotone history', () async {
    final replay = HistoryReplay(_FakeEngine());
    final steps = HistoryReplay.steps(
      _trail(['v: 1', 'v: 2', 'v: 2', 'v: 1', 'v: 3', 'v: 1']),
    );
    final search = await replay.findChange(steps, 5, _query);
    // The first step already reads like now: binary search cannot see the changes between.
    expect(search.change, isNull);
    expect(search.unchangedFromStart, isTrue);
    final changes = await replay.everyChange(steps, _query);
    expect(
      [
        for (final c in changes)
          '${c.step.index}:${c.before.display}→${c.after.display}',
      ],
      ['1:1→2', '3:2→1', '4:1→3', '5:3→1'],
    );
  });

  test('approximate readings compare by their full text', () async {
    final replay = HistoryReplay(_FakeEngine());
    final steps = HistoryReplay.steps(
      _trail(['v: 0.30000000000000004', 'v: 0.3']),
    );
    final readings = await replay.readAll(steps, _query);
    expect(readings.every((r) => r.approximate), isTrue);
    expect(readings[0].same(readings[1]), isFalse);
    expect((await replay.findChange(steps, 1, _query)).change!.step.index, 1);
  });

  group('with the ISN core', () {
    late HistoryReplay replay;
    setUpAll(() async {
      replay = await HistoryReplay.open(module: nativeBridge());
    });
    tearDownAll(() => replay.close());

    test('exact rationals stay exact and an invalid step is a gap', () async {
      const view = (
        id: 'lanes',
        label: 'View: Lanes',
        source: 'lanes() {\n  [⇒] : { mark: dot, x: t, y: v },\n}\n',
        query: 'lanes()',
        origin: null,
        acceptedBindings: null,
        spread: null,
      );
      const HistoryQuery query = HistoryQuery(
        stream: 'v',
        cursor: _cursor,
        view: view,
      );
      final steps = HistoryReplay.steps(
        _trail(['v: 1/3\n', 'v: 1/3 +\n', 'v: 1/3 + 1/3\n']),
      );
      final readings = await replay.readAll(steps, query);
      expect(readings[0].display, '1/3');
      expect(readings[0].value!.exact, isTrue);
      expect(readings[1].hasReading, isFalse);
      expect(readings[2].display, '2/3');
      expect(readings[2].value!.exact, isTrue);
      final search = await replay.findChange(steps, 2, query);
      expect(search.change!.step.index, 2);
      expect(search.change!.before.hasReading, isFalse);
    });

    test('replays a selected parameterized stream across edits', () async {
      final steps = HistoryReplay.steps(
        _trail([
          'height(position) { [0ₜ ⇒ 3ₜ] : 10 - position, }\n',
          'height(position) { [0ₜ ⇒ 3ₜ] : 12 - position, }\n',
        ]),
      );
      final readings = await replay.readAll(
        steps,
        HistoryQuery(
          stream: 'height',
          cursor: _cursor,
          view: _view,
          expression: 'height({coordinate})',
        ),
      );
      expect(readings.map((r) => r.value?.key), ['17/2', '21/2']);
    });

    test('replay keeps explicit query and coordinate identities', () async {
      final configured = await HistoryReplay.open(
        module: nativeBridge(),
        queries: const {'height': 'height(1/3)'},
      );
      addTearDown(configured.close);
      final steps = HistoryReplay.steps(
        _trail([
          'height(position) { [0ₜ ⇒ 3ₜ] : 10 - position, }\n',
          'other: 1\n',
        ]),
      );
      const fixed = HistoryQuery(
        stream: 'height',
        cursor: _cursor,
        view: _view,
      );
      const atCoordinate = HistoryQuery(
        stream: 'height',
        cursor: _cursor,
        view: _view,
        expression: 'height({coordinate})',
      );
      expect((await configured.readAt(steps.first, fixed)).value?.key, '29/3');
      expect(
        (await configured.readAt(steps.first, atCoordinate)).value?.key,
        '17/2',
      );
      expect(configured.reads, 2);
      expect((await configured.readAt(steps.first, fixed)).value?.key, '29/3');
      expect(configured.reads, 2);
      expect(
        (await configured.readAt(steps.last, atCoordinate)).hasReading,
        isFalse,
      );
      const sameProjection = HistoryQuery(
        stream: 'height',
        cursor: (key: '1.5', display: '1.5', number: 1.5),
        view: _view,
        expression: 'height({coordinate})',
      );
      expect(
        (await configured.readAt(steps.first, sameProjection)).value?.key,
        '17/2',
      );
      expect(configured.reads, 4);
      const independent = HistoryQuery(
        stream: 'height(1/3) + 1',
        expression: 'height(1/3) + 1',
        requireStream: false,
        cursor: _cursor,
        view: _view,
      );
      expect(
        (await configured.readAt(steps.first, independent)).value?.key,
        '32/3',
      );
    });
  });

  group('panel', () {
    Future<List<WorkbenchAction>> pumpPanel(
      WidgetTester tester,
      TrailGraph trail,
    ) async {
      final actions = <WorkbenchAction>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReadAcrossEditsPanel(
              replay: HistoryReplay(_FakeEngine()),
              trail: trail,
              query: _query,
              onAction: actions.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return actions;
    }

    testWidgets('plot exposes only available endpoint actions', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPanel(tester, _trail(['v: 1', 'v: 2']));
      final plot = find.bySemanticsLabel(RegExp(r'^v across'));
      expect(tester.getSize(plot).width, greaterThan(100));
      expect(
        tester
            .getSemantics(plot)
            .getSemanticsData()
            .hasAction(SemanticsAction.increase),
        isFalse,
      );
      expect(
        tester
            .getSemantics(plot)
            .getSemanticsData()
            .hasAction(SemanticsAction.decrease),
        isTrue,
      );
      await tester.tap(plot);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(
        tester
            .getSemantics(plot)
            .getSemanticsData()
            .hasAction(SemanticsAction.increase),
        isTrue,
      );
      expect(
        tester
            .getSemantics(plot)
            .getSemanticsData()
            .hasAction(SemanticsAction.decrease),
        isFalse,
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets(
      'plots the branch, reports the change and returns by keyboard',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final full = _trail(['v: 1', 'v: 1 +!', 'v: 2', 'v: 2', 'v: 3']);
        // The cursor was returned to 3ₜ; 4ₜ stays on the branch, after it.
        final actions = await pumpPanel(tester, (
          cursor: 'n3',
          nodes: full.nodes,
        ));
        expect(
          find.text('2ₜ  no reading  →  2   Edit 2', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(
            RegExp(r'^v across 5 steps: 3 changes, 1 without a reading'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.bySemanticsLabel(RegExp(r'^v across')));
        await tester.sendKeyEvent(LogicalKeyboardKey.home);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(
          find.textContaining('no reading — the program has errors'),
          findsOneWidget,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(actions.single, isA<ReturnToTrail>());
        expect((actions.single as ReturnToTrail).node, 'n1');

        await tester.tap(find.text('Show every change'));
        await tester.pumpAndSettle();
        expect(find.text('EVERY CHANGE'), findsOneWidget);
        expect(find.textContaining('→', findRichText: true), findsNWidgets(4));
        semantics.dispose();
      },
    );

    testWidgets('right click on a value offers Read across edits', (
      tester,
    ) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ReadAcrossEditsTarget(
                stream: 'v',
                onRead: () => opened++,
                child: const Text('1/3'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('1/3'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(readAcrossEditsLabel));
      await tester.pumpAndSettle();
      expect(opened, 1);
    });
  });
}
