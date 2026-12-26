/// The study engine: draft checks and frames read by the ISN core and VISN through `isn_core`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:isn_core/isn_core.dart';

import '../contracts/workbench.dart';
import '../intake/intake_issue.dart';
import '../intake/layers.dart';
import 'composition.dart';
import 'coordinate_query.dart';
import 'export.dart';
import 'reading_notation.dart';

typedef _Json = Map<String, dynamic>;

/// A [StudyEngine] request that a newer one replaced before it was answered. The latest request
/// wins: its caller keeps what it showed until the newer request is answered.
final class StudySuperseded implements Exception {
  const StudySuperseded(this.request);

  /// What was superseded, such as `read 4` or `check of draft 7`.
  final String request;

  @override
  String toString() => 'StudySuperseded: $request';
}

/// Diagnostic codes the engine adds to the core's own.
abstract final class StudyCodes {
  /// The core stopped without an answer: it panicked, or the browser's stack ran out.
  static const coreStopped = 'core-stopped';

  /// The core could not read the request the engine made.
  static const requestUnreadable = 'request-unreadable';

  /// The core answered in a shape this engine does not read.
  static const unsupportedFormat = 'unsupported-format';
}

/// Reads studies with the ISN core: on the desktop through the native bridge, on the web through
/// its WebAssembly build in a worker.
///
/// Reads and draft checks run on separate lines of the core, so checking a draft never cancels
/// the displayed frame's read, and each line is latest-wins: a newer [read] supersedes an older
/// one, which completes with [StudySuperseded] and is never answered with a frame.
///
/// A frame only ever holds what the core produced. Names stay free unless the study binds them:
/// the engine binds nothing and fills no position, colour or size, and caps no depth. A read the
/// host cannot finish, such as one that exhausts the browser's stack, is an error reading with a
/// [StudyCodes.coreStopped] diagnostic, never a value.
final class IsnStudyEngine implements StudyEngine {
  IsnStudyEngine(
    this._reads,
    this._checks, {
    this.budget,
    this.module,
    Map<String, String> queries = const {},
  }) : queries = Map.unmodifiable(queries);

  /// Opens two lines of the core at once, reading on the first ready and checking drafts on the
  /// other. [module] is as for [IsnCore.open].
  static Future<IsnStudyEngine> open({
    String? module,
    int? budget,
    Map<String, String> queries = const {},
  }) async {
    final [reads, checks] = await IsnCore.openAll(2, module: module);
    return IsnStudyEngine(
      reads,
      checks,
      budget: budget,
      module: module,
      queries: Map.unmodifiable(queries),
    );
  }

  final IsnCore _reads;
  final IsnCore _checks;

  /// Where [IsnCore.open] finds the core for the export line.
  final String? module;

  /// Explicit queries for model streams requiring inputs. `{coordinate}` opts
  /// into passing the exact read coordinate as an ordinary value input.
  final Map<String, String> queries;

  /// A line of its own for exports, opened on the first, so an export never drops a read.
  Future<IsnCore>? _exports;

  /// The most steps the coordinate and each read may take; a read that needs more is
  /// [ReadingKind.unfinished]. `null` reads without limit. It is the host's budget, so a retry
  /// with a larger one is the caller's choice, never automatic.
  int? budget;

  int _readSerial = 0;
  int _checkSerial = 0;
  int _requests = 0;
  TrailContext? _shown;
  Future<void> _speculation = Future.value();
  final _answers = _Answers();

  /// How many requests this engine has sent to the core. A request the core has already answered
  /// for the same text is answered again from that answer, and not sent.
  int get requests => _requests;

  /// Completes when the read begun for the newest clean draft has been answered or superseded.
  Future<void> get speculation => _speculation;

  Future<void> close() async {
    final exports = _exports;
    await Future.wait([
      _reads.close(),
      _checks.close(),
      if (exports != null)
        exports.then((line) => line.close(), onError: (_) {}),
    ]);
  }

  /// Every configured or input-free model stream, read with the core's exact values.
  /// A newer export supersedes this one with [StudySuperseded].
  Future<ExportedFrame> exportAt(TrailContext context) async =>
      (await exportOver(context, [context.coordinate.key])).single;

