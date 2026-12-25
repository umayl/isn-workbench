import '../contracts/workbench.dart';
import 'intake_issue.dart';
import 'layers.dart';

typedef _Span = ({int start, int end});

/// A call `name(arg, …)` inside a source, with UTF-16 ranges into that source.
typedef SolverCall = ({_Span callee, List<_Span> arguments});

/// Reads the call at [start, end) of [source]. The range must be exactly one call.
SolverCall parseCall(String source, int start, int end) {
  Never refuse(String why) => throw IntakeIssue(
    IntakeProblem.wrongKind,
    'The selected text `${source.substring(start, end)}` $why.',
  );
  while (start < end && source[start].trim().isEmpty) {
    start++;
  }
  while (end > start && source[end - 1].trim().isEmpty) {
    end--;
  }
  final open = source.indexOf('(', start);
  if (open <= start || open >= end || source[end - 1] != ')') {
    refuse('is not a call such as `euler(decay, 1, 1/4, 0)`');
  }
  final callee = (start: start, end: open);
  if (source.substring(start, open).contains(RegExp(r'[\s,()\[\]{}:]'))) {
    refuse('does not start with the name it calls');
  }
  final arguments = <_Span>[];
  var depth = 0;
  var argumentStart = open + 1;
  void close(int at) {
    var s = argumentStart, e = at;
    while (s < e && source[s].trim().isEmpty) {
      s++;
    }
    while (e > s && source[e - 1].trim().isEmpty) {
      e--;
    }
    if (s == e) refuse('has an empty input');
    arguments.add((start: s, end: e));
  }

  for (var i = open + 1; i < end - 1; i++) {
    switch (source[i]) {
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        if (--depth < 0) refuse('has unbalanced brackets');
      case ',' when depth == 0:
        close(i);
        argumentStart = i + 1;
    }
  }
  if (depth != 0) refuse('has unbalanced brackets');
  if (source.substring(open + 1, end - 1).trim().isNotEmpty) close(end - 1);
  return (callee: callee, arguments: List.unmodifiable(arguments));
}

/// The stream named [stream] in [solver], which must take inputs. Nothing is chosen for the
/// user: a name the file does not define is an error that lists what it does define.
OutlineStream solverStream(
  List<OutlineStream> streams,
  String stream,
  String document,
) {
  final callable = streams.where((s) => s.params.isNotEmpty).toList();
  final named = callable.where((s) => s.name == stream).firstOrNull;
  if (named != null) return named;
  throw IntakeIssue(
    IntakeProblem.wrongKind,
    callable.isEmpty
        ? '$document defines no stream with inputs, so it is not a solver.'
        : '$document does not define a solver `$stream`; it defines '
              '${callable.map((s) => '`${s.name}`').join(', ')}.',
  );
}

String _bare(String name) => name.endsWith('ₜ')
    ? name.substring(0, name.length - 1)
    : name.endsWith('_t')
    ? name.substring(0, name.length - 2)
    : name;

/// The call rewritten to [solver].
///
/// Each input of [solver] takes, by name, the expression the user wrote in [arguments], or else
/// the expression the call already writes for the input of that name in the call's current
/// definition ([calleeInputs], in its declared order). An input with neither is an error, as is
/// an argument naming no input, or a written input the new solver would drop. Nothing is
/// defaulted and nothing is matched by position across different solvers.
String proposeSolverSource(
  String source,
  SolverCall call, {
  required OutlineStream solver,
  required List<String>? calleeInputs,
  required Map<String, String> arguments,
}) {
  final inputs = [for (final p in solver.params) p.name];
  String shown(String name) =>
      solver.params.any((p) => p.name == name && p.anchor) ? '$nameₜ' : name;
  final signature = '`${solver.name}(${inputs.map(shown).join(', ')})`';
  final given = <String, String>{};
  for (final MapEntry(:key, :value) in arguments.entries) {
    final name = _bare(key.trim());
    if (!inputs.contains(name)) {
      throw IntakeIssue(
        IntakeProblem.missingArgument,
        '$signature has no input `$name`.',
      );
    }
    if (value.trim().isEmpty) {
      throw IntakeIssue(
        IntakeProblem.missingArgument,
        'Write a value for `$name`; it is not defaulted.',
      );
    }
    given[name] = value.trim();
  }
  final written = <String, String>{};
  if (call.arguments.isNotEmpty) {
    if (calleeInputs == null) {
      throw IntakeIssue(
        IntakeProblem.missingArgument,
        'The current callee `${source.substring(call.callee.start, call.callee.end)}` '
        'has no definition here to name its inputs, so the written inputs cannot be '
        'carried over. Write every input of $signature.',
      );
    }
    if (calleeInputs.length != call.arguments.length) {
      throw IntakeIssue(
        IntakeProblem.wrongKind,
        'The call writes ${call.arguments.length} inputs, but its definition takes '
        '${calleeInputs.length}.',
      );
    }
    for (final (i, a) in call.arguments.indexed) {
      written[_bare(calleeInputs[i])] = source.substring(a.start, a.end);
    }
  }
  final dropped = [
    for (final name in written.keys)
      if (!inputs.contains(name)) '`$name`',
  ];
  if (dropped.isNotEmpty) {
    throw IntakeIssue(
      IntakeProblem.wrongKind,
      '$signature has no input for what the call writes as ${dropped.join(', ')}.',
    );
  }
  final missing = [
    for (final name in inputs)
      if (!given.containsKey(name) && !written.containsKey(name)) '`${shown(name)}`',
  ];
  if (missing.isNotEmpty) {
    throw IntakeIssue(
      IntakeProblem.missingArgument,
      '$signature needs ${missing.join(', ')}, which the call does not write. '
      'Nothing is defaulted: give ${missing.length == 1 ? 'it' : 'them'} a value.',
    );
  }
  final end = call.arguments.isEmpty
      ? source.indexOf(')', call.callee.end) + 1
      : source.indexOf(')', call.arguments.last.end) + 1;
  final values = [for (final name in inputs) given[name] ?? written[name]!];
  return source.replaceRange(
    call.callee.start,
    end,
    '${solver.name}(${values.join(', ')})',
  );
}

/// The ranges of [model]'s source a solver preview touches, for the trail.
List<SourceRange> solverTouched(String document, SolverCall call) => [
  (document: document, start: call.callee.start, end: call.callee.end),
];
