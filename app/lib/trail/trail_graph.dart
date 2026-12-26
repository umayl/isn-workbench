import 'dart:convert';

import '../contracts/workbench.dart';

/// Read-only queries over a [TrailGraph]. The trail never runs ISN: every
/// answer here comes from recorded contexts and provenance.
extension TrailGraphQueries on TrailGraph {
  TrailNode get current => nodes[cursor]!;

  TrailNode? get root {
    for (final node in nodes.values) {
      if (node.parent == null) return node;
    }
    return null;
  }

  /// Nodes from [id] back to the root, newest first.
  Iterable<TrailNode> ancestry(TrailId id) sync* {
    for (TrailId? at = id; at != null;) {
      final node = nodes[at];
      if (node == null) return;
      yield node;
      at = node.parent;
    }
  }

  /// Children of [id] in append order.
  List<TrailNode> childrenOf(TrailId id) => [
    for (final node in nodes.values)
      if (node.parent == id) node,
  ];

  /// 1-based append order, the number shown on the trail.
  int ordinal(TrailId id) {
    var index = 0;
    for (final key in nodes.keys) {
      index++;
      if (key == id) return index;
    }
    throw ArgumentError.value(id, 'id', 'Not on the trail');
  }

  bool isAncestor(TrailId ancestor, TrailId of) =>
      ancestry(of).any((node) => node.id == ancestor);

  /// Every node after [id] on any branch.
  int descendantCount(TrailId id) {
    var count = 0;
    final pending = [id];
    while (pending.isNotEmpty) {
      for (final child in childrenOf(pending.removeLast())) {
        count++;
        pending.add(child.id);
      }
    }
    return count;
  }

  /// The model edit `UndoModelEdit` would revert (§77): the latest model
  /// edit on the cursor's ancestry that no later reverting edit on the same
  /// ancestry already reverted. Observations and reverting edits are never
  /// targets.
  TrailNode? get undoTarget {
    final reverted = <TrailId>{};
    for (final node in ancestry(cursor)) {
      if (node.reverts case final target?) reverted.add(target);
      if (node.kind == TrailKind.modelEdit && !reverted.contains(node.id)) {
        return node;
      }
    }
    return null;
  }

  /// The path shown as a line: root → [through] → its newest descendants,
  /// following [prefer] at any fork it names.
  List<TrailNode> line(
    TrailId through, {
    Map<TrailId, TrailId> prefer = const {},
  }) {
    final path = ancestry(through).toList().reversed.toList();
    var at = path.lastOrNull;
    while (at != null) {
      final children = childrenOf(at.id);
      if (children.isEmpty) break;
      final chosen = prefer[at.id];
      at = children.firstWhere(
        (child) => child.id == chosen,
        orElse: () => children.last,
      );
      path.add(at);
    }
    return path;
  }
}

final class TrailRejected implements Exception {
  TrailRejected(this.message);

  final String message;

  @override
  String toString() => 'TrailRejected: $message';
}

/// Checks that appending [node] keeps the trail's invariants. Throws
/// [TrailRejected] otherwise.
void checkAppend(StudyId study, TrailGraph? graph, TrailNode node) {
  void reject(String why) => throw TrailRejected('${node.id}: $why');
  if (node.id.isEmpty) reject('empty id');
  if (node.context.model.study != study) {
    reject('model belongs to ${node.context.model.study}, not $study');
  }
  if (graph == null || graph.nodes.isEmpty) {
    if (node.kind != TrailKind.initial || node.parent != null) {
      reject('the first node must be an initial node with no parent');
    }
    if (node.reverts != null) reject('an initial node reverts nothing');
    return;
  }
  if (graph.nodes.containsKey(node.id)) reject('id already on the trail');
  if (node.kind == TrailKind.initial) reject('the trail already has a root');
  if (node.parent != graph.cursor) {
    reject('parent ${node.parent} is not the cursor ${graph.cursor}');
  }
  final parent = graph.nodes[node.parent]!;
  final model = node.context.model;
  switch (node.kind) {
    case TrailKind.observation:
      if (!sameModel(model, parent.context.model)) {
        reject('an observation cannot change the model');
      }
      if (node.reverts != null) reject('an observation reverts nothing');
    case TrailKind.modelEdit || TrailKind.revertingEdit:
      final newest = graph.nodes.values
          .map((n) => n.context.model.id)
          .reduce((a, b) => a > b ? a : b);
      if (model.id <= newest) {
        reject('revision ${model.id} is not newer than $newest');
      }
      if (node.kind == TrailKind.modelEdit && node.reverts != null) {
        reject('a model edit reverts nothing; use a reverting edit');
      }
      if (node.kind == TrailKind.revertingEdit) {
        final target = graph.undoTarget;
        if (node.reverts == null || node.reverts != target?.id) {
          reject('reverts ${node.reverts}, but Undo targets ${target?.id}');
        }
        final before = graph.nodes[target!.parent]!.context.model;
        if (!sameContent(model, before)) {
          reject('a reverting edit must restore the model before ${target.id}');
        }
      }
    case TrailKind.initial:
      break;
  }
}

