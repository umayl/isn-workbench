import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/intake/fetch.dart';
import 'package:isn_workbench/intake/github.dart';
import 'package:isn_workbench/intake/intake_issue.dart';
import 'package:isn_workbench/intake/intake_service.dart';
import 'package:isn_workbench/intake/runtime.dart';
import 'package:isn_workbench/shell/tool_ports.dart';
import 'package:isn_workbench/shell/workbench_controller.dart';
import 'package:isn_workbench/study/engine.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/trail_store.dart';

import 'support.dart';

const sha = '0123456789abcdef0123456789abcdef01234567';
const source = 'height(position) {\n  [⇒] : step(position, 1/2) * scale,\n}\n';
const oldSolver = 'step(x, h) {\n  [⇒] : x + h,\n}\n';
const newSolver = 'twice(x, h) {\n  [⇒] : x + 2*h,\n}\n';

String modulePath() {
  final name = Platform.isWindows
      ? 'isn_bridge.dll'
      : Platform.isMacOS
      ? 'libisn_bridge.dylib'
      : 'libisn_bridge.so';
  return Directory.current.uri
      .resolve('../packages/isn_core/build/$name')
      .toFilePath();
}

void main() {
  test(
    'importing an unused library keeps model readings independent of the view',
    () async {
      final engine = await ShellBridgeEngine.open(
        modulePath(),
        readingQuery: 'height',
        queries: const {'height': 'height({coordinate})'},
      );
      addTearDown(engine.close);
      final base = contextOf('height(position) { [⇒] : position, }\n', at: '2');
      final view = (
        id: lanesView.id,
        label: lanesView.label,
        query: lanesView.query,
        source: '${lanesView.source}\nheight(position) { [⇒] : 99, }\n',
        origin: lanesView.origin,
        spread: lanesView.spread,
        acceptedBindings: lanesView.acceptedBindings,
      );
      final before = (
        model: base.model,
        view: view,
        coordinate: base.coordinate,
      );
      final withImport = (
        model: (
          study: base.model.study,
          id: base.model.id,
          source: base.model.source,
          inputs: base.model.inputs,
          imports: [
            (
              source: const LocalImportFile('solver.isn', 'sha256:test'),
              destination: ImportDestination.library,
              content: oldSolver,
            ),
          ],
        ),
        view: view,
        coordinate: base.coordinate,
      );
      final first = await engine.read((ticket: 1, context: before));
      final second = await engine.read((ticket: 2, context: withImport));
      expect(first.readings['height']?.display, '2');
      expect(second.readings['height']?.display, '2');
    },
  );

  test('pinned import and solver apply once, survive restore, and reject stale previews', () async {
    final module = modulePath();
    final core = await openNativeCore();
    final previewEngine = await IsnStudyEngine.open(
      module: module,
      queries: const {'height': 'height({coordinate})'},
    );
    addTearDown(previewEngine.close);
    final service = CoreIntakeService(
      respond: respondThrough(core),
      engine: previewEngine,
      repositories: RepositoryResolver(
        fetch: (url, {headers = const {}}) async =>
            (status: 200, body: oldSolver),
        cache: MemoryImportCache(),
      ),
    );
    final engine = await ShellBridgeEngine.open(
      module,
      readingQuery: 'height',
      queries: const {'height': 'height({coordinate})'},
    );
    addTearDown(engine.close);
    final storage = MemoryTrailStorage();
    final store = PersistentTrailStore(storage);
    final initial = (
      model: (
        study: 'intake-flow',
        id: 1,
        source: source,
        inputs: const {'scale': '2'},
        imports: const <ImportArtifact>[],
      ),
      view: lanesView,
      coordinate: (key: '2', display: '2', number: 2.0),
    );
    final session = await WorkbenchController.open(
      engine: engine,
      trail: store,
      initial: initial,
      intake: service,
    );
    addTearDown(session.close);
    final import = await service.previewImport((
      destination: ImportDestination.library,
      repositoryLink: Uri.parse('owner/repo/solver.isn@$sha'),
      localFile: null,
      target: null,
    ), session.state.displayed);
    final comparison = await service.previewImportReadings(
      import,
      session.state.displayed,
    );
    expect(comparison.after.readings['height']?.display, '5');
    expect(session.state.trail.nodes, hasLength(1));
    final importContext = session.state.displayed;
    await session.dispatch(
      ScrubTo((key: '3', display: '3', number: 3.0), ScrubPhase.end),
    );
    await expectLater(
      session.applyImportAt(import, importContext),
      throwsStateError,
    );
    expect(session.state.trail.nodes, hasLength(1));
    await session.dispatch(
      ScrubTo((key: '2', display: '2', number: 2.0), ScrubPhase.end),
    );
    await session.applyImportAt(import, session.state.displayed);
    expect(session.state.trail.nodes, hasLength(2));
    expect(session.state.frame?.readings['height']?.display, '5');
    expect(session.state.displayed.model.inputs, {'scale': '2'});
    final pin = session.state.displayed.model.imports.single;
    expect((pin.source as PinnedRepositoryFile).sha, sha);
    expect(pin.content, oldSolver);
    final oldStart = source.indexOf('step(');
    final unchanged = await service.previewSolver((
      context: session.state.displayed,
      call: (
        document: 'intake-flow:${session.state.displayed.model.id}',
        start: oldStart,
        end: source.indexOf(')', oldStart) + 1,
      ),
      solver: pin,
      stream: 'step',
      arguments: const {},
    ));
    await expectLater(
      session.dispatch(ApplySolver(unchanged)),
      throwsStateError,
    );
    expect(session.state.trail.nodes, hasLength(2));
    final expressionEngine = await ShellBridgeEngine.open(
      module,
      readingQuery: 'step(2, 1/2)',
    );
    addTearDown(expressionEngine.close);
    final expressionFrame = await expressionEngine.read((
      ticket: 1,
      context: session.state.displayed,
    ));
    expect(expressionFrame.readings['step(2, 1/2)']?.key, '5/2');
    expect(expressionFrame.readings.keys.first, 'step(2, 1/2)');
    expect(expressionFrame.readings.keys, ['step(2, 1/2)']);
    final runtime = await IntakeRuntime.open(
      module: module,
      queries: const {'step(2, 1/2)': 'step(2, 1/2)'},
    );
    addTearDown(runtime.close);
    final local = await runtime.service.previewImport((
      destination: ImportDestination.library,
      repositoryLink: null,
      localFile: (name: 'twice.isn', content: newSolver),
      target: null,
    ), session.state.displayed);
    final localComparison = await runtime.service.previewImportReadings(
      local,
      session.state.displayed,
    );
    expect(localComparison.before.readings['step(2, 1/2)']?.key, '5/2');
    expect(localComparison.after.readings['step(2, 1/2)']?.key, '5/2');
    await expectLater(session.dispatch(ApplyImport(import)), throwsStateError);
    expect(session.state.trail.nodes, hasLength(2));

    final solver = (
      source: const LocalImportFile('twice.isn', 'sha256:example'),
      destination: ImportDestination.library,
      content: newSolver,
    );
    final start = source.indexOf('step(');
    Future<SolverPreview> preview() => service.previewSolver((
      context: session.state.displayed,
      call: (
        document: 'intake-flow:${session.state.displayed.model.id}',
        start: start,
        end: source.indexOf(')', start) + 1,
      ),
      solver: solver,
      stream: 'twice',
      arguments: const {},
    ));
    final first = await preview();
    expect(first.before.readings['height']?.display, '5');
    expect(first.after.readings['height']?.display, '6');
    await session.dispatch(
      ScrubTo((key: '3', display: '3', number: 3.0), ScrubPhase.end),
    );
    await expectLater(session.dispatch(ApplySolver(first)), throwsStateError);
    expect(session.state.trail.nodes, hasLength(2));
    final fresh = await preview();
    await session.dispatch(ApplySolver(fresh));
    expect(session.state.trail.nodes, hasLength(3));
    expect(session.state.frame?.readings['height']?.display, '8');
    expect(
      session.state.displayed.model.source,
      contains('twice(position, 1/2)'),
    );
    expect(session.state.displayed.model.imports, hasLength(2));

    final restored = await PersistentTrailStore(storage).restore('intake-flow');
    expect(restored?.nodes, hasLength(3));
    final saved = restored!.nodes[restored.cursor]!.context.model;
    expect(saved.inputs, {'scale': '2'});
    expect(saved.imports.first.content, oldSolver);
    expect(saved.imports.last.content, newSolver);
    expect((saved.imports.first.source as PinnedRepositoryFile).sha, sha);
  });
}
