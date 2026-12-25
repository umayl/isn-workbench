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

/// The stream of [solver] to call: its only stream with inputs, or the one named like the call.
/// With several candidates nothing is guessed.
OutlineStream chooseSolverStream(
  List<OutlineStream> streams,
  String callee,
  String document,
) {
  final named = streams.where((s) => s.name == callee).toList();
  if (named.length == 1) return named.single;
  final callable = streams.where((s) => s.params.isNotEmpty).toList();
  if (callable.length == 1) return callable.single;
  if (callable.isEmpty) {
    throw IntakeIssue(
      IntakeProblem.wrongKind,
      '$document defines no stream with inputs, so it is not a solver.',
    );
  }
  throw IntakeIssue(
    IntakeProblem.missingArgument,
    '$document defines several solvers (${callable.map((s) => '`${s.name}`').join(', ')}); '
    'import the file that holds the one to use.',
  );
}

/// The call rewritten to [solver]: the callee renamed, every written input kept verbatim, and
/// [stepWidth] (`name = expression`, naming one of the solver's inputs) written where the user
/// put it. An input the call does not write is never filled in.
String proposeSolverSource(
  String source,
  SolverCall call,
  OutlineStream solver, {
  String? stepWidth,
}) {
  final inputs = [
    for (final p in solver.params) p.anchor ? '${p.name}ₜ' : p.name,
  ];
  final arguments = [
    for (final a in call.arguments) source.substring(a.start, a.end),
  ];
  if (stepWidth != null) {
    final match = RegExp(r'^\s*([^\s=:]+)\s*[=:]\s*(\S.*?)\s*$').firstMatch(stepWidth);
    if (match == null) {
      throw IntakeIssue(
        IntakeProblem.missingArgument,
        'Write the step width as `input = value`, naming one of '
        '`${solver.name}(${inputs.join(', ')})`, so it is not placed by guessing.',
      );
    }
    final name = match.group(1)!.replaceAll('ₜ', '').replaceAll('_t', '');
    final index = solver.params.indexWhere((p) => p.name == name);
    if (index < 0) {
      throw IntakeIssue(
        IntakeProblem.missingArgument,
        '`${solver.name}` has no input `$name`; its inputs are ${inputs.join(', ')}.',
      );
    }
    if (index < arguments.length) {
      arguments[index] = match.group(2)!;
    } else if (index == arguments.length) {
      arguments.add(match.group(2)!);
    } else {
      throw IntakeIssue(
        IntakeProblem.missingArgument,
        'The call writes ${arguments.length} inputs; `${solver.name}` also needs '
        '${inputs.sublist(arguments.length, index).join(', ')} before `$name`.',
      );
    }
  }
  if (arguments.length > inputs.length) {
    throw IntakeIssue(
      IntakeProblem.wrongKind,
      'The call writes ${arguments.length} inputs, but `${solver.name}` takes '
      '${inputs.length}: ${inputs.join(', ')}.',
    );
  }
  if (arguments.length < inputs.length) {
    throw IntakeIssue(
      IntakeProblem.missingArgument,
      '`${solver.name}` needs ${inputs.sublist(arguments.length).join(', ')}, '
      'which the call does not write. Nothing is defaulted: write them in the call'
      '${arguments.length + 1 == inputs.length ? ' or as the step width' : ''}.',
    );
  }
  final start = call.callee.start;
  final end = call.arguments.isEmpty
      ? source.indexOf(')', call.callee.end) + 1
      : source.indexOf(')', call.arguments.last.end) + 1;
  return source.replaceRange(
    start,
    end,
    _rewrite(source, call, solver.name, arguments, end),
  );
}

String _rewrite(
  String source,
  SolverCall call,
  String name,
  List<String> arguments,
  int end,
) {
  // Keep the call's own spacing between inputs where it wrote them.
  final first = call.arguments.firstOrNull?.start ?? call.callee.end + 1;
  final last = call.arguments.lastOrNull?.end ?? call.callee.end + 1;
  final out = StringBuffer(name)
    ..write(source.substring(call.callee.end, first));
  for (var i = 0; i < arguments.length; i++) {
    if (i > 0) {
      out.write(
        i < call.arguments.length
            ? source.substring(call.arguments[i - 1].end, call.arguments[i].start)
            : ', ',
      );
    }
    out.write(arguments[i]);
  }
  out.write(source.substring(last, end));
  return out.toString();
}

/// The ranges of [model]'s source a solver preview touches, for the trail.
List<SourceRange> solverTouched(String document, SolverCall call) => [
  (document: document, start: call.callee.start, end: call.callee.end),
];
