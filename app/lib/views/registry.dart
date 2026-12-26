/// The views a study can be drawn with: VISN's built-in Lanes and Orbit, written as looks, and
/// any other view the study already has (authored in a site snapshot or imported).
///
/// A look is a copy of a VISN view with its free names bound. Expression-based looks are
/// explicitly marked adaptations, with their own non-conflicting bindings.
library;

import 'dart:convert';

import '../contracts/workbench.dart';
import '../editor/isn_lexer.dart';
import '../study/composition.dart';

/// The VISN commit the built-in views are copied from.
const visnRevision = '788566352585ac8fd4ebb68bbd5e205b2a7aa1a1';

/// `views/lanes.isn` at [visnRevision], verbatim.
const visnLanesSource = '''// Lanes: each stream on its own row along the axis.
//
// `f` is a stream of the program, passed by name, and `row` is its place among the streams,
// from 0. The first stream is on top and each row is `gap` below the one before, so a negative
// `gap` reverses the order. `gap` is free: bind it in the program or in a copy of this view.
lane(f, row, at) {
    [⇒] : {
        mark: dot,
        x: at,
        y: f() - row·gap,
    },
}
''';

/// `views/orbit.isn` at [visnRevision], verbatim.
const visnOrbitSource = '''// Orbit: the axis bent into a circle.
//
// `f` is a stream of the program, passed by name. The explicit `at` input is at the angle
// turn·at, in radians, and a stream's value moves its mark out from the circle of radius `r`.
// Every stream is drawn on the same circle. `r` and `turn` are free: bind them in the program or
// in a copy of this view.
orbit(f, at) {
    [⇒] : {
        mark: dot,
        x: (r + f())·cos(turn·at),
        y: (r + f())·sin(turn·at),
    },
}
''';

/// A VISN view a look is copied from, pinned to its file.
typedef VisnBase = ({
  String id,
  String name,
  String path,
  String source,
  String Function(String stream) query,
  Map<String, String> freeNames,
});

/// VISN's built-in views. [VisnBase.freeNames] gives each free name the expression a look binds
/// it to when the program does not; the values are this registry's explicit choice, written in
/// the look's source, never hidden.
final visnBuiltIns = <VisnBase>[
  (
    id: 'lanes',
    name: 'Lanes',
    path: 'views/lanes.isn',
    source: visnLanesSource,
    query: (stream) => 'lane($stream, 0, {coordinate})',
    freeNames: const {'gap': '1'},
  ),
  (
    id: 'orbit',
    name: 'Orbit',
    path: 'views/orbit.isn',
    source: visnOrbitSource,
    query: (stream) => 'orbit($stream, {coordinate})',
    freeNames: const {'r': '12', 'turn': '3.141592653589793/4'},
  ),
];

/// The pinned file [base] is copied from.
PinnedRepositoryFile visnFile(VisnBase base) =>
    PinnedRepositoryFile('umayl', 'visn', base.path, visnRevision);

/// Whether [source] binds [name] at the top level, as a value or a stream.
bool bindsName(String source, String name) => lex(
  source,
).any((token) => token.role == NameRole.definition && token.of(source) == name);

bool _modelBindsName(ModelRevision model, String name) =>
    model.inputs.containsKey(name) ||
    Composition.programLayers(model).any((part) => bindsName(part.text, name));

/// The look copying [base] for [stream] of [model]: VISN's text, then the bindings the program
/// lacks. [readingQuery] explicitly supplies an expression for a generated
/// adapter. [positionInput] explicitly passes the coordinate as one input.
ViewState look(
  VisnBase base,
  ModelRevision model,
  String stream, {
  bool positionInput = false,
  String? readingQuery,
}) {
  final bindings = [
    for (final MapEntry(key: name, value: expression) in base.freeNames.entries)
      if (!_modelBindsName(model, name)) '$name: $expression',
  ];
  final adapter = readingQuery == null
      ? null
      : _expressionAdapter(base, model, readingQuery);
  return (
    id: '${base.id}:$stream${readingQuery == null ? '' : ':query:${base64Url.encode(utf8.encode(readingQuery))}'}',
    label: 'View: ${base.name}',
    source: [
      if (adapter == null) base.source else _adapterMarker(base),
      if (adapter != null) adapter.source,
      if (positionInput && adapter == null)
        base.source
            .replaceFirst(
              base.id == 'lanes' ? 'lane(' : 'orbit(',
              base.id == 'lanes' ? 'position_lane(' : 'position_orbit(',
            )
            .replaceAll('f()', 'f(at)'),
      if (adapter == null && bindings.isNotEmpty) '${bindings.join('\n')}\n',
    ].join('\n'),
    query:
        adapter?.query ??
        (positionInput
            ? base
                  .query(stream)
                  .replaceFirst(
                    base.id == 'lanes' ? 'lane(' : 'orbit(',
                    base.id == 'lanes' ? 'position_lane(' : 'position_orbit(',
                  )
            : base.query(stream)),
    origin: null,
    spread: null,
    acceptedBindings: null,
  );
}

