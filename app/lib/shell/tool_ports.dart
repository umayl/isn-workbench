import 'dart:async';
import 'dart:convert';

import 'package:isn_core/isn_core.dart';

import '../contracts/workbench.dart';
import '../study/reading_notation.dart';

typedef _Json = Map<String, dynamic>;
typedef InstrumentTrace = ({List<List<SceneMark?>> paths, Set<int> gaps});

/// Interim shell adapters. Each is replaced at the composition root when
/// its owning package lands. Readings are always from the real worker.
final class ShellBridgeEngine implements StudyEngine {
  ShellBridgeEngine._(
    this._check,
    this._reading,
    this._scene,
    this._paths,
    this._readingQuery,
  );

  static Future<ShellBridgeEngine> open(
    String? module, {
    String readingQuery = 'height',
  }) async {
    final cores = <IsnCore>[];
    try {
      for (var i = 0; i < 4; i++) {
        cores.add(await IsnCore.open(module: module));
      }
      return ShellBridgeEngine._(
        cores[0],
        cores[1],
        cores[2],
        cores[3],
        readingQuery,
      );
    } catch (_) {
      await Future.wait(cores.map((core) => core.close()));
      rethrow;
    }
  }

  final IsnCore _check;
  final IsnCore _reading;
  final IsnCore _scene;
  final IsnCore _paths;
  final String _readingQuery;
  int _pathTicket = 0;

  Future<void> close() => Future.wait([
    _check.close(),
    _reading.close(),
    _scene.close(),
    _paths.close(),
  ]);

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) async {
    final check = _json(
      await _check.respond(
        jsonEncode({'source': draft.source, 'outline': true}),
      ),
      'isn_json',
    );
    return (
      generation: draft.generation,
      diagnostics: _diagnostics(
        check,
        'draft:${draft.generation}',
        draft.source,
      ),
      affected: null,
    );
  }

  @override
  Future<ReadFrame> read(ReadRequest request) async {
    final (:model, :view, :coordinate) = request.context;
    final doc = '${model.study}:${model.id}';
    final source = _program(request.context);
    String args(String program, String query) =>
        jsonEncode({'source': program, 'query': query, 'at': coordinate.key});
    final modelProgram = _modelProgram(model);
    final reading = _reading.respond(args(modelProgram, _readingQuery));
    final scene = _scene.scene(args(source, view.query));
    final json = _json(await reading, 'isn_json');
    final drawing = _json(await scene, 'visn_scene');
    final r = json['reading'] as _Json?;
    final value = r?['value'] as _Json?;
    final kind = switch (r?['kind']) {
      'value' => ReadingKind.value,
      'empty' || 'undefined' => ReadingKind.empty,
      'gap' || 'none' => ReadingKind.gap,
      'depends' || 'cases' || 'unknown' => ReadingKind.depends,
      'unfinished' => ReadingKind.unfinished,
      _ => ReadingKind.error,
    };
    return (
      request: request,
      marks: _marks(drawing, doc, source),
      readings: {
        _readingQuery: (
          kind: kind,
          display: readingNotation(value?['display'] as String? ?? ''),
          exact: value?['exact'] as bool?,
          from: null,
        ),
      },
      diagnostics: [
        ..._diagnostics(json, doc, modelProgram),
        ..._diagnostics(drawing, doc, source),
      ],
    );
  }

  Future<InstrumentTrace> trace(
    TrailContext context,
    List<String> queries,
    List<AxisCoordinate> coordinates,
  ) async {
    final ticket = ++_pathTicket;
    final source = _program(context);
    final doc = '${context.model.study}:${context.model.id}';
    final tracks = <List<SceneMark?>>[];
    final gaps = <int>{};
    const dropped = (paths: <List<SceneMark?>>[], gaps: <int>{});
    for (final (layer, query) in queries.indexed) {
      final track = <SceneMark?>[];
      for (final (index, at) in coordinates.indexed) {
        if (ticket != _pathTicket) return dropped;
        final answer = await _paths.scene(
          jsonEncode({'source': source, 'query': query, 'at': at.key}),
        );
        if (ticket != _pathTicket || answer is Dropped) return dropped;
        final scene = _json(answer, 'visn_scene');
        final mark = _marks(
          scene,
          doc,
          source,
        ).where((mark) => mark.drawn).firstOrNull;
        track.add(mark);
        if (layer == 2 && mark == null) {
          final probe = await _paths.respond(
            jsonEncode({
              'source': _modelProgram(context.model),
              'query': 'seen',
              'at': at.key,
            }),
          );
          if (ticket != _pathTicket || probe is Dropped) return dropped;
          final reading = _json(probe, 'isn_json')['reading'] as _Json?;
          if (reading?['kind'] == 'gap') gaps.add(index);
        }
      }
      tracks.add(List.unmodifiable(track));
    }
    return (
      paths: List<List<SceneMark?>>.unmodifiable(tracks),
      gaps: Set<int>.unmodifiable(gaps),
    );
  }

  String _program(TrailContext context) {
    final bindings = context.view.acceptedBindings?.bindings ?? const [];
    return [
      _modelProgram(context.model),
      context.view.source,
      for (final binding in bindings) '${binding.name}: ${binding.expression}',
    ].join('\n');
  }

  String _modelProgram(ModelRevision model) => [
    model.source,
    for (final binding in model.inputs.entries)
      '${binding.key}: ${binding.value}',
  ].join('\n');

  _Json _json(Answer answer, String key) {
    final text = switch (answer) {
      Responded(:final json) => json,
      Dropped() => throw const SupersededRead(),
      Unreadable(:final reason) => throw StateError(reason),
      Failed(:final message) => throw StateError(message),
    };
    final json = jsonDecode(text) as _Json;
    if (json[key] != 0) throw FormatException('Unsupported $key version');
    return json;
  }

  List<SceneMark> _marks(_Json json, String document, String source) {
    const keys = ['x', 'y', 'z', 'x2', 'y2', 'z2', 'size', 'fill', 'text'];
    final result = <SceneMark>[];
    for (final (index, row) in (json['marks'] as List).cast<_Json>().indexed) {
      final from = _range(row['from'] as _Json?, document, source);
      final positions = <String, double>{};
      final channels = <String, SourceRange>{};
      for (final key in keys) {
        final channel = row[key] as _Json;
        if (_range(channel['from'] as _Json?, document, source)
            case final range?) {
          channels[key] = range;
        }
        final number = (channel['value'] is _Json)
            ? (channel['value'] as _Json)['float'] as num?
            : null;
        if (number != null && number.isFinite) {
          positions[key] = number.toDouble();
        }
      }
      final fill = row['fill'] as _Json;
      num? component(String key) => (fill[key] as _Json?)?['float'] as num?;
      final rgb = switch ((component('r'), component('g'), component('b'))) {
        (final r?, final g?, final b?) when fill['kind'] == 'rgb' => (
          r: r.toDouble(),
          g: g.toDouble(),
          b: b.toDouble(),
        ),
        _ => null,
      };
      result.add((
        id: '$index',
        kind: MarkKind.values
            .where((mark) => mark.name == row['mark'])
            .firstOrNull,
        drawn: row['drawn'] as bool,
        positions: Map.unmodifiable(positions),
        size: positions['size'],
        fill: rgb,
        text: (row['text'] as _Json)['kind'] == 'text'
            ? (row['text'] as _Json)['text'] as String?
            : null,
        provenance: (
          mark: from,
          channels: Map.unmodifiable(channels),
          dependencies: null,
        ),
      ));
    }
    return List.unmodifiable(result);
  }

  List<StudyDiagnostic> _diagnostics(
    _Json json,
    String document,
    String source,
  ) => List.unmodifiable([
    for (final row in (json['diagnostics'] as List).cast<_Json>())
      (
        severity: DiagnosticSeverity.values.byName(row['severity'] as String),
        code: row['code'] as String,
        message: row['message'] as String,
        range: _range(
          (row['labels'] as List)
                  .cast<_Json>()
                  .where((label) => label['primary'] == true)
                  .firstOrNull?['span']
              as _Json?,
          document,
          source,
        ),
      ),
  ]);

  SourceRange? _range(_Json? span, String document, String source) {
    if (span == null || span['in'] != 'source') return null;
    final bytes = utf8.encode(source);
    int length(String key) =>
        utf8.decode(bytes.sublist(0, span[key] as int)).length;
    return (document: document, start: length('start'), end: length('end'));
  }
}