  /// Every configured or input-free model stream, read at each coordinate in order. A newer
  /// export supersedes this one with [StudySuperseded].
  Future<List<ExportedFrame>> exportOver(
    TrailContext context,
    List<String> coordinates,
  ) async {
    final line = await (_exports ??= IsnCore.open(module: module));
    Future<_Json> ask(String request) async {
      final answer = await _ask(line, _Kind.read, request);
      if (answer is Dropped) throw const StudySuperseded('export');
      final diagnostics = _Diagnostics(Composition.of(const []));
      final json = _decode(answer, 'isn_json', diagnostics, 'the export');
      if (json == null) throw StateError(diagnostics.list.first.message);
      return json;
    }

    final Composition composition;
    final Composition model;
    try {
      composition = await _contextComposition(line, context);
      model = await _modelComposition(line, context.model);
    } on _Dropped {
      throw const StudySuperseded('export');
    }
    final names = _Outline(
      await ask(_outlineRequest(model.text)),
      model,
      queries,
    ).names;
    return [
      for (final at in coordinates)
        (
          at: at,
          readings: {
            for (final name in names)
              name: _exported(
                await ask(
                  _readRequest(composition.text, queries[name] ?? name, at),
                ),
              ),
          },
        ),
    ];
  }

  /// Checks [draft] against [base]. When the draft has no errors, its frame at the view and
  /// coordinate last read is read on the check line too, so publishing the draft finds its frame
  /// already answered and the readout follows typing. A newer check stops that read.
  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) async {
    final serial = ++_checkSerial;
    void current() {
      if (serial != _checkSerial) {
        throw StudySuperseded('check of draft ${draft.generation}');
      }
    }

    final Composition composition;
    try {
      composition = await _modelComposition(
        _checks,
        base,
        source: draft.source,
        document: draftDocument(base.study, draft.generation),
      );
    } on _Dropped {
      current();
      rethrow;
    }
    current();
    final answer = await _ask(
      _checks,
      _Kind.read,
      _outlineRequest(composition.text),
    );
    if (answer is Dropped || serial != _checkSerial) {
      throw StudySuperseded('check of draft ${draft.generation}');
    }
    final diagnostics = _Diagnostics(composition)
      ..addEngine(composition.clashes);
    final json = _decode(answer, 'isn_json', diagnostics, 'the draft');
    final shown = _shown;
    if (json != null &&
        shown != null &&
        !diagnostics.list.any((d) => d.severity == DiagnosticSeverity.error)) {
      _speculation = _speculate(serial, (
        model: (
          study: base.study,
          id: base.id,
          source: draft.source,
          inputs: base.inputs,
          imports: base.imports,
        ),
        view: shown.view,
        coordinate: shown.coordinate,
      ), _Outline(json, composition, queries).names);
    }
    return (
      generation: draft.generation,
      diagnostics: diagnostics.list,
      affected: Set.unmodifiable(_changed(base, draft.source)),
    );
  }

  Future<void> _speculate(
    int serial,
    TrailContext context,
    List<String> names,
  ) async {
    final String text;
    try {
      text = (await _contextComposition(_checks, context)).text;
    } on _Dropped {
      return;
    }
    final at = context.coordinate.key;
    for (final (kind, request) in [
      (_Kind.scene, _readRequest(text, context.view.query, at)),
      for (final name in names)
        (_Kind.read, _readRequest(text, queries[name] ?? name, at)),
    ]) {
      if (serial != _checkSerial) return;
      if (await _ask(_checks, kind, request) is Dropped) return;
    }
  }

  @override
  Future<ReadFrame> read(ReadRequest request) => _read(request, const {});

  /// Reads a frame with explicitly supplied per-stream queries for this read.
  Future<ReadFrame> readWithQueries(
    ReadRequest request,
    Map<String, String> selected, {
    Set<String> includeUnlisted = const {},
  }) => _read(request, selected, includeUnlisted: includeUnlisted);

  Future<ReadFrame> _read(
    ReadRequest request,
    Map<String, String> selected, {
    Set<String> includeUnlisted = const {},
  }) async {
    if (!selected.keys.toSet().containsAll(includeUnlisted)) {
      throw ArgumentError('Unlisted readings need an explicit query');
    }
    final queries = {...this.queries, ...selected};
    final extra = Set<String>.of(includeUnlisted);
    final serial = ++_readSerial;
    _shown = request.context;
    final (:model, :view, :coordinate) = request.context;
    void current() {
      if (serial != _readSerial) {
        throw StudySuperseded('read ${request.ticket}');
      }
    }

    final Composition composition;
    final Composition modelComposition;
    try {
      composition = await _contextComposition(_reads, request.context);
      current();
      modelComposition = await _modelComposition(_reads, model);
    } on _Dropped {
      current();
      rethrow;
    }
    current();
    final diagnostics = _Diagnostics(composition)
      ..addEngine(composition.clashes);

    Future<_Json?> ask(
      _Kind kind,
      String body,
      String version,
      String what, [
      _Diagnostics? into,
    ]) async {
      final answer = await _ask(_reads, kind, body);
      if (answer is Dropped || serial != _readSerial) {
        throw StudySuperseded('read ${request.ticket}');
      }
      return _decode(answer, version, into ?? diagnostics, what);
    }

    // The streams to read are the model's own, so the outline is the model's: the same request a
    // check of the same source makes. Its diagnostics come again with every reading, for the
    // whole program, so only a failure to answer is kept from it.
    final outlined = _Diagnostics(modelComposition);
    final outlineJson = await ask(
      _Kind.read,
      _outlineRequest(modelComposition.text),
      'isn_json',
      'the outline',
      outlined,
    );
    if (outlineJson == null) diagnostics.addEngine(outlined.list);
    final outline = _Outline(outlineJson, modelComposition, queries);

    final scene = await ask(
      _Kind.scene,
      _readRequest(composition.text, view.query, coordinate.key),
      'visn_scene',
      'the view `${view.query}`',
    );
    final readings = <String, ReadingValue>{};
    final names = [
      ...outline.names,
      ...extra.difference(outline.names.toSet()),
    ];
    for (final name in names) {
      final json = await ask(
        _Kind.read,
        _readRequest(composition.text, queries[name] ?? name, coordinate.key),
        'isn_json',
        '`$name`',
      );
      readings[name] = _reading(json, composition, name);
    }
    return (
      request: request,
      marks: List<SceneMark>.unmodifiable(_marks(scene, composition, view)),
      readings: Map<String, ReadingValue>.unmodifiable(readings),
      diagnostics: diagnostics.list,
    );
  }

  final _programs = <String, LayeredProgram>{};

  /// The model's program as the intake layers it, when it has imports to layer its source over.
  /// Without imports, or when the core cannot outline a layer, it is `null` and the documents
  /// are joined as they are, for the core to diagnose.
  Future<LayeredProgram?> _program(
    IsnCore line,
    ModelRevision model, {
    String? source,
    String? document,
  }) async {
    final parts = Composition.programLayers(
      model,
      source: source,
      document: document,
    );
    if (parts.length == 1) return null;
    final key = jsonEncode([
      for (final part in parts) [part.document, part.text],
    ]);
    if (_programs.remove(key) case final program?) {
      return _programs[key] = program;
    }
    final LayeredProgram program;
    try {
      program = await LayeredProgram.compose(
        (request) async => switch (await _ask(line, _Kind.read, request)) {
          Responded(:final json) => json,
          Dropped() => throw const _Dropped(),
          Failed(:final message) => throw IntakeIssue(
            IntakeProblem.unreadable,
            message,
          ),
          Unreadable(:final reason) => throw IntakeIssue(
            IntakeProblem.unreadable,
            reason,
          ),
        },
        [
          for (final part in parts)
            (document: part.document, source: part.text),
        ],
      );
    } on IntakeIssue {
      return null;
    }
    if (_programs.length >= 16) _programs.remove(_programs.keys.first);
    return _programs[key] = program;
  }

  Future<Composition> _modelComposition(
    IsnCore line,
    ModelRevision model, {
    String? source,
    String? document,
  }) async =>
      switch (await _program(line, model, source: source, document: document)) {
        final program? => Composition.layered(
          program,
          Composition.inputParts(model),
        ),
        null => Composition.model(model, source: source, document: document),
      };

  Future<Composition> _contextComposition(
    IsnCore line,
    TrailContext context,
  ) async => switch (await _program(line, context.model)) {
    final program? => Composition.layered(
      program,
      Composition.contextParts(context),
    ),
    null => Composition.context(context),
  };

  String _outlineRequest(String text) =>
      jsonEncode({'source': text, 'outline': true});

  String _readRequest(String text, String query, String at) => jsonEncode({
    'source': text,
    'query': coordinateQuery(query, at),
    'at': at,
    'budget': ?budget,
  });

  /// The core's answer to [request] on [line], or the answer it already gave, or is giving on
  /// either line, to the same text.
  Future<Answer> _ask(IsnCore line, _Kind kind, String request) async {
    final key = '${kind.name}\n$request';
    if (_answers.find(key) case final earlier?) {
      final answer = await earlier;
      if (answer is! Dropped) return answer;
    }
    _requests++;
    final answer = switch (kind) {
      _Kind.read => line.respond(request),
      _Kind.scene => line.scene(request),
    };
    _answers.keep(key, answer);
    return answer;
  }

  /// [answer]'s JSON when it is a response of [version] 0, its diagnostics added to
  /// [diagnostics]; otherwise `null`, with a diagnostic saying why there is none.
  _Json? _decode(
    Answer answer,
    String version,
    _Diagnostics diagnostics,
    String what,
  ) {
    switch (answer) {
      case Responded(:final json):
        final response = jsonDecode(json) as _Json;
        if (response[version] != 0) {
          diagnostics.engine(
            StudyCodes.unsupportedFormat,
            'The core answered $what in a format this workbench does not read.',
          );
          return null;
        }
        diagnostics.addAll(response['diagnostics'] as List);
        return response;
      case Failed(:final message):
        diagnostics.engine(StudyCodes.coreStopped, _stopped(what, message));
        return null;
      case Unreadable(:final reason):
        diagnostics.engine(
          StudyCodes.requestUnreadable,
          'The core could not read the request for $what: $reason',
        );
        return null;
      case Dropped():
        throw StateError('a dropped answer has no response');
    }
  }
}

