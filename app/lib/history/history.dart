/// Read across edits: the derived stream `history(…)`, whose value at kₜ is the selected
/// value read under the program as it was at step k of the trail's current branch.
///
/// ISN has one axis, ₜ; here it is the step index. The study's own scrub position, at which
/// every step is read, is the [HistoryQuery.cursor], so it is not confused with that axis.
/// Nothing here changes ISN, the trail or its file: steps are replayed from recorded
/// [ModelRevision]s through a [StudyEngine] of their own.
library;

import 'dart:async';
import 'dart:convert';

import '../contracts/workbench.dart';
import '../study/composition.dart';
import '../study/engine.dart';
import '../trail/trail_graph.dart';

/// What is read across edits: one stream of the study, read at [cursor] (the study's scrub
/// position) with [view] and its accepted bindings, as they are now.
final class HistoryQuery {
  const HistoryQuery({
    required this.stream,
    required this.cursor,
    required this.view,
    this.expression,
    this.requireStream = true,
  }) : assert(requireStream || expression != null);

  final String stream;
  final AxisCoordinate cursor;
  final ViewState view;

  /// The selected stream's explicit query, if it takes inputs. An independent
  /// expression may use [stream] as its display key when [requireStream] is false.
  final String? expression;
  final bool requireStream;
}

/// Step [index] (kₜ) of the current branch: the trail [node] whose program is read there.
typedef HistoryStep = ({int index, TrailNode node});

/// The reading at one step. [value] is `null` when the step has no reading: its program has
/// errors, does not define the stream, or the core stopped; [why] then says which. A real ISN
/// gap is a reading, not "no reading".
final class HistoryReading {
  const HistoryReading(ReadingValue this.value) : why = null;

  const HistoryReading.none(String this.why) : value = null;

  final ReadingValue? value;
  final String? why;

  bool get hasReading => value != null;

  /// Whether the core said the value is approximate.
  bool get approximate => value?.exact == false;

  /// Readings are the same when their kind and the core's full text are, never by a rounded
  /// number: exact rationals compare as written, approximate values by every digit the core
  /// printed. Any two "no reading" steps are the same.
  bool same(HistoryReading other) =>
      value?.kind == other.value?.kind &&
      value?.display == other.value?.display;

  /// What a person reads: the value's text, or that there is none.
  String get display => value?.display ?? 'no reading';

  @override
  String toString() => value == null ? 'no reading ($why)' : value!.display;
}

/// One line of a source diff.
enum DiffKind { same, removed, added }

typedef DiffLine = ({DiffKind kind, String text});

/// Where the reading changed: at [step], whose edit followed [previous]. [before] is the
/// reading at [previous], [after] the reading at [step].
typedef HistoryChange = ({
  HistoryStep previous,
  HistoryStep step,
  HistoryReading before,
  HistoryReading after,
  List<DiffLine> edit,
});

/// What "find the step where this changed" found.
///
/// Binary search assumes the history changed into the current reading once. When it did not,
/// [change] is still a step where the reading changed, but not necessarily the only one; and
/// when the first step already reads like now, [unchangedFromStart] is true and [change] is
/// `null`, though the value may have changed and changed back. [probes] counts steps read.
typedef HistorySearch = ({
  HistoryChange? change,
  HistoryReading current,
  bool unchangedFromStart,
  int probes,
});

/// Replays the trail's programs to read one value across edits.
///
/// Reads go through their own [StudyEngine], so replaying never supersedes the canvas's read
/// (a study engine answers only its latest read). They are sent one at a time, and each
/// program's frame is kept per (program, view and bindings, cursor, selected query), so a step
/// and repeated search of the same expression is read once.
final class HistoryReplay {
  HistoryReplay(this._engine, {bool ownsEngine = false}) : _owns = ownsEngine;

  /// A replay on a new [IsnStudyEngine]; [module] is as for [IsnStudyEngine.open].
  static Future<HistoryReplay> open({
    String? module,
    Map<String, String> queries = const {},
  }) async => HistoryReplay(
    await IsnStudyEngine.open(module: module, queries: queries),
    ownsEngine: true,
  );

  final StudyEngine _engine;
  final bool _owns;
  final _frames = <String, Future<_Read>>{};
  Future<void> _line = Future.value();
  int _ticket = 0;
  int _reads = 0;

  /// How many reads this replay has sent to its engine.
  int get reads => _reads;

  /// The steps of the current branch: root, through the cursor, to its newest descendants, as
  /// the trail draws its line.
  static List<HistoryStep> steps(TrailGraph trail) => [
    for (final (index, node) in trail.line(trail.cursor).indexed)
      (index: index, node: node),
  ];