final class SupersededRead implements Exception {
  const SupersededRead();
}

final class TemporaryTrailStore implements TrailStore {
  final _graphs = <StudyId, TrailGraph>{};

  @override
  Future<TrailGraph?> restore(StudyId study) async => _graphs[study];

  @override
  Future<void> append(StudyId study, TrailNode node) async {
    final current = _graphs[study];
    if (node.parent != current?.cursor ||
        current?.nodes.containsKey(node.id) == true) {
      throw StateError('Trail append must extend the cursor');
    }
    _graphs[study] = (
      cursor: node.id,
      nodes: Map.unmodifiable({...?current?.nodes, node.id: node}),
    );
  }

  @override
  Future<void> moveCursor(StudyId study, TrailId node) async {
    final graph = _graphs[study]!;
    if (!graph.nodes.containsKey(node)) throw StateError('Unknown trail node');
    _graphs[study] = (cursor: node, nodes: graph.nodes);
  }
}

final class TemporaryPreferences implements PreferencesStore {
  WorkbenchPreferences _current = (
    theme: const BuiltInTheme(BuiltInScheme.dark),
    reduceMotion: false,
    commandBindings: const {},
  );
  final _changes = StreamController<WorkbenchPreferences>.broadcast();

  @override
  WorkbenchPreferences get current => _current;

  @override
  Stream<WorkbenchPreferences> get changes => _changes.stream;

  @override
  Future<void> save(WorkbenchPreferences preferences) async {
    _current = preferences;
    _changes.add(_current);
  }

  Future<void> close() => _changes.close();
}

final class TemporaryIntake implements IntakeService {
  @override
  Future<ImportPreview> previewImport(
    ImportRequest request,
    TrailContext study,
  ) {
    final file = request.localFile;
    if (file == null) {
      return Future.error(
        UnsupportedError('Repository intake is not connected yet.'),
      );
    }
    final ImportArtifact artifact = (
      source: LocalImportFile(file.name, file.name),
      destination: request.destination,
      content: file.content,
    );
    return Future<ImportPreview>.value((
      artifact: artifact,
      base: study.model.id,
      diagnostics: const <StudyDiagnostic>[],
    ));
  }

  @override
  Future<SolverPreview> previewSolver(SolveRequest request) =>
      Future.error(UnsupportedError('Solver preview is not connected yet.'));
}
