import '../contracts/workbench.dart';
import 'storage/trail_storage.dart';
import 'trail_codec.dart';
import 'trail_graph.dart';
import 'share_link.dart';

/// A [TrailStore] that keeps every study's whole graph and cursor in one
/// durable text, replaced atomically on each change. An append and its
/// resulting cursor are therefore one write; a return writes only the cursor
/// and never removes a node.
final class PersistentTrailStore implements TrailStore {
  PersistentTrailStore(this.storage);

  /// The platform's durable store: a file on desktop, `localStorage` on web.
  factory PersistentTrailStore.platform() =>
      PersistentTrailStore(TrailStorage.platform());

  final TrailStorage storage;
  final _graphs = <StudyId, TrailGraph?>{};
  final _queues = <StudyId, Future<void>>{};

  /// Installs a validated imported graph in one durable write. Never replaces
  /// an existing study, including one whose stored graph cannot be decoded.
  Future<void> installNew(StudyId study, TrailGraph graph) =>
      _serial(study, () async {
        validateSharedGraph(study, graph);
        if (await _load(study) != null) {
          throw TrailRejected('A trail already exists for $study');
        }
        await _save(study, (
          cursor: graph.cursor,
          nodes: Map.unmodifiable(graph.nodes),
        ));
      });

  @override
  Future<TrailGraph?> restore(StudyId study) =>
      _serial(study, () => _load(study));

  @override
  Future<void> append(StudyId study, TrailNode node) =>
      _serial(study, () async {
        final graph = await _load(study);
        checkAppend(study, graph, node);
        final touched = List<SourceRange>.unmodifiable(node.touched);
        final stored = (
          id: node.id,
          parent: node.parent,
          kind: node.kind,
          context: node.context,
          reverts: node.reverts,
          label: node.label,
          touched: touched,
        );
        await _save(study, (
          cursor: node.id,
          nodes: Map.unmodifiable({...?graph?.nodes, node.id: stored}),
        ));
      });

  @override
  Future<void> moveCursor(StudyId study, TrailId node) =>
      _serial(study, () async {
        final graph = await _load(study);
        if (graph == null || !graph.nodes.containsKey(node)) {
          throw TrailRejected('$node is not on the trail of $study');
        }
        if (graph.cursor == node) return;
        await _save(study, (cursor: node, nodes: graph.nodes));
      });

  Future<TrailGraph?> _load(StudyId study) async {
    if (_graphs.containsKey(study)) return _graphs[study];
    final text = await storage.read(study);
    final graph = text == null ? null : decodeTrail(study, text);
    return _graphs[study] = graph;
  }

  /// The cache changes only after the durable write succeeded.
  Future<void> _save(StudyId study, TrailGraph graph) async {
    await storage.write(study, encodeTrail(study, graph));
    _graphs[study] = graph;
  }

  Future<T> _serial<T>(StudyId study, Future<T> Function() work) {
    final result = (_queues[study] ?? Future.value()).then((_) => work());
    _queues[study] = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
