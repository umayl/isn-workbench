/// The views a study can be drawn with: VISN's built-in Lanes and Orbit, written as looks, and
/// any other view the study already has (authored in a site snapshot or imported).
///
/// A look is a copy of a VISN view with its free names bound. The VISN text stays verbatim at the
/// top of the copy, so every span the core reports inside it is a span of the pinned file; the
/// bindings follow on lines of their own. A name the program already binds is left to the program,
/// as VISN asks, and is not bound again.
library;

import '../contracts/workbench.dart';

/// The VISN commit the built-in views are copied from.
const visnRevision = '859d62ace82bc7aaa50c3986b7b7e3fe7c234ef0';

/// `views/lanes.isn` at [visnRevision], verbatim.
const visnLanesSource = '''// Lanes: each stream on its own row along the axis.
//
// `f` is a stream of the program, passed by name, and `row` is its place among the streams,
// from 0. The first stream is on top and each row is `gap` below the one before, so a negative
// `gap` reverses the order. `gap` is free: bind it in the program or in a copy of this view.
lane(f, row) {
    [⇒] : {
        mark: dot,
        x: t,
        y: f(t) - row·gap,
    },
}
''';

/// `views/orbit.isn` at [visnRevision], verbatim.
const visnOrbitSource = '''// Orbit: the axis bent into a circle.
//
// `f` is a stream of the program, passed by name. The coordinate t is at the angle turn·t, in
// radians, and a stream's value moves its mark out from the circle of radius `r`. Every stream is
// drawn on the same circle. `r` and `turn` are free: bind them in the program or in a copy of
// this view.
orbit(f) {
    [⇒] : {
        mark: dot,
        x: (r + f(t))·cos(turn·t),
        y: (r + f(t))·sin(turn·t),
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
    query: (stream) => 'lane($stream, 0)',
    freeNames: const {'gap': '1'},
  ),
  (
    id: 'orbit',
    name: 'Orbit',
    path: 'views/orbit.isn',
    source: visnOrbitSource,
    query: (stream) => 'orbit($stream)',
    freeNames: const {'r': '12', 'turn': '3.141592653589793/4'},
  ),
];

/// The pinned file [base] is copied from.
PinnedRepositoryFile visnFile(VisnBase base) =>
    PinnedRepositoryFile('umayl', 'visn', base.path, visnRevision);

/// Whether [source] binds [name] at the start of a line, as a value or a stream.
bool bindsName(String source, String name) =>
    RegExp('^${RegExp.escape(name)}\\s*[:(]', multiLine: true).hasMatch(source);

/// The look copying [base] for [stream] of [model]: VISN's text, then the bindings the program
/// lacks.
ViewState look(VisnBase base, ModelRevision model, String stream) {
  final bindings = [
    for (final MapEntry(key: name, value: expression) in base.freeNames.entries)
      if (!bindsName(model.source, name) && !model.inputs.containsKey(name))
        '$name: $expression',
  ];
  return (
    id: '${base.id}:$stream',
    label: 'View: ${base.name}',
    source: bindings.isEmpty
        ? base.source
        : '${base.source}\n${bindings.join('\n')}\n',
    query: base.query(stream),
    origin: null,
    spread: null,
    acceptedBindings: null,
  );
}

/// The VISN view [view] copies, when it is one of the looks of [visnBuiltIns].
VisnBase? baseOf(ViewState view) {
  for (final base in visnBuiltIns) {
    if (view.id.startsWith('${base.id}:') &&
        view.source.startsWith(base.source)) {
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
}) {
  final seen = <String>{};
  final views = <ViewState>[];
  void add(ViewState view) {
    if (seen.add(view.id)) views.add(view);
  }

  for (final base in visnBuiltIns) {
    add(look(base, model, stream));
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
