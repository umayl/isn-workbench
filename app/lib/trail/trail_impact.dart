import '../contracts/workbench.dart';
import 'trail_graph.dart';

/// Names the immutable document that holds [model]'s source, as used in
/// provenance ranges. The engine owns this naming; see the trail's contract
/// request for a canonical name.
typedef ModelDocument = String Function(ModelRevision model);

String revisionDocument(ModelRevision model) => '${model.study}:${model.id}';

enum Certainty { known, unknown }

/// What moving the display from one context to another would change, judged
/// only from recorded contexts and the current frame's provenance.
typedef TrailImpact = ({
  /// Changed span of the current source, half-open UTF-16, or null.
  SourceRange? sourceChange,
  Set<String> inputsChanged,
  bool importsChanged,
  ({String from, String to})? view,
  ({String from, String to})? coordinate,

  /// Marks whose recorded dependencies meet the change ([Certainty.known])
  /// or whose dependencies are not known ([Certainty.unknown]).
  Map<String, Certainty> marks,

  /// Readings whose winning entry meets the change ([Certainty.known]) or
  /// that may still change through something they read ([Certainty.unknown]).
  Map<String, Certainty> readings,

  /// Later steps that stay on the trail (a return never removes them).
  int laterSteps,
});

extension TrailImpactText on TrailImpact {
  bool get changesModel =>
      sourceChange != null || inputsChanged.isNotEmpty || importsChanged;

  bool get isEmpty => !changesModel && view == null && coordinate == null;

  /// One short line, in the order a reader needs: results, then context.
  String describe() {
    if (isEmpty) return 'Nothing shown would change';
    final parts = <String>[];
    final knownReadings = _named(readings, Certainty.known);
    final maybeReadings = _named(readings, Certainty.unknown);
    if (coordinate case (:final from, :final to)) {
      parts.add('every reading moves from $from to $to');
    } else if (knownReadings.isNotEmpty || maybeReadings.isNotEmpty) {
      if (knownReadings.isNotEmpty) {
        parts.add('${knownReadings.join(', ')} changes');
      }
      if (maybeReadings.isNotEmpty) {
        parts.add('${maybeReadings.join(', ')} may change');
      }
    } else if (!changesModel) {
      parts.add('readings unchanged');
    }
    final knownMarks = _named(marks, Certainty.known).length;
    final maybeMarks = _named(marks, Certainty.unknown).length;
    if (view case (:final from, :final to)) {
      parts.add('drawn with $to instead of $from');
    } else if (coordinate == null && (knownMarks > 0 || maybeMarks > 0)) {
      if (knownMarks > 0) parts.add('${_count(knownMarks, 'mark')} redrawn');
      if (maybeMarks > 0) {
        parts.add('${_count(maybeMarks, 'mark')} with unknown dependencies');
      }
    }
    if (sourceChange != null) parts.add('source differs');
    if (inputsChanged.isNotEmpty) {
      parts.add('inputs ${(inputsChanged.toList()..sort()).join(', ')} differ');
    }
    if (importsChanged) parts.add('imports differ');
    final first = parts.first;
    return [
      '${first[0].toUpperCase()}${first.substring(1)}',
      ...parts.skip(1),
    ].join(' · ');
  }
}

List<String> _named(Map<String, Certainty> of, Certainty certainty) => [
  for (final MapEntry(:key, :value) in of.entries)
    if (value == certainty) key,
]..sort();

String _count(int n, String noun) => n == 1 ? '1 $noun' : '$n ${noun}s';

/// The impact of returning to [target] from the cursor, before committing.
TrailImpact returnImpact(
  TrailGraph graph,
  TrailId target, {
  required TrailContext displayed,
  ReadFrame? frame,
  ModelDocument documentOf = revisionDocument,
}) {
  final impact = contextImpact(
    displayed,
    graph.nodes[target]!.context,
    frame: frame,
    documentOf: documentOf,
  );
  return (
    sourceChange: impact.sourceChange,
    inputsChanged: impact.inputsChanged,
    importsChanged: impact.importsChanged,
    view: impact.view,
    coordinate: impact.coordinate,
    marks: impact.marks,
    readings: impact.readings,
    laterSteps: graph.descendantCount(target),
  );
}

