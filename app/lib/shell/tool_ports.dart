import 'dart:async';
import 'dart:convert';

import 'package:isn_core/isn_core.dart';

import '../canvas/scope_arc.dart';
import '../contracts/workbench.dart';
import '../intake/intake_issue.dart';
import '../intake/intake_service.dart';
import '../intake/layers.dart';
import '../study/coordinate_query.dart';
import '../study/engine.dart';
import '../study/reading_notation.dart';

typedef _Json = Map<String, dynamic>;
typedef InstrumentTrace = ({
  List<List<SceneMark?>> paths,
  Set<int> gaps,
  Set<int> hiddenGuide,
  List<ScopeArc> scopes,
});
typedef _ScopeDefinition = ({
  String stream,
  int line,
  int byteStart,
  ScopeBounds bounds,
});

/// One reading of a stream at [t], as the core answered it: [value] is the
/// core's float, [line] the 1-based source line that won, [gap] a written gap.
typedef StreamSample = ({double t, double? value, int? line, bool gap});

/// Interim shell adapters. Each is replaced at the composition root when
/// its owning package lands. Readings are always from the real worker.
final class ShellBridgeEngine implements StudyEngine {
  ShellBridgeEngine._(
    this._check,
    this._reading,
    this._scene,
    this._paths,
    this._readingQuery,
    this._alsoRead,
    this._queries,
    this._module,
  );

  static Future<ShellBridgeEngine> open(
    String? module, {
    String readingQuery = 'drop',
    List<String> alsoRead = const [],
    Map<String, String> queries = const {},
  }) async {
    // Opened at once on one compilation; the first ready reads.
    final [reading, check, scene, paths] = await IsnCore.openAll(
      4,
      module: module,
    );
    return ShellBridgeEngine._(
      check,
      reading,
      scene,
      paths,
      readingQuery,
      alsoRead,
      Map.unmodifiable(queries),
      module,
    );
  }

  final IsnCore _check;
  final IsnCore _reading;
  final IsnCore _scene;
  final IsnCore _paths;
  final String _readingQuery;
  final List<String> _alsoRead;
  final Map<String, String> _queries;
  final String? _module;
  Future<IsnStudyEngine>? _layeredEngine;
  Future<IsnStudyEngine> get _live => _layeredEngine ??= IsnStudyEngine.open(
    module: _module,
    queries: {
      _readingQuery: _queries[_readingQuery] ?? _readingQuery,
      for (final name in _alsoRead) name: _queries[name] ?? name,
      ..._queries,
    },
  );
  int _pathTicket = 0;
  int _readTicket = 0;