/// Same revision with the same content.
bool sameModel(ModelRevision a, ModelRevision b) =>
    a.id == b.id && a.study == b.study && sameContent(a, b);

/// Same source, inputs and imports, regardless of revision ID.
bool sameContent(ModelRevision a, ModelRevision b) =>
    a.source == b.source &&
    _mapEquals(a.inputs, b.inputs) &&
    a.imports.length == b.imports.length &&
    _importsKey(a.imports) == _importsKey(b.imports);

bool _mapEquals(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

String _importsKey(List<ImportArtifact> imports) => jsonEncode([
  for (final artifact in imports)
    [
      switch (artifact.source) {
        PinnedRepositoryFile(
          :final owner,
          :final repository,
          :final path,
          :final sha,
        ) =>
          ['repository', owner, repository, path, sha],
        LocalImportFile(:final name, :final contentId) => [
          'local',
          name,
          contentId,
        ],
      },
      artifact.destination.name,
      artifact.content,
    ],
]);

/// The root of a study opened from a site example (§79). Its context is the
/// immutable baseline; the first edit appends a child, so it forks.
TrailNode openedExampleRoot({
  required String example,
  required String revision,
  required TrailContext context,
  TrailId id = '1',
}) => (
  id: id,
  parent: null,
  kind: TrailKind.initial,
  context: context,
  reverts: null,
  label: 'Opened $example @ $revision',
  touched: const [],
);

/// The study a site link opens. The same pinned example, view, bindings and
/// exact coordinate key name the same study on reload.
StudyId siteStudyId({
  required String revision,
  required String path,
  required String view,
  required Map<String, String> inputs,
  required String coordinateKey,
}) {
  final bindings = [
    for (final key in inputs.keys.toList()..sort())
      '${Uri.encodeComponent(key)}=${Uri.encodeComponent(inputs[key]!)}',
  ].join('&');
  return 'example:$revision:${Uri.encodeComponent(path)}'
      ':${Uri.encodeComponent(view)}:${Uri.encodeComponent(coordinateKey)}:$bindings';
}

/// Whether a restored trail starts from [baseline]: the same model, view and
/// exact coordinate key. Its root is the baseline every later step forks from.
bool sameBaseline(TrailGraph graph, TrailContext baseline) {
  final root = graph.nodes.values.where((n) => n.parent == null).firstOrNull;
  if (root == null) return false;
  final (:model, :view, :coordinate) = root.context;
  final wantedView = baseline.view;
  return sameContent(model, baseline.model) &&
      coordinate.key == baseline.coordinate.key &&
      view.id == baseline.view.id &&
      view.source == wantedView.source &&
      view.query == wantedView.query &&
      _sameOptionalMap(view.spread, wantedView.spread) &&
      _sameOrigin(view.origin, wantedView.origin) &&
      _sameOffer(view.acceptedBindings, wantedView.acceptedBindings);
}

bool _sameOptionalMap(Map<String, String>? a, Map<String, String>? b) =>
    a == null ? b == null : b != null && _mapEquals(a, b);

bool _sameOrigin(ImportArtifact? a, ImportArtifact? b) =>
    a == null ? b == null : b != null && _importsKey([a]) == _importsKey([b]);

bool _sameOffer(OrbitOffer? a, OrbitOffer? b) {
  if (a == null || b == null) return a == null && b == null;
  if (a.id != b.id ||
      a.revision != b.revision ||
      a.view != b.view ||
      a.bindings.length != b.bindings.length) {
    return false;
  }
  for (var i = 0; i < a.bindings.length; i++) {
    final left = a.bindings[i];
    final right = b.bindings[i];
    if (left.name != right.name ||
        left.expression != right.expression ||
        left.rationale != right.rationale ||
        left.evidence.length != right.evidence.length) {
      return false;
    }
    for (var j = 0; j < left.evidence.length; j++) {
      if (left.evidence[j] != right.evidence[j]) return false;
    }
  }
  return true;
}
