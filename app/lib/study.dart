import 'dart:convert';
import 'dart:ui';

import 'package:isn_core/isn_core.dart';

import 'study/reading_notation.dart';

export 'study/composition.dart'
    show
        Composition,
        CompositionPart,
        bindingDocument,
        draftDocument,
        importDocument,
        inputDocument,
        modelDocument,
        viewDocument;
export 'study/engine.dart';
export 'study/export.dart';
export 'study/playback.dart';
export 'study/reading_notation.dart';

// This study's declared domain and bounds; see app/README.md.
const studyAsset = 'assets/studies/falling-ball.isn';
const firstTime = 0;
const lastTime = 5;
const stepsPerSecond = 100;
const baselineRadius = 10.0;
const maxHeight = 10.0;
const viewExtent = baselineRadius + maxHeight;

String timeAt(int step) => (step / stepsPerSecond).toStringAsFixed(2);

typedef _Json = Map<String, dynamic>;

String studyRequest(String source, String query, int step) =>
    jsonEncode({'source': source, 'query': query, 'at': timeAt(step)});

final class StudyIssue implements Exception {
  const StudyIssue(this.message);

  final String message;
}

_Json _readAnswer(Answer answer, String version, List<String> warnings) {
  final json = switch (answer) {
    Responded(:final json) => json,
    Failed(:final message) => throw StudyIssue(message),
    Unreadable(:final reason) => throw StudyIssue(reason),
    Dropped() => throw StateError('A superseded read has no result'),
  };
  final response = jsonDecode(json) as _Json;
  if (response[version] != 0) {
    throw const StudyIssue('Unsupported reading format.');
  }
  for (final item in response['diagnostics'] as List) {
    final diagnostic = item as _Json;
    final message = diagnostic['message'] as String;
    if (diagnostic['severity'] == 'error') throw StudyIssue(message);
    if (!warnings.contains(message)) warnings.add(message);
  }
  return response;
}

final class OrbitReading {
  OrbitReading(Answer answer, this.step) {
    final scene = _readAnswer(answer, 'visn_scene', warnings);
    final at = scene['at'] as _Json?;
    if (at == null || at['float'] != step / stepsPerSecond) {
      throw const StudyIssue('VISN did not read the selected coordinate.');
    }
    time = readingNotation(at['display'] as String);
    final marks = (scene['marks'] as List).cast<_Json>();
    if (marks.isEmpty ||
        (marks.length == 1 && marks.single['drawn'] == false)) {
      throw StudyIssue('No VISN dot at t = $time s.');
    }
    if (marks.length != 1 ||
        marks.single['mark'] != 'dot' ||
        marks.single['drawn'] != true) {
      throw const StudyIssue('This study expects one VISN dot.');
    }
    final x = _position(marks.single, 'x');
    final y = _position(marks.single, 'y');
    point = Offset(x.$1, y.$1);
    xLabel = x.$2;
    yLabel = y.$2;
  }

  final int step;
  late final String time;
  late final Offset point;
  late final String xLabel;
  late final String yLabel;
  final warnings = <String>[];

  String readHeight(Answer answer) {
    final response = _readAnswer(answer, 'isn_json', warnings);
    final reading = response['reading'] as _Json;
    final value = reading['value'] as _Json?;
    if (reading['kind'] != 'value' || value?['type'] != 'number') {
      throw StudyIssue('No numeric height at t = $time s.');
    }
    return readingNotation(value!['display'] as String);
  }

  (double, String) _position(_Json mark, String axis) {
    final position = mark[axis] as _Json;
    final value = position['value'] as _Json?;
    final coordinate = value?['float'] as num?;
    if (position['kind'] != 'number' ||
        coordinate == null ||
        !coordinate.isFinite) {
      throw StudyIssue('The VISN dot has no finite $axis position.');
    }
    if (value!['exact'] == true) {
      return (
        coordinate.toDouble(),
        readingNotation(value['display'] as String),
      );
    }
    final decimal = coordinate.toStringAsFixed(2);
    return (
      coordinate.toDouble(),
      '≈ ${decimal == '-0.00' ? '0.00' : readingNotation(decimal)}',
    );
  }
}
