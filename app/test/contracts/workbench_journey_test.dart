import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/shell/workbench_controller.dart';
import 'package:isn_workbench/study/reading_notation.dart';

import 'workbench_journey.dart';

void main() {
  // Swap the port adapters for the owning packages' implementations as they land.
  workbenchJourney((initial) async {
    final library = Platform.isWindows
        ? 'isn_bridge.dll'
        : Platform.isMacOS
        ? 'libisn_bridge.dylib'
        : 'libisn_bridge.so';
    final module = Directory.current.uri
        .resolve('../packages/isn_core/build/$library')
        .toFilePath();
    final core = await IsnCore.open(module: module);
    addTearDown(core.close);
    return WorkbenchController.open(
      initial: initial,
      engine: _NativeJourneyEngine(core),
      trail: _JourneyTrailStore(),
      editPause: Duration.zero,
    );
  });
}

typedef _Json = Map<String, dynamic>;

final class _NativeJourneyEngine implements StudyEngine {
  _NativeJourneyEngine(this.core);

  final IsnCore core;

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) async {
    final answer = await core.respond(
      jsonEncode({'source': draft.source, 'outline': true}),
    );
    final json = _decode(answer, 'isn_json');
    return (
      generation: draft.generation,
      diagnostics: _diagnostics(
        json,
        'draft:${draft.generation}',
        draft.source,
      ),
      affected: null,
    );
  }

  @override
  Future<ReadFrame> read(ReadRequest request) async {
    final (:model, :view, :coordinate) = request.context;
    final document = '${model.study}:${model.id}';
    final source = '${model.source}\n${view.source}';
    final args = {'source': source, 'at': coordinate.key};
    final reading = _decode(
      await core.respond(jsonEncode({...args, 'query': 'height'})),
      'isn_json',
    );
    final scene = _decode(
      await core.scene(jsonEncode({...args, 'query': view.query})),
      'visn_scene',
    );
    final value = (reading['reading'] as _Json)['value'] as _Json;
    final marks = (scene['marks'] as List).cast<_Json>();
    return (
      request: request,
      marks: [
        for (final (index, mark) in marks.indexed)
          (
            id: '$index',
            kind: MarkKind.values.byName(mark['mark'] as String),
            drawn: mark['drawn'] as bool,
            positions: {
              for (final axis in ['x', 'y'])
                axis: ((mark[axis]['value'] as _Json)['float'] as num)
                    .toDouble(),
            },
            size: null,
            fill: null,
            text: null,
            provenance: (
              mark: _range(mark['from'] as _Json?, document, source),
              channels: {
                for (final axis in ['x', 'y'])
                  axis: _range(mark[axis]['from'] as _Json?, document, source)!,
              },
              dependencies: null,
            ),
          ),
      ],
      readings: {
        'height': (
          kind: ReadingKind.value,
          display: readingNotation(value['display'] as String),
          exact: value['exact'] as bool,
          from: null,
        ),
      },
      diagnostics: [
        ..._diagnostics(reading, document, source),
        ..._diagnostics(scene, document, source),
      ],
    );
  }

  _Json _decode(Answer answer, String key) {
    expect(answer, isA<Responded>());
    final json = jsonDecode((answer as Responded).json) as _Json;
    expect(json[key], 0);
    return json;
  }

  List<StudyDiagnostic> _diagnostics(
    _Json json,
    String document,
    String source,
  ) {
    return [
      for (final diagnostic in (json['diagnostics'] as List).cast<_Json>())
        (
          severity: DiagnosticSeverity.values.byName(
            diagnostic['severity'] as String,
          ),
          code: diagnostic['code'] as String,
          message: diagnostic['message'] as String,
          range: _range(
            (diagnostic['labels'] as List)
                    .cast<_Json>()
                    .where((label) => label['primary'] == true)
                    .firstOrNull?['span']
                as _Json?,
            document,
            source,
          ),
        ),
    ];
  }

  SourceRange? _range(_Json? span, String document, String source) {
    if (span == null || span['in'] != 'source') return null;
    final bytes = utf8.encode(source);
    int length(String key) =>
        utf8.decode(bytes.sublist(0, span[key] as int)).length;
    return (document: document, start: length('start'), end: length('end'));
  }
}

final class _JourneyTrailStore implements TrailStore {
  final _graphs = <StudyId, TrailGraph>{};

  @override
  Future<TrailGraph?> restore(StudyId study) async => _graphs[study];

  @override
  Future<void> append(StudyId study, TrailNode node) async {
    final current = _graphs[study];
    expect(node.parent, current?.cursor);
    expect(current?.nodes.containsKey(node.id), isNot(true));
    _graphs[study] = (
      cursor: node.id,
      nodes: Map.unmodifiable({...?current?.nodes, node.id: node}),
    );
  }

  @override
  Future<void> moveCursor(StudyId study, TrailId node) async {
    final graph = _graphs[study]!;
    expect(graph.nodes, contains(node));
    _graphs[study] = (cursor: node, nodes: graph.nodes);
  }
}
