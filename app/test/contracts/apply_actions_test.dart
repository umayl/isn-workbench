import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/shell/workbench_controller.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/trail_store.dart';

import '../trail/fakes.dart';

const _library = (
  source: PinnedRepositoryFile('o', 'r', 'lib/solvers.isn', 'aaa'),
  destination: ImportDestination.library,
  content: 'step() { 1 }\n',
);

final class _OfferingIntake implements IntakeService {
  OrbitOffer? offer;

  @override
  Future<OrbitOffer?> offerOrbit(
    TrailContext context, {
    Iterable<ReadFrame> seen = const [],
    List<String>? members,
  }) async => offer;

  @override
  Future<ImportPreview> previewImport(ImportRequest r, TrailContext s) =>
      throw UnimplementedError();

  @override
  Future<SolverPreview> previewSolver(SolveRequest r) =>
      throw UnimplementedError();
}

void main() {
  final engine = FakeStudyEngine();
  final intake = _OfferingIntake();

  Future<WorkbenchController> open() => WorkbenchController.open(
    engine: engine,
    trail: PersistentTrailStore(MemoryTrailStorage()),
    initial: initialContext('apply'),
    intake: intake,
    editPause: Duration.zero,
  );

  test('ApplyImport publishes the import as one model edit', () async {
    final controller = await open();
    final base = controller.state.displayed.model;
    await controller.dispatch(
      ApplyImport((
        artifact: _library,
        base: base.id,
        target: null,
        diagnostics: const [],
      )),
    );
    final model = controller.state.displayed.model;
    expect(model.id, isNot(base.id));
    expect(model.imports, [_library]);
    expect(model.source, base.source);
    expect(
      controller.state.trail.nodes.values.last.label,
      'Imported solvers.isn',
    );

    final newer = (
      source: const PinnedRepositoryFile('o', 'r', 'lib/solvers.isn', 'bbb'),
      destination: ImportDestination.library,
      content: 'step() { 2 }\n',
    );
    await controller.dispatch(
      ApplyImport((
        artifact: newer,
        base: model.id,
        target: null,
        diagnostics: const [],
      )),
    );
    expect(controller.state.displayed.model.imports, [newer]);
    await expectLater(
      controller.dispatch(
        ApplyImport((
          artifact: _library,
          base: base.id,
          target: null,
          diagnostics: const [],
        )),
      ),
      throwsStateError,
    );
    await controller.close();
  });

  test('ApplySolver publishes the proposed source and imports', () async {
    final controller = await open();
    final context = controller.state.displayed;
    final proposed = heightModel(7);
    final after = (
      model: (
        study: context.model.study,
        id: context.model.id,
        source: proposed,
        inputs: context.model.inputs,
        imports: [_library],
      ),
      view: context.view,
      coordinate: context.coordinate,
    );
    final frame = controller.state.frame!;
    await controller.dispatch(
      ApplySolver((
        request: (
          context: context,
          call: (document: 'apply:1', start: 0, end: 1),
          solver: _library,
          stream: null,
          arguments: const {},
        ),
        proposedSource: proposed,
        before: frame,
        after: (
          request: (ticket: -1, context: after),
          marks: frame.marks,
          readings: frame.readings,
          diagnostics: frame.diagnostics,
        ),
        diagnostics: const [],
      )),
    );
    final model = controller.state.displayed.model;
    expect(model.source, proposed);
    expect(model.imports, [_library]);
    expect(controller.state.trail.nodes.values.last.kind, TrailKind.modelEdit);
    await controller.close();
  });

  test('previewing a view asks intake for its Orbit offer', () async {
    final controller = await open();
    final displayed = controller.state.displayed;
    final view = (
      id: 'orbit',
      label: 'Orbit',
      source: 'x: r',
      query: displayed.view.query,
      origin: null,
      spread: null,
      acceptedBindings: null,
    );
    intake.offer = (
      id: 'offer-1',
      revision: displayed.model.id,
      view: 'orbit',
      bindings: const [],
    );
    await controller.dispatch(PreviewView(view));
    expect(controller.state.orbitOffer?.id, 'offer-1');
    await controller.dispatch(const AcceptOrbitBindings('offer-1'));
    expect(controller.state.displayed.view.acceptedBindings?.id, 'offer-1');
    await controller.close();
  });
}
