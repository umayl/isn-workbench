import 'dart:convert';

import 'package:archive/archive.dart';

import '../contracts/workbench.dart';
import 'trail_codec.dart';
import 'trail_graph.dart';

/// A link is private to the fragment; the web server never receives it.
const _fragmentKey = 'isn-share';
const _shareVersion = 1;
const maxShareUrlLength = 8192;
const _maxUncompressedBytes = 4 * 1024 * 1024;

enum ShareScope { moment, trail }

final class ShareLinkException implements Exception {
  const ShareLinkException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// [active] is separate from the graph: scrubbing is not a trail decision.
typedef SharedTrail = ({
  ShareScope scope,
  StudyId study,
  TrailGraph graph,
  TrailContext active,
  String readingQuery,
  List<String> alsoRead,
  Map<String, String> queries,
});

/// Creates a compressed, self-contained link. Too-long links must be offered
/// as a file instead, rather than producing a link likely to be truncated.
Uri createShareLink({
  required Uri base,
  required StudyId study,
  required TrailGraph graph,
  required TrailContext active,
  required ShareScope scope,
  required String readingQuery,
  List<String> alsoRead = const [],
  Map<String, String> queries = const {},
}) {
  final payload = encodeSharedPayload((
    scope: scope,
    study: study,
    graph: graph,
    active: active,
    readingQuery: readingQuery,
    alsoRead: alsoRead,
    queries: queries,
  ));
  final bytes = utf8.encode(payload);
  if (bytes.length > _maxUncompressedBytes) {
    throw const ShareLinkException(
      'This trail is too large for a link. Save a trail file instead.',
    );
  }
  final encoded = base64Url
      .encode(const ZLibEncoder().encodeBytes(bytes))
      .replaceAll('=', '');
  final result = base.replace(query: '', fragment: '$_fragmentKey=$encoded');
  if (result.toString().length > maxShareUrlLength) {
    throw const ShareLinkException(
      'This link is too long. Save a trail file instead.',
    );
  }
  return result;
}

/// Exact metadata shared by the link and the workbench's trail document.
String encodeSharedPayload(SharedTrail shared) {
  final (:scope, :study, :graph, :active, :readingQuery, :alsoRead, :queries) =
      shared;
  if (readingQuery.trim().isEmpty ||
      alsoRead.any((name) => name.trim().isEmpty) ||
      queries.entries.any((e) => e.key.isEmpty || e.value.trim().isEmpty)) {
    throw const ShareLinkException('The study has no valid reading query.');
  }
  validateSharedGraph(study, graph);
  if (active.model.study != study ||
      !sameModel(active.model, graph.nodes[graph.cursor]!.context.model)) {
    throw const ShareLinkException(
      'The displayed model is not at the trail cursor.',
    );
  }
  final atCursor = graph.nodes[graph.cursor]!.context;
  final comparable = (
    model: atCursor.model,
    view: atCursor.view,
    coordinate: active.coordinate,
  );
  if (active.view.label != atCursor.view.label ||
      !sameBaseline(_momentGraph(active), comparable)) {
    throw const ShareLinkException(
      'Choose the previewed view before sharing it.',
    );
  }
  final moment = _momentGraph(active);
  final selected = scope == ShareScope.moment ? moment : graph;
  return jsonEncode({
    'version': _shareVersion,
    'scope': scope.name,
    'study': study,
    'trail': encodeTrail(study, selected),
    'active': encodeTrail(study, moment),
    'readingQuery': readingQuery,
    'alsoRead': alsoRead,
    'queries': queries,
  });
}

/// Returns null for ordinary URLs, but reports malformed or unsupported
/// share links explicitly rather than opening an unrelated default study.
SharedTrail? readShareLink(Uri uri) {
  final fragment = uri.fragment;
  if (fragment == _fragmentKey) {
    throw const ShareLinkException('This share link is malformed.');
  }
  if (!fragment.startsWith('$_fragmentKey=')) return null;
  if (uri.toString().length > maxShareUrlLength) {
    throw const ShareLinkException('This share link is too long.');
  }
  try {
    final token = fragment.substring(_fragmentKey.length + 1);
    if (token.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(token)) {
      throw const ShareLinkException('This share link is malformed.');
    }
    final compressed = base64Url.decode(base64Url.normalize(token));
    final bytes = const ZLibDecoder().decodeBytes(
      compressed,
      verify: true,
      throwOnError: true,
      maxOutputSize: _maxUncompressedBytes,
    );
    return decodeSharedPayload(utf8.decode(bytes));
  } on ShareLinkException {
    rethrow;
  } on Object {
    throw const ShareLinkException(
      'This share link is damaged or unsupported.',
    );
  }
}

SharedTrail decodeSharedPayload(String payload) {
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, dynamic>) {
      throw const ShareLinkException('This share link is malformed.');
    }
    if (decoded['version'] != _shareVersion) {
      throw ShareLinkException(
        'Unsupported share link version ${decoded['version']}.',
      );
    }
    const fields = {
      'version',
      'scope',
      'study',
      'trail',
      'active',
      'readingQuery',
      'alsoRead',
      'queries',
    };
    if (decoded.keys.any((key) => !fields.contains(key))) {
      throw const ShareLinkException(
        'The share link contains unsupported information.',
      );
    }
    final scope = ShareScope.values.byName(decoded['scope'] as String);
    final study = decoded['study'] as String;
    final readingQuery = decoded['readingQuery'] as String;
    final alsoRead = List<String>.unmodifiable(
      (decoded['alsoRead'] as List).cast<String>(),
    );
    final queries = Map<String, String>.unmodifiable(
      (decoded['queries'] as Map).cast<String, String>(),
    );
    if (study.isEmpty) {
      throw const ShareLinkException('This share link has no study.');
    }
    if (readingQuery.trim().isEmpty ||
        alsoRead.any((name) => name.trim().isEmpty) ||
        queries.entries.any((e) => e.key.isEmpty || e.value.trim().isEmpty)) {
      throw const ShareLinkException(
        'The share link has no valid reading query.',
      );
    }
    final rawGraph = decoded['trail'] as String;
    final rawMoment = decoded['active'] as String;
    final graph = decodeTrail(study, rawGraph);
    final moment = decodeTrail(study, rawMoment);
    if (jsonEncode(jsonDecode(rawGraph)) != encodeTrail(study, graph) ||
        jsonEncode(jsonDecode(rawMoment)) != encodeTrail(study, moment)) {
      throw const ShareLinkException(
        'The shared trail contains unsupported or unreferenced information.',
      );
    }
    validateSharedGraph(study, graph);
    validateSharedGraph(study, moment);
    if (moment.nodes.length != 1 ||
        !sameModel(
          moment.nodes[moment.cursor]!.context.model,
          graph.nodes[graph.cursor]!.context.model,
        )) {
      throw const ShareLinkException(
        'The shared moment does not match the trail cursor.',
      );
    }
    if (scope == ShareScope.moment && graph.nodes.length != 1) {
      throw const ShareLinkException(
        'A moment link cannot contain a full trail.',
      );
    }
    final atCursor = graph.nodes[graph.cursor]!.context;
    final active = moment.nodes[moment.cursor]!.context;
    if (active.view.label != atCursor.view.label ||
        !sameBaseline(moment, (
          model: atCursor.model,
          view: atCursor.view,
          coordinate: active.coordinate,
        ))) {
      throw const ShareLinkException(
        'The shared view does not match the trail cursor.',
      );
    }
    return (
      scope: scope,
      study: study,
      graph: graph,
      active: active,
      readingQuery: readingQuery,
      alsoRead: alsoRead,
      queries: queries,
    );
  } on ShareLinkException {
    rethrow;
  } on Object {
    throw const ShareLinkException(
      'This share link is damaged or unsupported.',
    );
  }
}