({String source, String query}) _expressionAdapter(
  VisnBase base,
  ModelRevision model,
  String readingQuery,
) {
  final used = <String>{};
  for (final text in [
    for (final part in [
      ...Composition.programLayers(model),
      ...Composition.inputParts(model),
    ])
      part.text,
    base.source,
    readingQuery,
  ]) {
    used.addAll(
      lex(text)
          .where((token) => token.kind == TokenKind.name)
          .map((token) => token.of(text)),
    );
  }
  String fresh(String stem) {
    var name = stem;
    for (var n = 1; used.contains(name); n++) {
      name = '${stem}_$n';
    }
    used.add(name);
    return name;
  }

  final function = fresh('workbench_${base.id}');
  final position = fresh('workbench_position');
  final row = fresh('workbench_row');
  final oldFunction = base.id == 'lanes' ? 'lane' : 'orbit';
  final renames = {oldFunction: function, 'at': position, 'row': row};
  final localBindings = <String>[];
  for (final entry in base.freeNames.entries) {
    if (_modelBindsName(model, entry.key)) continue;
    final name = fresh('workbench_${entry.key}');
    renames[entry.key] = name;
    localBindings.add('$name: ${entry.value}');
  }
  final renamed = StringBuffer();
  for (final token in lex(base.source)) {
    final text = token.of(base.source);
    renamed.write(token.kind == TokenKind.name ? renames[text] ?? text : text);
  }
  final expression = readingQuery.replaceAll('{coordinate}', position);
  final signature = base.id == 'lanes'
      ? '$function(f, $row, $position)'
      : '$function(f, $position)';
  final replacement = base.id == 'lanes'
      ? '$function($row, $position)'
      : '$function($position)';
  return (
    source: [
      renamed
          .toString()
          .replaceFirst(signature, replacement)
          .replaceAll('f()', '(\n$expression\n)'),
      if (localBindings.isNotEmpty) '${localBindings.join('\n')}\n',
    ].join('\n'),
    query: base.id == 'lanes'
        ? '$function(0, {coordinate})'
        : '$function({coordinate})',
  );
}

String _adapterMarker(VisnBase base) =>
    '// Adapted from VISN ${base.path} @ $visnRevision\n';

/// Whether [view] is a generated expression-based VISN adaptation.
bool isAdaptedLook(ViewState view) => visnBuiltIns.any(
  (base) =>
      view.id.startsWith('${base.id}:') &&
      view.source.startsWith(_adapterMarker(base)),
);

/// The VISN view [view] copies or adapts, when it is one of [visnBuiltIns].
VisnBase? baseOf(ViewState view) {
  for (final base in visnBuiltIns) {
    if (view.id.startsWith('${base.id}:') &&
        (view.source.startsWith(base.source) ||
            view.source.startsWith(_adapterMarker(base)))) {
      return base;
    }
  }
  return null;
}

/// Every view [model] can be drawn with: VISN's looks for [stream], then [authored] views (from a
/// site snapshot or the shell's built-ins), then views imported into the model, then [current],
/// each id once and in that order.
List<ViewState> availableViews({
  required ModelRevision model,
  required String stream,
  Iterable<ViewState> authored = const [],
  ViewState? current,
  bool positionInput = false,
  String? readingQuery,
}) {
  final seen = <String>{};
  final views = <ViewState>[];
  void add(ViewState view) {
    if (seen.add(view.id)) views.add(view);
  }

  for (final base in visnBuiltIns) {
    add(
      look(
        base,
        model,
        stream,
        positionInput: positionInput,
        readingQuery: readingQuery,
      ),
    );
  }
  authored.forEach(add);
  for (final artifact in model.imports) {
    if (artifact.destination != ImportDestination.view) continue;
    final name = switch (artifact.source) {
      PinnedRepositoryFile(:final path) => path.split('/').last,
      LocalImportFile(:final name) => name,
    };
    final stem = name.replaceFirst(RegExp(r'\.isn$'), '');
    add((
      id: 'import:$name',
      label: 'View: $stem',
      source: artifact.content,
      query: _overStream(artifact.content, stream) ?? stem,
      origin: artifact,
      spread: null,
      acceptedBindings: null,
    ));
  }
  if (current != null) add(current);
  return List.unmodifiable(views);
}

/// `name(stream)` for the first stream [source] declares with exactly one input, the shape of a
/// view over one stream.
String? _overStream(String source, String stream) {
  final match = RegExp(
    r'^([\p{L}_][\p{L}\p{N}_]*)\s*\(\s*[\p{L}_][\p{L}\p{N}_]*\s*\)\s*\{',
    multiLine: true,
    unicode: true,
  ).firstMatch(source);
  return match == null ? null : '${match[1]}($stream)';
}
