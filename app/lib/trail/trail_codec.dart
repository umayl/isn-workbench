import 'dart:convert';

import '../contracts/workbench.dart';

/// Persisted trail format for explicit-coordinate semantics.
///
/// Models are stored once per revision and views once per distinct value, so
/// a long trail does not repeat the same source in every node. Node order is
/// append order.
const trailFormat = 'isn-trail';
const trailFormatVersion = 2;

final class TrailFormatException extends FormatException {
  TrailFormatException(super.message);
}

String encodeTrail(StudyId study, TrailGraph graph) {
  final models = <String, Object?>{};
  final modelText = <String, String>{};
  final views = <Object?>[];
  final viewIndex = <String, int>{};
  final nodes = <Object?>[];
  for (final node in graph.nodes.values) {
    final model = node.context.model;
    final modelJson = _model(model);
    final key = '${model.id}';
    final text = jsonEncode(modelJson);
    if (modelText.putIfAbsent(key, () => text) != text) {
      throw StateError('Revision ${model.id} has two different contents');
    }
    models[key] = modelJson;
    final viewJson = _view(node.context.view);
    final index = viewIndex.putIfAbsent(jsonEncode(viewJson), () {
      views.add(viewJson);
      return views.length - 1;
    });
    nodes.add({
      'id': node.id,
      'parent': node.parent,
      'kind': node.kind.name,
      'model': model.id,
      'view': index,
      'coordinate': _coordinate(node.context.coordinate),
      'reverts': node.reverts,
      'label': node.label,
      'touched': [for (final range in node.touched) _range(range)],
    });
  }
  return jsonEncode({
    'format': trailFormat,
    'version': trailFormatVersion,
    'study': study,
    'cursor': graph.cursor,
    'models': models,
    'views': views,
    'nodes': nodes,
  });
}

TrailGraph decodeTrail(StudyId study, String text) {
  try {
    return _decode(study, jsonDecode(text));
  } on TrailFormatException {
    rethrow;
  } on FormatException catch (error) {
    throw TrailFormatException('Trail is not readable JSON: ${error.message}');
  } on TypeError catch (error) {
    throw TrailFormatException('Trail has a malformed field: $error');
  } on ArgumentError catch (error) {
    throw TrailFormatException('Trail has an unknown value: ${error.message}');
  }
}

TrailGraph _decode(StudyId study, Object? decoded) {
  final json = _map(decoded, 'trail');
  if (json['format'] != trailFormat) {
    throw TrailFormatException('Not an ISN trail');
  }
  if (json['version'] != trailFormatVersion) {
    throw TrailFormatException('Unsupported trail version ${json['version']}');
  }
  if (json['study'] != study) {
    throw TrailFormatException('Trail belongs to ${json['study']}, not $study');
  }
  final models = <int, ModelRevision>{
    for (final MapEntry(:key, :value) in _map(json['models'], 'models').entries)
      int.parse(key): _readModel(value),
  };
  final views = [
    for (final view in _list(json['views'], 'views')) _readView(view),
  ];
  final nodes = <TrailId, TrailNode>{};
  for (final raw in _list(json['nodes'], 'nodes')) {
    final node = _map(raw, 'node');
    final id = node['id'] as String;
    final model = models[node['model']];
    final viewAt = node['view'];
    if (model == null ||
        viewAt is! int ||
        viewAt < 0 ||
        viewAt >= views.length) {
      throw TrailFormatException('Node $id has a missing context');
    }
    if (nodes.containsKey(id)) {
      throw TrailFormatException('Node $id appears twice');
    }
    nodes[id] = (
      id: id,
      parent: node['parent'] as String?,
      kind: TrailKind.values.byName(node['kind'] as String),
      context: (
        model: model,
        view: views[viewAt],
        coordinate: _readCoordinate(node['coordinate']),
      ),
      reverts: node['reverts'] as String?,
      label: node['label'] as String,
      touched: List<SourceRange>.unmodifiable([
        for (final range in _list(node['touched'], 'touched'))
          _readRange(range),
      ]),
    );
  }
  final cursor = json['cursor'];
  if (cursor is! String || !nodes.containsKey(cursor)) {
    throw TrailFormatException('Trail cursor $cursor is not a node');
  }
  return (cursor: cursor, nodes: Map.unmodifiable(nodes));
}

Map<String, Object?> _model(ModelRevision model) => {
  'study': model.study,
  'id': model.id,
  'source': model.source,
  'inputs': model.inputs,
  'imports': [for (final artifact in model.imports) _artifact(artifact)],
};

