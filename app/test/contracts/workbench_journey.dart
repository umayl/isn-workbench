import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';

const _zero = (key: '0', display: '0', number: 0.0);
const _two = (key: '2', display: '2', number: 2.0);

String _model(int height) =>
    'height(position) {\n\t[0ₜ ⇒ 5ₜ] : $height - position,\n}\n\n';

const _view = (
  id: 'lanes',
  label: 'View: Lanes',
  source: 'lanes(position) {\n  [⇒] : { mark: dot, x: position, y: height(position) },\n}\n',
  query: 'lanes({coordinate})',
  origin: null,
  spread: null,
  acceptedBindings: null,
);

/// Register the same journey for any composition implementing the contract.
void workbenchJourney(
  Future<WorkbenchSession> Function(TrailContext initial) open,
) {
  test(
    'edit, reject draft, recover, scrub, undo, return, and branch',
    () async {
      final session = await open((
        model: (
          study: 'acceptance',
          id: 1,
          source: _model(10),
          inputs: const {},
          imports: const [],
        ),
        view: _view,
        coordinate: _zero,
      ));
      addTearDown(session.close);
      final root = session.state.trail.cursor;
      _expectFrame(session, at: _zero, height: 10);

      final firstEdit = _model(12);
      await session.dispatch(EditSource(firstEdit));
      final first = session.state;
      expect(first.displayed.model.source, firstEdit);
      expect(first.draft.source, firstEdit);
      expect(first.displayed.model.id, greaterThan(1));
      expect(first.trail.nodes[first.trail.cursor]!.parent, root);
      _expectFrame(session, at: _zero, height: 12);

      final invalid = firstEdit.replaceFirst('12 - position', '12 - ');
      await session.dispatch(EditSource(invalid));
      expect(session.state.draft.source, invalid);
      expect(sourceErrors(session.state.draft), isNotEmpty);
      expect(sourceErrors(session.state.draft).first.range, isNotNull);
      expect(session.state.displayed.model, first.displayed.model);
      expect(session.state.frame, same(first.frame));
      expect(session.state.trail, first.trail);

      await session.dispatch(EditSource(_model(14)));
      final recovered = session.state;
      expect(sourceErrors(recovered.draft), isEmpty);
      expect(
        recovered.displayed.model.id,
        greaterThan(first.displayed.model.id),
      );
      expect(recovered.trail.nodes.length, first.trail.nodes.length + 1);
      expect(
        recovered.trail.nodes[recovered.trail.cursor]!.parent,
        first.trail.cursor,
      );
      _expectFrame(session, at: _zero, height: 14);

      await session.dispatch(const ScrubTo(_two, ScrubPhase.end));
      expect(session.state.trail, recovered.trail);
      _expectFrame(session, at: _two, height: 12);
      await session.dispatch(const InspectReading('Inspected height'));
      final observation = session.state.trail.cursor;
      final probe = session.state.trail.nodes[observation]!;
      expect(probe.kind, TrailKind.observation);
      expect(probe.context.coordinate, _two);

      await session.dispatch(const UndoModelEdit());
      final undone = session.state;
      final revert = undone.trail.nodes[undone.trail.cursor]!;
      expect(revert.kind, TrailKind.revertingEdit);
      expect(revert.parent, observation);
      expect(revert.reverts, recovered.trail.cursor);
      expect(
        revert.context.model.id,
        greaterThan(recovered.displayed.model.id),
      );
      expect(undone.displayed.model.source, firstEdit);
      _expectFrame(session, at: _two, height: 10);

      await session.dispatch(ReturnToTrail(first.trail.cursor));
      expect(session.state.trail.nodes, undone.trail.nodes);
      expect(session.state.trail.cursor, first.trail.cursor);
      expect(session.state.displayed, first.displayed);
      _expectFrame(session, at: _zero, height: 12);

      await session.dispatch(EditSource(_model(20)));
      final branch = session.state;
      expect(branch.displayed.model.id, greaterThan(undone.displayed.model.id));
      expect(
        branch.trail.nodes[branch.trail.cursor]!.parent,
        first.trail.cursor,
      );
      expect(
        branch.trail.nodes.values
            .where((node) => node.parent == first.trail.cursor)
            .map((node) => node.id),
        unorderedEquals([recovered.trail.cursor, branch.trail.cursor]),
      );
      _expectFrame(session, at: _zero, height: 20);

      await session.dispatch(ReturnToTrail(observation));
      expect(session.state.trail.nodes, branch.trail.nodes);
      expect(session.state.displayed, probe.context);
      _expectFrame(session, at: _two, height: 12);
    },
  );
}

Iterable<StudyDiagnostic> sourceErrors(Draft draft) =>
    draft.diagnostics.where((d) => d.severity == DiagnosticSeverity.error);

void _expectFrame(
  WorkbenchSession session, {
  required AxisCoordinate at,
  required int height,
}) {
  final state = session.state;
  final frame = state.frame!;
  expect(state.selected, at);
  expect(frame.request.context, state.displayed);
  expect(frame.request.context.coordinate, at);
  expect(frame.readings['height']!.display, '$height');
  final dot = frame.marks.single;
  expect(dot.kind, MarkKind.dot);
  expect(dot.drawn, isTrue);
  expect(dot.positions, {'x': at.number, 'y': height.toDouble()});
  expect(dot.provenance.channels['y'], isNotNull);
}