  /// The index in [steps] of the trail's cursor.
  static int cursorStep(TrailGraph trail, List<HistoryStep> steps) =>
      steps.indexWhere((step) => step.node.id == trail.cursor);

  /// The reading of [query] under the program of [step].
  Future<HistoryReading> readAt(HistoryStep step, HistoryQuery query) async {
    final model = step.node.context.model;
    final read = await (_frames[_key(model, query)] ??= _serial(
      () => _read(model, query),
    ));
    return read.reading(query.stream);
  }

  /// Every step's reading, in order. [onRead] sees each as it arrives.
  Future<List<HistoryReading>> readAll(
    List<HistoryStep> steps,
    HistoryQuery query, {
    void Function(int index, HistoryReading reading)? onRead,
  }) async {
    final readings = <HistoryReading>[];
    for (final step in steps) {
      final reading = await readAt(step, query);
      onRead?.call(step.index, reading);
      readings.add(reading);
    }
    return readings;
  }

  /// Binary search over steps `0..current` for a step whose edit made the reading what it is at
  /// [current]. See [HistorySearch] for what it can and cannot promise.
  Future<HistorySearch> findChange(
    List<HistoryStep> steps,
    int current,
    HistoryQuery query,
  ) async {
    var probes = 0;
    Future<HistoryReading> at(int index) {
      probes++;
      return readAt(steps[index], query);
    }

    final now = await at(current);
    if (current == 0) {
      return (
        change: null,
        current: now,
        unchangedFromStart: true,
        probes: probes,
      );
    }
    var lo = 0;
    var hi = current;
    var before = await at(lo);
    if (before.same(now)) {
      return (
        change: null,
        current: now,
        unchangedFromStart: true,
        probes: probes,
      );
    }
    // Invariant: lo reads differently from now, hi reads like now.
    while (hi - lo > 1) {
      final mid = lo + (hi - lo) ~/ 2;
      final reading = await at(mid);
      if (reading.same(now)) {
        hi = mid;
      } else {
        lo = mid;
        before = reading;
      }
    }
    return (
      change: _change(steps[lo], steps[hi], before, now),
      current: now,
      unchangedFromStart: false,
      probes: probes,
    );
  }

  /// Every step whose reading differs from the step before it, in order: a linear scan, over
  /// cached readings where they exist.
  Future<List<HistoryChange>> everyChange(
    List<HistoryStep> steps,
    HistoryQuery query,
  ) async {
    final readings = await readAll(steps, query);
    return [
      for (var i = 1; i < steps.length; i++)
        if (!readings[i].same(readings[i - 1]))
          _change(steps[i - 1], steps[i], readings[i - 1], readings[i]),
    ];
  }

  Future<void> close() async {
    final engine = _engine;
    if (_owns && engine is IsnStudyEngine) await engine.close();
  }

  HistoryChange _change(
    HistoryStep previous,
    HistoryStep step,
    HistoryReading before,
    HistoryReading after,
  ) => (
    previous: previous,
    step: step,
    before: before,
    after: after,
    edit: diffLines(
      previous.node.context.model.source,
      step.node.context.model.source,
    ),
  );

  Future<T> _serial<T>(Future<T> Function() work) {
    final result = _line.then((_) => work());
    _line = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<_Read> _read(ModelRevision model, HistoryQuery query) async {
    for (var attempt = 0; ; attempt++) {
      _reads++;
      try {
        final request = (
          ticket: ++_ticket,
          context: (model: model, view: query.view, coordinate: query.cursor),
        );
        final engine = _engine;
        if (query.expression != null && engine is! IsnStudyEngine) {
          return const _Read.failed('the engine cannot read an explicit query');
        }
        return _Read.frame(
          await (engine is IsnStudyEngine && query.expression != null
              ? engine.readWithQueries(
                  request,
                  {query.stream: query.expression!},
                  includeUnlisted: query.requireStream
                      ? const {}
                      : {query.stream},
                )
              : engine.read(request)),
        );
      } on StudySuperseded {
        // Only this replay reads on its engine, so read again, once.
        if (attempt > 0) return const _Read.failed('the read was superseded');
      } on Object catch (error) {
        return _Read.failed('the core stopped: $error');
      }
    }
  }

  static String _key(ModelRevision model, HistoryQuery query) {
    final HistoryQuery(:cursor, :view, :expression) = query;
    final bindings = view.acceptedBindings;
    return jsonEncode([
      model.study,
      model.source,
      [
        for (final entry
            in model.inputs.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key)))
          [entry.key, entry.value],
      ],
      [for (final artifact in model.imports) _artifactKey(artifact)],
      view.id,
      view.source,
      view.query,
      query.stream,
      expression,
      query.requireStream,
      if (bindings != null)
        [
          bindings.id,
          for (final binding in bindings.bindings)
            [binding.name, binding.expression],
        ],
      cursor.key,
    ]);
  }

  static List<String> _artifactKey(ImportArtifact artifact) => [
    artifact.destination.name,
    switch (artifact.source) {
      PinnedRepositoryFile(
        :final owner,
        :final repository,
        :final path,
        :final sha,
      ) =>
        '$owner/$repository/$path@$sha',
      LocalImportFile(:final name, :final contentId) => '$name#$contentId',
    },
    artifact.content,
  ];
}