String _stopped(String what, String message) {
  final detail = message.isEmpty ? '' : ' ($message)';
  return _isStackExhaustion(message)
      ? 'The host ran out of stack while reading $what, so it has no reading here. '
            'This is a limit of the host, not of the program$detail.'
      : 'The core stopped while reading $what, so it has no reading here$detail.';
}

bool _isStackExhaustion(String message) {
  final lower = message.toLowerCase();
  return lower.contains('call stack') ||
      lower.contains('stack overflow') ||
      lower.contains('too much recursion');
}

/// The changed span of [base]'s source in a draft: what lies between the longest common prefix
/// and suffix, in [base]'s document. Empty when nothing changed.
Set<SourceRange> _changed(ModelRevision base, String draft) {
  final before = base.source;
  if (before == draft) return const {};
  final shortest = before.length < draft.length ? before.length : draft.length;
  var prefix = 0;
  while (prefix < shortest &&
      before.codeUnitAt(prefix) == draft.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < shortest - prefix &&
      before.codeUnitAt(before.length - 1 - suffix) ==
          draft.codeUnitAt(draft.length - 1 - suffix)) {
    suffix++;
  }
  var start = prefix;
  var end = before.length - suffix;
  // Never split a surrogate pair.
  if (start > 0 && _isLowSurrogate(before, start)) start--;
  if (end < before.length && _isLowSurrogate(before, end)) end++;
  return {(document: modelDocument(base), start: start, end: end)};
}

