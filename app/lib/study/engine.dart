/// The study engine: draft checks and frames read by the ISN core and VISN through `isn_core`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:isn_core/isn_core.dart';

import '../contracts/workbench.dart';
import 'composition.dart';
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
  IsnStudyEngine(this._reads, this._checks, {this.budget});

  /// Opens two lines of the core, one for reads and one for draft checks. [module] is as for
  /// [IsnCore.open].
  static Future<IsnStudyEngine> open({String? module, int? budget}) async {
    final reads = await IsnCore.open(module: module);
    try {
      return IsnStudyEngine(
        reads,
        await IsnCore.open(module: module),
        budget: budget,
      );
    } on Object {
      await reads.close();
      rethrow;
    }
  }

  final IsnCore _reads;
  final IsnCore _checks;

  /// The most steps the coordinate and each read may take; a read that needs more is
  /// [ReadingKind.unfinished]. `null` reads without limit. It is the host's budget, so a retry
  /// with a larger one is the caller's choice, never automatic.
  int? budget;

  int _readSerial = 0;
  int _checkSerial = 0;
  final _outlines = <String, _Outline>{};

  Future<void> close() async {
    await Future.wait([_reads.close(), _checks.close()]);
  }

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) async {
    final serial = ++_checkSerial;
    final composition = Composition.model(
      base,
      source: draft.source,
      document: draftDocument(base.study, draft.generation),
    );
    final answer = await _checks.respond(
      jsonEncode({'source': composition.text, 'outline': true}),
    );
    if (answer is Dropped || serial != _checkSerial) {
      throw StudySuperseded('check of draft ${draft.generation}');
    }
    final diagnostics = _Diagnostics(composition);
    _decode(answer, 'isn_json', diagnostics, 'the draft');
    return (
      generation: draft.generation,
      diagnostics: diagnostics.list,
      affected: Set.unmodifiable(_changed(base, draft.source)),
    );
  }

  @override
  Future<ReadFrame> read(ReadRequest request) async {
    final serial = ++_readSerial;
    final (:model, :view, :coordinate) = request.context;
    final composition = Composition.context(request.context);
    final diagnostics = _Diagnostics(composition);

    Future<_Json?> ask(
      Future<Answer> Function(String) operation,
      _Json body,
      String version,
      String what,
    ) async {
      final answer = await operation(
        jsonEncode({'source': composition.text, ...body, 'budget': ?budget}),
      );
      if (answer is Dropped || serial != _readSerial) {
        throw StudySuperseded('read ${request.ticket}');
      }
      return _decode(answer, version, diagnostics, what);
    }

    final outlineKey =
        '${viewDocument(model.study, view)}\n${composition.text}';
    var outline = _outlines[outlineKey];
    if (outline == null) {
      final answer = await _reads.respond(
        jsonEncode({'source': composition.text, 'outline': true}),
      );
      if (answer is Dropped || serial != _readSerial) {
        throw StudySuperseded('read ${request.ticket}');
      }
      final json = _decode(answer, 'isn_json', diagnostics, 'the outline');
      outline = _Outline(json, composition, viewDocument(model.study, view));
      if (json != null) {
        if (_outlines.length >= 16) _outlines.remove(_outlines.keys.first);
        _outlines[outlineKey] = outline;
      }
    }

    final at = {'at': coordinate.key};
    final scene = await ask(
      _reads.scene,
      {'query': view.query, ...at},
      'visn_scene',
      'the view `${view.query}`',
    );
    final readings = <String, ReadingValue>{};
    for (final name in outline.names) {
      final json = await ask(
        _reads.respond,
        {'query': name, ...at},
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

/// The streams a frame reads by name: every stream without inputs that the model's documents
/// define, in the order the core lists them. The view's own streams are not readings.
final class _Outline {
  _Outline(_Json? json, Composition composition, String view)
    : names = List.unmodifiable([
        for (final stream
            in ((json?['outline'] as _Json?)?['streams'] as List? ?? const [])
                .cast<_Json>())
          if (composition.documentAt(stream['name_span']) case final document?
              when (stream['params'] as List).isEmpty &&
                  document != view &&
                  !document.startsWith('offer:'))
            stream['name'] as String,
      ]);

  final List<String> names;
}

ReadingValue _reading(_Json? json, Composition composition, String name) {
  final reading = json?['reading'] as _Json?;
  if (reading == null) {
    return (
      kind: ReadingKind.error,
      display: 'no reading of `$name`',
      exact: null,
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
      from: composition.range(reading['from']),
    ),
    'gap' => (kind: ReadingKind.gap, display: display, exact: null, from: null),
    'undefined' => (
      kind: ReadingKind.empty,
      display: display,
      exact: null,
      from: composition.range(reading['from']),
    ),
    'unknown' => (
      kind: ReadingKind.empty,
      display: display,
      exact: null,
      from: composition.range(reading['endpoint']),
    ),
    'depends' || 'cases' => (
      kind: ReadingKind.depends,
      display: readingNotation(display),
      exact: null,
      from: null,
    ),
    'unfinished' => (
      kind: ReadingKind.unfinished,
      display: display,
      exact: null,
      from: null,
    ),
    'error' => (
      kind: ReadingKind.error,
      display: display,
      exact: null,
      from: composition.range(reading['span']),
    ),
    _ => (
      kind: ReadingKind.error,
      display: 'a reading of kind `$kind`, which this workbench does not read',
      exact: null,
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
        severity:
            DiagnosticSeverity.values.asNameMap()[diagnostic['severity']] ??
            DiagnosticSeverity.error,
        code: diagnostic['code'] as String,
        message: diagnostic['message'] as String,
        range: _composition.range(primary?['span']),
      ));
    }
  }

  void engine(String code, String message) => _seen.add((
    severity: DiagnosticSeverity.error,
    code: code,
    message: message,
    range: null,
  ));
}
