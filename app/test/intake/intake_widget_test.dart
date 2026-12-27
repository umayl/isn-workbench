import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/intake/intake_sheet.dart';
import 'package:isn_workbench/intake/intake_issue.dart';
import 'package:isn_workbench/intake/local_files.dart';
import 'package:isn_workbench/intake/solver_sheet.dart';

import 'support.dart';

const sha = '0123456789abcdef0123456789abcdef01234567';
const old = 'step(x, h) {\n  [⇒] : x + h,\n}\n';
const next = 'twice(x, h) {\n  [⇒] : x + 2*h,\n}\n';
const source = 'level: step(2, 1/2)\n';

class _NoFiles implements LocalFiles {
  @override
  bool get canChoose => false;
  @override
  bool get canDrop => false;
  @override
  bool get canOpenPaths => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SeveralFiles extends _NoFiles {
  @override
  bool get canChoose => true;
  @override
  Future<List<PickedFile>> chooseFiles() async => [
    (name: 'one.isn', content: 'one: 1\n'),
    (name: 'two.isn', content: 'two: 2\n'),
  ];
}

class _Delayed implements IntakeService {
  final pending = Completer<ImportPreview>();

  @override
  Future<ImportPreview> previewImport(
    ImportRequest request,
    TrailContext study,
  ) => pending.future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FixtureIntake implements IntakeService {
  @override
  Future<ImportPreview> previewImport(
    ImportRequest request,
    TrailContext study,
  ) async {
    final isSolver = request.repositoryLink.toString().contains('twice');
    return (
      artifact: (
        source: PinnedRepositoryFile(
          'o',
          'r',
          isSolver ? 'twice.isn' : 'gain.isn',
          sha,
        ),
        destination: request.destination,
        content: isSolver ? next : 'gain: 7\n',
      ),
      base: study.model.id,
      target: request.target,
      diagnostics: const <StudyDiagnostic>[],
    );
  }

  @override
  Future<SolverPreview> previewSolver(SolveRequest request) async {
    final context = request.context;
    final model = context.model;
    final proposed = model.source.replaceFirst('step(', '${request.stream}(');
    final after = (
      model: (
        study: model.study,
        id: model.id,
        source: proposed,
        inputs: model.inputs,
        imports: [...model.imports, request.solver],
      ),
      view: context.view,
      coordinate: context.coordinate,
    );
    ReadFrame frame(TrailContext c, String display) => (
      request: (ticket: 1, context: c),
      marks: const <SceneMark>[],
      readings: {
        'level': (
          kind: ReadingKind.value,
          display: display,
          exact: true,
          key: display,
          from: null,
        ),
      },
      diagnostics: const <StudyDiagnostic>[],
    );
    return (
      request: request,
      proposedSource: proposed,
      before: frame(context, '5/2'),
      after: frame(after, '3'),
      diagnostics: const <StudyDiagnostic>[],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryIntake extends _FixtureIntake {
  int attempts = 0;

  @override
  Future<ImportPreview> previewImport(
    ImportRequest request,
    TrailContext study,
  ) {
    if (attempts++ == 0) {
      return Future.error(
        const IntakeIssue(
          IntakeProblem.offline,
          'Offline: this exact revision is not cached.',
        ),
      );
    }
    return super.previewImport(request, study);
  }
}

class _NoopIntake extends _FixtureIntake {
  @override
  Future<SolverPreview> previewSolver(SolveRequest request) async {
    final frame = (
      request: (ticket: 1, context: request.context),
      marks: const <SceneMark>[],
      readings: const <String, ReadingValue>{},
      diagnostics: const <StudyDiagnostic>[],
    );
    return (
      request: request,
      proposedSource: request.context.model.source,
      before: frame,
      after: frame,
      diagnostics: const <StudyDiagnostic>[],
    );
  }
}

Widget _host(Widget Function(BuildContext) builder, {double scale = 1}) =>
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: Builder(builder: builder)),
    );

void main() {
  testWidgets('import shows pin and source before applying', (tester) async {
    final semantics = tester.ensureSemantics();
    final service = _FixtureIntake();
    final study = contextOf('level: gain\n', at: '2');
    ImportPreview? applied;
    await tester.pumpWidget(
      _host(
        (context) => TextButton(
          onPressed: () => showIntake(
            context,
            service: service,
            study: () => study,
            destinations: const [
              ImportDestination.library,
              ImportDestination.data,
            ],
            files: _NoFiles(),
            onApply: (value) async => applied = value,
          ),
          child: const Text('Open import'),
        ),
      ),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Solver or library'));
    await tester.enterText(find.byType(TextField), 'o/r/gain.isn@$sha');
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(applied, isNull);
    expect(find.text('Origin: o/r/gain.isn@$sha'), findsOneWidget);
    expect(find.text('gain: 7\n'), findsOneWidget);
    expect(find.bySemanticsLabel('Origin: o/r/gain.isn@$sha'), findsOneWidget);
    expect(find.bySemanticsLabel('gain: 7\n'), findsOneWidget);
    await tester.tap(find.text('Apply Model Edit'));
    await tester.pumpAndSettle();
    expect(applied?.artifact.content, 'gain: 7\n');
    expect((applied!.artifact.source as PinnedRepositoryFile).sha, sha);
    semantics.dispose();
  });

  testWidgets('changing a pending import ignores the old answer', (
    tester,
  ) async {
    final delayed = _Delayed();
    final study = contextOf('level: 1\n');
    await tester.pumpWidget(
      _host(
        (context) => TextButton(
          onPressed: () => showIntake(
            context,
            service: delayed,
            study: () => study,
            files: _NoFiles(),
            onApply: (_) async {},
          ),
          child: const Text('Open import'),
        ),
      ),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Data'));
    await tester.enterText(find.byType(TextField), 'o/r/old.isn@$sha');
    await tester.tap(find.text('Preview'));
    await tester.pump();
    expect(find.text('Resolving and checking…'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'o/r/new.isn@$sha');
    delayed.pending.complete((
      artifact: (
        source: const PinnedRepositoryFile('o', 'r', 'old.isn', sha),
        destination: ImportDestination.data,
        content: 'old: 1\n',
      ),
      base: 1,
      target: null,
      diagnostics: const <StudyDiagnostic>[],
    ));
    await tester.pumpAndSettle();
    expect(find.text('old: 1\n'), findsNothing);
    expect(find.text('Apply Model Edit'), findsNothing);
  });

  testWidgets(
    'keyboard selects a destination and an offline failure can be retried',
    (tester) async {
      final service = _RetryIntake();
      await tester.pumpWidget(
        _host(
          (context) => TextButton(
            onPressed: () => showIntake(
              context,
              service: service,
              study: () => contextOf('level: 1\n'),
              files: _NoFiles(),
              onApply: (_) async {},
            ),
            child: const Text('Open import'),
          ),
        ),
      );
      await tester.tap(find.text('Open import'));
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('Data'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(find.text('● Data'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'o/r/gain.isn@$sha');
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(
        find.text('Offline: this exact revision is not cached.'),
        findsOneWidget,
      );
      expect(find.text('Apply Model Edit'), findsNothing);
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.text('gain: 7\n'), findsOneWidget);
      expect(find.text('Apply Model Edit'), findsOneWidget);
    },
  );

  testWidgets('multiple picked files require a deliberate selection', (
    tester,
  ) async {
    final service = _FixtureIntake();
    await tester.pumpWidget(
      _host(
        (context) => TextButton(
          onPressed: () => showIntake(
            context,
            service: service,
            study: () => contextOf('level: 1\n'),
            files: _SeveralFiles(),
            onApply: (_) async {},
          ),
          child: const Text('Open import'),
        ),
      ),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Data'));
    await tester.tap(find.text('Choose file…'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a file'), findsOneWidget);
    await tester.tap(find.text('Preview'));
    await tester.pump();
    expect(find.text('Paste a GitHub link or choose a file.'), findsOneWidget);
    expect(find.text('Apply Model Edit'), findsNothing);
  });

  testWidgets(
    'solver preview requires explicit stream and preserves the written step',
    (tester) async {
      final service = _FixtureIntake();
      final existing = (
        source: const PinnedRepositoryFile('o', 'r', 'step.isn', sha),
        destination: ImportDestination.library,
        content: old,
      );
      final study = contextOf(source, imports: [existing]);
      final start = source.indexOf('step(');
      SolverPreview? applied;
      await tester.pumpWidget(
        _host(
          (context) => TextButton(
            onPressed: () => showSolver(
              context,
              service: service,
              study: () => study,
              call: (
                document: 'study:1',
                start: start,
                end: source.indexOf(')', start) + 1,
              ),
              files: _NoFiles(),
              onApply: (value) async => applied = value,
            ),
            child: const Text('Open solver'),
          ),
        ),
      );
      await tester.tap(find.text('Open solver'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'o/r/twice.isn@$sha',
      );
      await tester.tap(find.text('Resolve file'));
      await tester.pumpAndSettle();
      expect(find.text(next), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), 'twice');
      await tester.tap(find.text('Preview model edit'));
      await tester.pumpAndSettle();
      expect(applied, isNull);
      expect(find.textContaining('After: 3'), findsOneWidget);
      expect(find.textContaining('level: twice(2, 1/2)'), findsWidgets);
      expect(find.text('Selected call'), findsNothing);
      expect(find.text('Back'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Selected call'), findsOneWidget);
      expect(find.text('twice'), findsOneWidget);
      await tester.tap(find.text('Preview model edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply Model Edit'));
      await tester.pumpAndSettle();
      expect(applied?.proposedSource, 'level: twice(2, 1/2)\n');
      expect(applied?.after.request.context.model.imports, hasLength(2));
    },
  );

  testWidgets('unchanged solver preview cannot be applied', (tester) async {
    final existing = (
      source: const PinnedRepositoryFile('o', 'r', 'step.isn', sha),
      destination: ImportDestination.library,
      content: old,
    );
    final study = contextOf(source, imports: [existing]);
    final start = source.indexOf('step(');
    await tester.pumpWidget(
      _host(
        (context) => TextButton(
          onPressed: () => showSolver(
            context,
            service: _NoopIntake(),
            study: () => study,
            call: (
              document: 'study:1',
              start: start,
              end: source.indexOf(')', start) + 1,
            ),
            files: _NoFiles(),
            onApply: (_) async => fail('unchanged preview applied'),
          ),
          child: const Text('Open solver'),
        ),
      ),
    );
    await tester.tap(find.text('Open solver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('o/r/step.isn@$sha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview model edit'));
    await tester.pumpAndSettle();
    expect(find.text('This would not change the study.'), findsOneWidget);
    final apply = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Apply Model Edit'),
    );
    expect(apply.onPressed, isNull);
  });

  testWidgets('narrow enlarged import remains scrollable', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _Delayed();
    await tester.pumpWidget(
      _host(
        (context) => TextButton(
          onPressed: () => showIntake(
            context,
            service: service,
            study: () => contextOf('x: 1\n'),
            files: _NoFiles(),
            onApply: (_) async {},
          ),
          child: const Text('Open import'),
        ),
        scale: 2,
      ),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Data'));
    await tester.tap(find.text('Data'));
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'o/r/x.isn@$sha');
    expect(tester.takeException(), isNull);
  });
}