bool _isLowSurrogate(String text, int index) =>
    (text.codeUnitAt(index) & 0xFC00) == 0xDC00;

/// A request the core dropped for a newer one on the same line.
final class _Dropped implements Exception {
  const _Dropped();
}

/// The two kinds of request the core answers: a reading or an outline, and a VISN scene.
enum _Kind { read, scene }

/// The core's answers, newest last, by request. The core is deterministic, so an answer holds
/// for as long as it is kept; only the most recent [_capacity] are.
final class _Answers {
  static const _capacity = 256;

  final _kept = <String, Future<Answer>>{};

  Future<Answer>? find(String key) {
    final answer = _kept.remove(key);
    if (answer != null) _kept[key] = answer;
    return answer;
  }

  void keep(String key, Future<Answer> answer) {
    _kept.remove(key);
    _kept[key] = answer;
    if (_kept.length > _capacity) _kept.remove(_kept.keys.first);
  }
}

/// The model's input-free streams and explicitly configured queries, in outline order.
/// The view's own streams are not readings.
final class _Outline {
  _Outline(_Json? json, Composition composition, Map<String, String> queries)
    : names = List.unmodifiable([
        for (final stream
            in ((json?['outline'] as _Json?)?['streams'] as List? ?? const [])
                .cast<_Json>())
          if (composition.documentAt(stream['name_span']) != null &&
              ((stream['params'] as List).isEmpty ||
                  queries.containsKey(stream['name'])))
            stream['name'] as String,
      ]);

  final List<String> names;
}

ExportedReading _exported(_Json json) {
  final reading = json['reading'] as _Json?;
  final value = reading?['value'] as _Json?;
  return (
    kind: reading?['kind'] as String? ?? 'error',
    display: json['display'] as String? ?? '',
    type: value?['type'] as String?,
    value: value?['key'] as String?,
    exact: value?['exact'] as bool?,
  );
}

