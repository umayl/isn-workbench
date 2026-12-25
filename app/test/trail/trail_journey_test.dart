import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/shell/workbench_controller.dart';
import 'package:isn_workbench/trail/storage/trail_storage_io.dart';
import 'package:isn_workbench/trail/trail_codec.dart';
import 'package:isn_workbench/trail/trail_graph.dart';
import 'package:isn_workbench/trail/trail_store.dart';

import '../contracts/workbench_journey.dart';
import 'fakes.dart';

void main() {
  group('shared journey over the persistent store', () {
    workbenchJourney((initial) async {
      return WorkbenchController.open(
        initial: initial,
        engine: FakeStudyEngine(),
        trail: PersistentTrailStore(FileTrailStorage(scratch('journey'))),
        editPause: Duration.zero,
      );
    });
  });

  test(
    'the trail survives a restart, then Undo and branching go on from it',
    () async {
      final dir = scratch('restart');
      const study = 'restart';
      var session = await WorkbenchController.open(
        initial: initialContext(study),
        engine: FakeStudyEngine(),
        trail: PersistentTrailStore(FileTrailStorage(dir)),
        editPause: Duration.zero,
      );
      final root = session.state.trail.cursor;

      await session.dispatch(EditSource(heightModel(12)));
      final first = session.state.trail.cursor;
      await session.dispatch(
        EditSource(heightModel(12).replaceFirst('12 - t', '12 - ')),
      );
      expect(session.state.draft.diagnostics, isNotEmpty);
      expect(
        session.state.trail.cursor,
        first,
        reason: 'invalid draft appends nothing',
      );
      await session.dispatch(EditSource(heightModel(14)));
      final recovered = session.state.trail.cursor;
      await session.dispatch(const ScrubTo(two, ScrubPhase.end));
      await session.dispatch(const InspectReading('Inspected height'));
      final observation = session.state.trail.cursor;
      expect(session.state.trail.undoTarget!.id, recovered);
      await session.dispatch(const UndoModelEdit());
      final revert = session.state.trail.current;
      expect(revert.kind, TrailKind.revertingEdit);
      expect(revert.reverts, recovered);
      expect(revert.parent, observation);
      expect(
        session.state.trail.undoTarget!.id,
        first,
        reason: 'the reverting node and its target are not the next target',
      );
      await session.dispatch(ReturnToTrail(first));
      final before = session.state.trail;
      await session.close();

      // A fresh store over the same files, as after relaunching the app.
      session = await WorkbenchController.open(
        initial: initialContext(study),
        engine: FakeStudyEngine(),
        trail: PersistentTrailStore(FileTrailStorage(dir)),
        editPause: Duration.zero,
      );
      addTearDown(session.close);
      final after = session.state.trail;
      expect(encodeTrail(study, after), encodeTrail(study, before));
      expect(after.cursor, first);
      expect(after.root!.id, root);
      expect(session.state.displayed.model.source, heightModel(12));
      expect(session.state.frame!.readings['height']!.display, '12');

      await session.dispatch(EditSource(heightModel(20)));
      final branch = session.state.trail;
      expect(branch.current.parent, first);
      expect(branch.childrenOf(first).map((n) => n.id), [
        recovered,
        branch.cursor,
      ]);
      expect(
        branch.current.context.model.id,
        greaterThan(revert.context.model.id),
        reason: 'revision IDs stay monotonic across a restart and a branch',
      );
      // The earlier branch stays reachable.
      await session.dispatch(ReturnToTrail(observation));
      expect(session.state.displayed.coordinate, two);
      expect(session.state.frame!.readings['height']!.display, '12');
    },
  );
}