/// The impact of a not-yet-published draft on the current frame.
TrailImpact draftImpact(
  Draft draft, {
  required TrailContext displayed,
  ReadFrame? frame,
  ModelDocument documentOf = revisionDocument,
}) => contextImpact(
  displayed,
  (
    model: (
      study: displayed.model.study,
      id: displayed.model.id,
      source: draft.source,
      inputs: displayed.model.inputs,
      imports: displayed.model.imports,
    ),
    view: displayed.view,
    coordinate: displayed.coordinate,
  ),
  frame: frame,
  documentOf: documentOf,
);

TrailImpact contextImpact(
  TrailContext from,
  TrailContext to, {
  ReadFrame? frame,
  ModelDocument documentOf = revisionDocument,
}) {
  final document = documentOf(from.model);
  final change = changedSpan(document, from.model.source, to.model.source);
  final inputs = {
    for (final name in {...from.model.inputs.keys, ...to.model.inputs.keys})
      if (from.model.inputs[name] != to.model.inputs[name]) name,
  };
  final imports = !sameContent(
    (
      study: '',
      id: 0,
      source: '',
      inputs: const {},
      imports: from.model.imports,
    ),
    (study: '', id: 0, source: '', inputs: const {}, imports: to.model.imports),
  );
  final modelChanges = change != null || inputs.isNotEmpty || imports;
  // Inputs and imports have no span in the source, so nothing is known about
  // what they reach.
  final opaque = inputs.isNotEmpty || imports;
  final marks = <String, Certainty>{};
  final readings = <String, Certainty>{};
  if (frame != null && modelChanges) {
    for (final mark in frame.marks) {
      final dependencies = mark.provenance.dependencies;
      if (dependencies == null || opaque) {
        marks[mark.id] = Certainty.unknown;
      } else if (change != null && dependencies.any((r) => meets(r, change))) {
        marks[mark.id] = Certainty.known;
      }
    }
    for (final MapEntry(:key, :value) in frame.readings.entries) {
      final from = value.from;
      readings[key] = change != null && from != null && meets(from, change)
          ? Certainty.known
          : Certainty.unknown;
    }
  }
  final sameView =
      from.view.id == to.view.id &&
      from.view.source == to.view.source &&
      from.view.query == to.view.query &&
      from.view.acceptedBindings?.id == to.view.acceptedBindings?.id;
  return (
    sourceChange: change,
    inputsChanged: inputs,
    importsChanged: imports,
    view: sameView ? null : (from: from.view.label, to: to.view.label),
    coordinate: from.coordinate.key == to.coordinate.key
        ? null
        : (from: from.coordinate.display, to: to.coordinate.display),
    marks: Map.unmodifiable(marks),
    readings: Map.unmodifiable(readings),
    laterSteps: 0,
  );
}

/// The one span of [before] that differs from [after], by common prefix and
/// suffix of UTF-16 code units. Null when equal. An insertion is empty.
SourceRange? changedSpan(String document, String before, String after) {
  if (before == after) return null;
  final limit = before.length < after.length ? before.length : after.length;
  var prefix = 0;
  while (prefix < limit &&
      before.codeUnitAt(prefix) == after.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < limit - prefix &&
      before.codeUnitAt(before.length - 1 - suffix) ==
          after.codeUnitAt(after.length - 1 - suffix)) {
    suffix++;
  }
  return (document: document, start: prefix, end: before.length - suffix);
}

/// Whether [range] meets [change] in the same document. An empty change (an
/// insertion) meets a range that contains or touches it.
bool meets(SourceRange range, SourceRange change) {
  if (range.document != change.document) return false;
  if (change.start == change.end) {
    return range.start <= change.start && change.start <= range.end;
  }
  return range.start < change.end && change.start < range.end;
}