ReadingValue _reading(_Json? json, Composition composition, String name) {
  final reading = json?['reading'] as _Json?;
  if (reading == null) {
    return (
      kind: ReadingKind.error,
      display: 'no reading of `$name`',
      exact: null,
      key: null,
      from: null,
    );
  }
  final display = json!['display'] as String? ?? '';
  final kind = reading['kind'] as String;
  return switch (kind) {
    'value' => (
      kind: ReadingKind.value,
      display: readingNotation(display),
      exact: (reading['value'] as _Json)['exact'] as bool?,
      key: (reading['value'] as _Json)['key'] as String?,
      from: composition.range(reading['from']),
    ),
    'gap' => (
      kind: ReadingKind.gap,
      display: display,
      exact: null,
      key: null,
      from: null,
    ),
    'undefined' => (
      kind: ReadingKind.empty,
      display: display,
      exact: null,
      key: null,
      from: composition.range(reading['from']),
    ),
    'unknown' => (
      kind: ReadingKind.empty,
      display: display,
      exact: null,
      key: null,
      from: composition.range(reading['endpoint']),
    ),
    'depends' || 'cases' => (
      kind: ReadingKind.depends,
      display: readingNotation(display),
      exact: null,
      key: null,
      from: null,
    ),
    'unfinished' => (
      kind: ReadingKind.unfinished,
      display: display,
      exact: null,
      key: null,
      from: null,
    ),
    'error' => (
      kind: ReadingKind.error,
      display: display,
      exact: null,
      key: null,
      from: composition.range(reading['span']),
    ),
    _ => (
      kind: ReadingKind.error,
      display: 'a reading of kind `$kind`, which this workbench does not read',
      exact: null,
      key: null,
      from: null,
    ),
  };
}

const _positions = ['x', 'y', 'z', 'x2', 'y2', 'z2'];
const _channels = [..._positions, 'size', 'fill', 'text'];

List<SceneMark> _marks(_Json? scene, Composition composition, ViewState view) {
  if (scene == null) return const [];
  return [
    for (final mark in (scene['marks'] as List).cast<_Json>())
      _mark(mark, composition, view),
  ];
}

SceneMark _mark(_Json mark, Composition composition, ViewState view) {
  final member = mark['member'] as _Json?;
  final name = mark['mark'] as String?;
  final fill = mark['fill'] as _Json;
  final text = mark['text'] as _Json;
  return (
    id: member == null
        ? view.id
        : '${view.id}[${member['name']}=${(member['value'] as _Json)['key']}]',
    kind: name == null ? null : MarkKind.values.asNameMap()[name],
    drawn: mark['drawn'] as bool,
    positions: Map<String, double>.unmodifiable({
      for (final axis in _positions) axis: ?_number(mark[axis] as _Json),
    }),
    size: _number(mark['size'] as _Json),
    fill: fill['kind'] == 'rgb'
        ? switch ((_float(fill['r']), _float(fill['g']), _float(fill['b']))) {
            (final r?, final g?, final b?) => (r: r, g: g, b: b),
            _ => null,
          }
        : null,
    text: text['kind'] == 'text' ? text['text'] as String : null,
    provenance: (
      mark: composition.range(mark['from']),
      channels: Map<String, SourceRange>.unmodifiable({
        for (final channel in _channels)
          channel: ?composition.range((mark[channel] as _Json)['from']),
      }),
      dependencies: null,
    ),
  );
}

double? _number(_Json key) =>
    key['kind'] == 'number' ? _float(key['value']) : null;

double? _float(Object? number) =>
    ((number as _Json?)?['float'] as num?)?.toDouble();

/// The core's diagnostics for one request, each once, with spans mapped into documents.
final class _Diagnostics {
  _Diagnostics(this._composition);

  final Composition _composition;
  final _seen = <StudyDiagnostic>{};

  List<StudyDiagnostic> get list => List.unmodifiable(_seen);

  void addAll(List<Object?> diagnostics) {
    for (final diagnostic in diagnostics.cast<_Json>()) {
      final primary = (diagnostic['labels'] as List)
          .cast<_Json>()
          .where((label) => label['primary'] == true)
          .firstOrNull;
      _seen.add((
        fixes: const <DiagnosticFix>[],
        severity:
            DiagnosticSeverity.values.asNameMap()[diagnostic['severity']] ??
            DiagnosticSeverity.error,
        code: diagnostic['code'] as String,
        message: diagnostic['message'] as String,
        range: _composition.range(primary?['span']),
      ));
    }
  }

  void addEngine(Iterable<StudyDiagnostic> diagnostics) =>
      _seen.addAll(diagnostics);

  void engine(String code, String message) => _seen.add((
    fixes: const <DiagnosticFix>[],
    severity: DiagnosticSeverity.error,
    code: code,
    message: message,
    range: null,
  ));
}
