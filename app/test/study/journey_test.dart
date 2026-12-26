import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/shell/workbench_controller.dart';
import 'package:isn_workbench/study.dart';

import '../contracts/workbench_journey.dart';
import 'support.dart';

void main() {
  // The shared acceptance journey, read by the real engine rather than a test adapter.
  workbenchJourney((initial) async {
    final engine = await IsnStudyEngine.open(
      module: nativeBridge(),
      queries: const {'height': 'height({coordinate})'},
    );
    addTearDown(engine.close);
    return WorkbenchController.open(
      initial: initial,
      engine: engine,
      trail: _MemoryTrail(),
      editPause: Duration.zero,
    );
  });
}

final class _MemoryTrail implements TrailStore {
  final _graphs = <StudyId, TrailGraph>{};

  @override
  Future<TrailGraph?> restore(StudyId study) async => _graphs[study];

  @override
  Future<void> append(StudyId study, TrailNode node) async {
    final current = _graphs[study];
    _graphs[study] = (
      cursor: node.id,
      nodes: Map.unmodifiable({...?current?.nodes, node.id: node}),
    );
  }

  @override
  Future<void> moveCursor(StudyId study, TrailId node) async {
    final graph = _graphs[study]!;
    _graphs[study] = (cursor: node, nodes: graph.nodes);
  }
}