TrailGraph _momentGraph(TrailContext active) {
  final TrailNode root = (
    id: '1',
    parent: null,
    kind: TrailKind.initial,
    context: active,
    reverts: null,
    label: 'Shared moment',
    touched: const [],
  );
  return (cursor: root.id, nodes: {root.id: root});
}

/// Replay the append checks against each node's recorded parent, retaining
/// previously visited branches so revisions remain globally monotonic.
void validateSharedGraph(StudyId study, TrailGraph graph) {
  if (study.isEmpty || !graph.nodes.containsKey(graph.cursor)) {
    throw const ShareLinkException('The trail has no valid cursor.');
  }
  final prior = <TrailId, TrailNode>{};
  try {
    for (final entry in graph.nodes.entries) {
      final node = entry.value;
      if (entry.key != node.id ||
          (prior.isNotEmpty && !prior.containsKey(node.parent))) {
        throw const ShareLinkException(
          'The trail has a missing or invalid parent.',
        );
      }
      final TrailGraph? before = prior.isEmpty
          ? null
          : (cursor: node.parent!, nodes: Map.unmodifiable(prior));
      checkAppend(study, before, node);
      prior[node.id] = node;
    }
  } on TrailRejected catch (error) {
    throw ShareLinkException('Invalid trail: ${error.message}');
  }
}