/// One program's frame, or why it has none.
final class _Read {
  const _Read.frame(ReadFrame this._frame) : _failure = null;

  const _Read.failed(String this._failure) : _frame = null;

  final ReadFrame? _frame;
  final String? _failure;

  HistoryReading reading(String stream) {
    final frame = _frame;
    if (frame == null) return HistoryReading.none(_failure!);
    final (:model, :view, coordinate: _) = frame.request.context;
    final errors = frame.diagnostics.where(
      (d) => d.severity == DiagnosticSeverity.error,
    );
    // The view's own errors are not the program's: the stream may still read.
    final shown = viewDocument(model.study, view);
    final programError = errors
        .where((d) => d.range != null && d.range!.document != shown)
        .firstOrNull;
    if (programError != null) {
      return HistoryReading.none(
        'the program has errors: ${programError.message}',
      );
    }
    final value = frame.readings[stream];
    if (value == null) {
      final unplaced = errors.where((d) => d.range == null).firstOrNull;
      return HistoryReading.none(
        unplaced == null
            ? '`$stream` is not defined at this step'
            : 'the program has errors: ${unplaced.message}',
      );
    }
    if (value.kind == ReadingKind.error) {
      return HistoryReading.none(value.display);
    }
    return HistoryReading(value);
  }
}

/// A line diff of [before] into [after]: common lines kept, the rest removed, then added.
List<DiffLine> diffLines(String before, String after) {
  final a = const LineSplitter().convert(before);
  final b = const LineSplitter().convert(after);
  var prefix = 0;
  while (prefix < a.length && prefix < b.length && a[prefix] == b[prefix]) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < a.length - prefix &&
      suffix < b.length - prefix &&
      a[a.length - 1 - suffix] == b[b.length - 1 - suffix]) {
    suffix++;
  }
  final x = a.sublist(prefix, a.length - suffix);
  final y = b.sublist(prefix, b.length - suffix);
  final middle = <DiffLine>[];
  if (x.length * y.length > 250000) {
    middle
      ..addAll([for (final line in x) (kind: DiffKind.removed, text: line)])
      ..addAll([for (final line in y) (kind: DiffKind.added, text: line)]);
  } else {
    // Longest common subsequence of the changed middle, walked from the start.
    final lcs = List.generate(
      x.length + 1,
      (_) => List.filled(y.length + 1, 0),
    );
    for (var i = x.length - 1; i >= 0; i--) {
      for (var j = y.length - 1; j >= 0; j--) {
        lcs[i][j] = x[i] == y[j]
            ? lcs[i + 1][j + 1] + 1
            : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
      }
    }
    var i = 0;
    var j = 0;
    while (i < x.length || j < y.length) {
      if (i < x.length && j < y.length && x[i] == y[j]) {
        middle.add((kind: DiffKind.same, text: x[i]));
        i++;
        j++;
      } else if (i < x.length &&
          (j == y.length || lcs[i + 1][j] >= lcs[i][j + 1])) {
        middle.add((kind: DiffKind.removed, text: x[i++]));
      } else {
        middle.add((kind: DiffKind.added, text: y[j++]));
      }
    }
  }
  return [
    for (final line in a.take(prefix)) (kind: DiffKind.same, text: line),
    ...middle,
    for (final line in a.skip(a.length - suffix))
      (kind: DiffKind.same, text: line),
  ];
}

/// Where to place [display] on a plot, or `null` when it is not a plain number. Only the plot
/// uses this projection; readings are compared and shown by their exact text.
double? plotNumber(String display) {
  final text = display.replaceAll('−', '-').replaceAll(' ', '');
  final slash = text.indexOf('/');
  if (slash > 0) {
    final n = num.tryParse(text.substring(0, slash));
    final d = num.tryParse(text.substring(slash + 1));
    if (n == null || d == null || d == 0) return null;
    return n / d;
  }
  return double.tryParse(text);
}