ModelRevision _readModel(Object? raw) {
  final json = _map(raw, 'model');
  return (
    study: json['study'] as String,
    id: json['id'] as int,
    source: json['source'] as String,
    inputs: Map<String, String>.unmodifiable(
      _map(json['inputs'], 'inputs').cast<String, String>(),
    ),
    imports: List<ImportArtifact>.unmodifiable([
      for (final artifact in _list(json['imports'], 'imports'))
        _readArtifact(artifact),
    ]),
  );
}

Map<String, Object?> _view(ViewState view) => {
  'id': view.id,
  'label': view.label,
  'source': view.source,
  'query': view.query,
  'spread': ?view.spread,
  'origin': view.origin == null ? null : _artifact(view.origin!),
  'acceptedBindings': view.acceptedBindings == null
      ? null
      : _offer(view.acceptedBindings!),
};

ViewState _readView(Object? raw) {
  final json = _map(raw, 'view');
  return (
    id: json['id'] as String,
    label: json['label'] as String,
    source: json['source'] as String,
    query: json['query'] as String,
    origin: json['origin'] == null ? null : _readArtifact(json['origin']),
    spread: (json['spread'] as Map?)?.cast<String, String>(),
    acceptedBindings: json['acceptedBindings'] == null
        ? null
        : _readOffer(json['acceptedBindings']),
  );
}

Map<String, Object?> _offer(OrbitOffer offer) => {
  'id': offer.id,
  'revision': offer.revision,
  'view': offer.view,
  'bindings': [
    for (final binding in offer.bindings)
      {
        'name': binding.name,
        'expression': binding.expression,
        'rationale': binding.rationale,
        'evidence': [for (final range in binding.evidence) _range(range)],
      },
  ],
};

OrbitOffer _readOffer(Object? raw) {
  final json = _map(raw, 'offer');
  return (
    id: json['id'] as String,
    revision: json['revision'] as int,
    view: json['view'] as String,
    bindings: List<OrbitBinding>.unmodifiable([
      for (final binding in _list(json['bindings'], 'bindings'))
        _readBinding(binding),
    ]),
  );
}

OrbitBinding _readBinding(Object? raw) {
  final json = _map(raw, 'binding');
  return (
    name: json['name'] as String,
    expression: json['expression'] as String,
    rationale: json['rationale'] as String,
    evidence: List<SourceRange>.unmodifiable([
      for (final range in _list(json['evidence'], 'evidence'))
        _readRange(range),
    ]),
  );
}

Map<String, Object?> _artifact(ImportArtifact artifact) => {
  'source': switch (artifact.source) {
    PinnedRepositoryFile(
      :final owner,
      :final repository,
      :final path,
      :final sha,
    ) =>
      {
        'kind': 'repository',
        'owner': owner,
        'repository': repository,
        'path': path,
        'sha': sha,
      },
    LocalImportFile(:final name, :final contentId) => {
      'kind': 'local',
      'name': name,
      'contentId': contentId,
    },
  },
  'destination': artifact.destination.name,
  'content': artifact.content,
};

ImportArtifact _readArtifact(Object? raw) {
  final json = _map(raw, 'artifact');
  final source = _map(json['source'], 'import source');
  return (
    source: switch (source['kind']) {
      'repository' => PinnedRepositoryFile(
        source['owner'] as String,
        source['repository'] as String,
        source['path'] as String,
        source['sha'] as String,
      ),
      'local' => LocalImportFile(
        source['name'] as String,
        source['contentId'] as String,
      ),
      final kind => throw TrailFormatException('Unknown import source $kind'),
    },
    destination: ImportDestination.values.byName(json['destination'] as String),
    content: json['content'] as String,
  );
}

Map<String, Object?> _coordinate(AxisCoordinate coordinate) => {
  'key': coordinate.key,
  'display': coordinate.display,
  // JSON has no infinities or NaN; keep them as text so nothing is lost.
  'number': switch (coordinate.number) {
    null => null,
    final n when n.isFinite => n,
    final n => n.toString(),
  },
};

AxisCoordinate _readCoordinate(Object? raw) {
  final json = _map(raw, 'coordinate');
  return (
    key: json['key'] as String,
    display: json['display'] as String,
    number: switch (json['number']) {
      null => null,
      final num n => n.toDouble(),
      final String text => double.parse(text),
      final other => throw TrailFormatException('Bad coordinate $other'),
    },
  );
}

Map<String, Object?> _range(SourceRange range) => {
  'document': range.document,
  'start': range.start,
  'end': range.end,
};

SourceRange _readRange(Object? raw) {
  final json = _map(raw, 'range');
  return (
    document: json['document'] as String,
    start: json['start'] as int,
    end: json['end'] as int,
  );
}

Map<String, Object?> _map(Object? raw, String what) =>
    raw is Map<String, Object?>
    ? raw
    : throw TrailFormatException('Expected an object for $what');

List<Object?> _list(Object? raw, String what) =>
    raw is List ? raw : throw TrailFormatException('Expected a list for $what');
