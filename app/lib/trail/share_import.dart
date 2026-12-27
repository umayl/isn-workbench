import '../contracts/workbench.dart';
import 'share_link.dart';

/// Rehomes a shared graph in a new study without changing its decisions,
/// source, import artifacts, revision numbers, or exact coordinates.
SharedTrail rehomeSharedTrail(SharedTrail shared, StudyId study) {
  if (study.isEmpty || study == shared.study) {
    throw const ShareLinkException(
      'A shared trail needs a new study identity.',
    );
  }
  final old = shared.study;
  final models = <int, ModelRevision>{};
  final modelDocuments = {
    for (final node in shared.graph.nodes.values)
      '$old:${node.context.model.id}',
  };
  final viewDocuments = {
    for (final node in shared.graph.nodes.values)
      if (node.context.view.origin == null) '$old:view:${node.context.view.id}',
  };
  SourceRange range(SourceRange value) {
    final document = value.document;
    final isStudyDocument =
        modelDocuments.contains(document) ||
        viewDocuments.contains(document) ||
        modelDocuments.any((model) => document.startsWith('$model:input:'));
    return (
      document: isStudyDocument
          ? '$study${document.substring(old.length)}'
          : document,
      start: value.start,
      end: value.end,
    );
  }

  ViewState view(ViewState value) {
    final offer = value.acceptedBindings;
    return (
      id: value.id,
      label: value.label,
      source: value.source,
      query: value.query,
      spread: value.spread,
      origin: value.origin,
      acceptedBindings: offer == null
          ? null
          : (
              id: offer.id,
              revision: offer.revision,
              view: offer.view,
              bindings: List<OrbitBinding>.unmodifiable([
                for (final binding in offer.bindings)
                  (
                    name: binding.name,
                    expression: binding.expression,
                    rationale: binding.rationale,
                    evidence: List<SourceRange>.unmodifiable(
                      binding.evidence.map(range),
                    ),
                  ),
              ]),
            ),
    );
  }

  TrailContext context(TrailContext value) => (
    model: models.putIfAbsent(
      value.model.id,
      () => (
        study: study,
        id: value.model.id,
        source: value.model.source,
        inputs: Map.unmodifiable(value.model.inputs),
        imports: List.unmodifiable(value.model.imports),
      ),
    ),
    view: view(value.view),
    coordinate: value.coordinate,
  );

  final nodes = <TrailId, TrailNode>{};
  for (final node in shared.graph.nodes.values) {
    nodes[node.id] = (
      id: node.id,
      parent: node.parent,
      kind: node.kind,
      context: context(node.context),
      reverts: node.reverts,
      label: node.label,
      touched: List<SourceRange>.unmodifiable(node.touched.map(range)),
    );
  }
  final graph = (
    cursor: shared.graph.cursor,
    nodes: Map<TrailId, TrailNode>.unmodifiable(nodes),
  );
  validateSharedGraph(study, graph);
  return (
    scope: shared.scope,
    study: study,
    graph: graph,
    active: context(shared.active),
    readingQuery: shared.readingQuery,
    alsoRead: shared.alsoRead,
    queries: shared.queries,
  );
}