  Future<void> close() => Future.wait([
    _check.close(),
    _reading.close(),
    _scene.close(),
    _paths.close(),
    if (_layeredEngine case final engine?) engine.then((e) => e.close()),
  ]);

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) async {
    if (base.imports.isNotEmpty) {
      return (await _live).validate(base, draft);
    }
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
    if (request.context.model.imports.isNotEmpty) {
      try {
        final selected = {
          _readingQuery: _queries[_readingQuery] ?? _readingQuery,
          for (final name in _alsoRead) name: _queries[name] ?? name,
        };
        final frame = await (await _live).readWithQueries(
          request,
          selected,
          includeUnlisted: selected.keys.toSet(),
        );
        final readings = frame.readings;
        return (
          request: frame.request,
          marks: frame.marks,
          readings: Map<String, ReadingValue>.unmodifiable({
            for (final name in selected.keys) name: ?readings[name],
          }),
          diagnostics: frame.diagnostics,
        );
      } on StudySuperseded {
        throw const SupersededRead();
      }
    }
    final ticket = ++_readTicket;
    final (:model, :view, :coordinate) = request.context;
    final doc = '${model.study}:${model.id}';
    final source = _program(request.context);
    String args(String program, String query) => jsonEncode({
      'source': program,
      'query': coordinateQuery(_queries[query] ?? query, coordinate.key),
      'at': coordinate.key,
    });
    final modelProgram = _modelProgram(model);
    final reading = _reading.respond(args(modelProgram, _readingQuery));
    final scene = _scene.scene(args(source, view.query));
    final json = _json(await reading, 'isn_json');
    final drawing = _json(await scene, 'visn_scene');
    if (ticket != _readTicket) throw const SupersededRead();
    // Further streams read after the first, on the same worker, so neither
    // supersedes the other.
    final also = <String, ReadingValue>{};
    for (final stream in _alsoRead) {
      if (stream == _readingQuery) continue;
      final answer = _json(
        await _reading.respond(args(modelProgram, stream)),
        'isn_json',
      );
      if (ticket != _readTicket) throw const SupersededRead();
      if (answer['reading'] != null) {
        also[stream] = _readingOf(answer, model, doc);
      }
    }
    return (
      request: request,
      marks: _marks(drawing, doc, source),
      readings: {_readingQuery: _readingOf(json, model, doc), ...also},
      diagnostics: [
        ..._diagnostics(json, doc, modelProgram),
        ..._diagnostics(drawing, doc, source),
      ],
    );
  }

  ReadingValue _readingOf(_Json json, ModelRevision model, String doc) {
    final r = json['reading'] as _Json?;
    final value = r?['value'] as _Json?;
    return (
      kind: switch (r?['kind']) {
        'value' => ReadingKind.value,
        'empty' || 'undefined' => ReadingKind.empty,
        'gap' || 'none' => ReadingKind.gap,
        'depends' || 'cases' || 'unknown' => ReadingKind.depends,
        'unfinished' => ReadingKind.unfinished,
        _ => ReadingKind.error,
      },
      display: readingNotation(value?['display'] as String? ?? ''),
      exact: value?['exact'] as bool?,
      key: value?['key'] as String?,
      from: _readingRange(r?['from'] as _Json?, model.source, doc),
    );
  }

  SourceRange? _readingRange(_Json? span, String source, String document) {
    if (span == null) return null;
    final start = span['start'];
    final end = span['end'];
    final bytes = utf8.encode(source);
    if (start is! int ||
        end is! int ||
        start < 0 ||
        end < start ||
        end > bytes.length) {
      return null;
    }
    try {
      return (
        document: document,
        start: utf8.decode(bytes.sublist(0, start)).length,
        end: utf8.decode(bytes.sublist(0, end)).length,
      );
    } on FormatException {
      return null;
    }
  }

  /// Reads each of [streams] at each coordinate. Every value is the core's.
  /// Throws [FormatException] when a sample coordinate has no finite projection.
  Future<Map<String, List<StreamSample>>?> sample(
    ModelRevision model,
    List<String> streams,
    List<AxisCoordinate> coordinates,
  ) async {
    final ticket = ++_pathTicket;
    final program = await _layeredModel(model);
    final out = <String, List<StreamSample>>{};
    final projections = List<double?>.filled(coordinates.length, null);
    for (final stream in streams) {
      final samples = <StreamSample>[];
      for (final (index, at) in coordinates.indexed) {
        if (ticket != _pathTicket) return null;
        var position = projections[index] ?? at.number;
        if (position == null) {
          final answer = await _paths.respond(
            jsonEncode({'source': program, 'query': at.key, 'at': '0'}),
          );
          if (ticket != _pathTicket || answer is Dropped) return null;
          final reading = _json(answer, 'isn_json')['reading'] as _Json?;
          final value = reading?['value'] as _Json?;
          if (reading?['kind'] == 'value' && value?['type'] == 'number') {
            position = (value?['float'] as num?)?.toDouble();
          }
        }
        if (position == null || !position.isFinite) {
          throw FormatException('Coordinate has no finite projection', at.key);
        }
        projections[index] = position;
        final answer = await _paths.respond(
          jsonEncode({
            'source': program,
            'query': coordinateQuery(_queries[stream] ?? stream, at.key),
            'at': at.key,
          }),
        );
        if (ticket != _pathTicket || answer is Dropped) return null;
        final r = _json(answer, 'isn_json')['reading'] as _Json?;
        final value = r?['value'] as _Json?;
        samples.add((
          t: position,
          value: r?['kind'] == 'value'
              ? (value?['float'] as num?)?.toDouble()
              : null,
          line: switch (r?['from']) {
            {'line': final int line} => line,
            _ => null,
          },
          gap: r?['kind'] == 'gap' || r?['kind'] == 'none',
        ));
      }
      out[stream] = List.unmodifiable(samples);
    }
    return out;
  }

  Future<InstrumentTrace> trace(
    TrailContext context,
    List<String> queries,
    List<AxisCoordinate> coordinates, {
    String? guideReading,
    String? scopeReading,
  }) async {
    final ticket = ++_pathTicket;
    final modelProgram = await _layeredModel(context.model);
    final bindings = context.view.acceptedBindings?.bindings ?? const [];
    final source = [
      modelProgram,
      context.view.source,
      for (final binding in bindings) '${binding.name}: ${binding.expression}',
    ].join('\n');
    final doc = '${context.model.study}:${context.model.id}';
    final tracks = <List<SceneMark?>>[];
    final gaps = <int>{};
    final hiddenGuide = <int>{};
    const dropped = (
      paths: <List<SceneMark?>>[],
      gaps: <int>{},
      hiddenGuide: <int>{},
      scopes: <ScopeArc>[],
    );
    final definitions = scopeReading == null || context.model.imports.isNotEmpty
        ? <_ScopeDefinition>[]
        : await _scopeDefinitions(context.model, scopeReading);
    if (ticket != _pathTicket) return dropped;
    final winners = List<int?>.filled(coordinates.length, null);
    for (final (layer, query) in queries.indexed) {
      final track = <SceneMark?>[];
      for (final (index, at) in coordinates.indexed) {
        if (ticket != _pathTicket) return dropped;
        final answer = await _paths.scene(
          jsonEncode({
            'source': source,
            'query': coordinateQuery(query, at.key),
            'at': at.key,
          }),
        );
        if (ticket != _pathTicket || answer is Dropped) return dropped;
        final scene = _json(answer, 'visn_scene');
        final mark = _marks(
          scene,
          doc,
          source,
        ).where((mark) => mark.drawn).firstOrNull;
        if (layer == 1 && definitions.isNotEmpty) {
          final answer = await _paths.respond(
            jsonEncode({
              'source': modelProgram,
              'query': coordinateQuery(
                _queries[scopeReading] ?? scopeReading!,
                at.key,
              ),
              'at': at.key,
            }),
          );
          if (ticket != _pathTicket || answer is Dropped) return dropped;
          final reading = _json(answer, 'isn_json')['reading'] as _Json?;
          if (reading?['kind'] == 'value') {
            if (reading?['from'] case {
              'in': 'source',
              'start': final int start,
            }) {
              winners[index] = start;
            }
          }
        }
        if (layer == 2 && guideReading != null) {
          final probe = await _paths.respond(
            jsonEncode({
              'source': modelProgram,
              'query': coordinateQuery(
                _queries[guideReading] ?? guideReading,
                at.key,
              ),
              'at': at.key,
            }),
          );
          if (ticket != _pathTicket || probe is Dropped) return dropped;
          final reading = _json(probe, 'isn_json')['reading'] as _Json?;
          if (reading?['kind'] == 'gap') gaps.add(index);
          if (reading?['kind'] != 'gap' &&
              (reading?['kind'] != 'value' || reading?['from'] == null)) {
            hiddenGuide.add(index);
          }
          track.add(mark);
        } else {
          track.add(mark);
        }
      }
      tracks.add(List.unmodifiable(track));
    }
    return (
      paths: List<List<SceneMark?>>.unmodifiable(tracks),
      gaps: Set<int>.unmodifiable(gaps),
      hiddenGuide: Set<int>.unmodifiable(hiddenGuide),
      scopes: List<ScopeArc>.unmodifiable([
        for (final definition in definitions)
          (
            stream: definition.stream,
            line: definition.line,
            start: definition.bounds.start,
            end: definition.bounds.end,
            startClosed: definition.bounds.startClosed,
            endClosed: definition.bounds.endClosed,
            point: definition.bounds.point,
            wins: List<bool>.unmodifiable([
              for (final winner in winners) winner == definition.byteStart,
            ]),
          ),
      ]),
    );
  }

  Future<List<_ScopeDefinition>> _scopeDefinitions(
    ModelRevision model,
    String stream,
  ) async {
    final answer = _json(
      await _paths.respond(
        jsonEncode({'source': model.source, 'outline': true}),
      ),
      'isn_json',
    );
    final rows = (answer['outline'] as _Json?)?['streams'] as List? ?? const [];
    final bytes = utf8.encode(model.source);
    final definitions = <_ScopeDefinition>[];
    for (final row in rows) {
      if (row is! _Json ||
          row['name'] != stream ||
          row['params'] is! List ||
          ((row['params'] as List).isNotEmpty &&
              !_queries.containsKey(stream))) {
        continue;
      }
      for (final entry in row['entries'] as List? ?? const []) {
        if (entry is! _Json) continue;
        final span = entry['span'];
        final scope = entry['scope'];
        if (span is! _Json || scope is! _Json) continue;
        final start = scope['start'], end = scope['end'];
        final entryStart = span['start'], line = span['line'];
        if (start is! int ||
            end is! int ||
            entryStart is! int ||
            line is! int ||
            start < 0 ||
            end <= start ||
            end > bytes.length) {
          continue;
        }
        try {
          final bounds = literalScopeBounds(
            utf8.decode(bytes.sublist(start, end)),
          );
          if (bounds != null) {
            definitions.add((
              stream: stream,
              line: line,
              byteStart: entryStart,
              bounds: bounds,
            ));
          }
        } on FormatException {
          continue;
        }
      }
    }
    return definitions;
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

  Future<String> _layeredModel(ModelRevision model) async {
    if (model.imports.isEmpty) return _modelProgram(model);
    final program = await LayeredProgram.compose(
      respondThrough(_paths),
      modelLayers(model),
    );
    return [
      program.source,
      for (final binding in model.inputs.entries)
        '${binding.key}: ${binding.value}',
    ].join('\n');
  }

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
        fixes: const <DiagnosticFix>[],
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
      target: request.target,
      diagnostics: const <StudyDiagnostic>[],
    ));
  }

  @override
  Future<SolverPreview> previewSolver(SolveRequest request) =>
      Future.error(UnsupportedError('Solver preview is not connected yet.'));

  @override
  Future<OrbitOffer?> offerOrbit(
    TrailContext context, {
    Iterable<ReadFrame> seen = const [],
    List<String>? members,
  }) => Future.value();
}
