import 'dart:convert';

import 'package:isn_core/isn_core.dart';

/// One core token, in half-open UTF-16 offsets of the exact source.
typedef SemanticSpan = ({
  int start,
  int end,
  String kind,
  List<String> modifiers,
});

typedef SourceSemanticsResult = ({String source, List<SemanticSpan> spans});

abstract interface class SourceSemantics {
  /// Returns null only when the request was dropped. Failures are errors.
  Future<SourceSemanticsResult?> resolve(String source);
}

/// Requests the core's semantic tokens on a dedicated latest-wins line.
/// The caller owns and closes [core].
final class CoreTokenSemantics implements SourceSemantics {
  CoreTokenSemantics(IsnCore core) : _respond = core.respond;

  /// Allows a host to supply the same request/answer transport independently.
  CoreTokenSemantics.withResponder(this._respond);

  final Future<Answer> Function(String request) _respond;

  @override
  Future<SourceSemanticsResult?> resolve(String source) async {
    final answer = await _respond(
      jsonEncode({'source': source, 'semantic_tokens': true}),
    );
    switch (answer) {
      case Dropped():
        return null;
      case Unreadable(:final reason):
        throw StateError('Semantic token request unreadable: $reason');
      case Failed(:final message):
        throw StateError('Semantic token request failed: $message');
      case Responded(:final json):
        final response = jsonDecode(json) as Map<String, dynamic>;
        if (response['isn_json'] != 0) {
          throw FormatException(
            'Unsupported ISN JSON version: ${response['isn_json']}',
          );
        }
        return (
          source: source,
          spans: semanticTokenSpans(source, response['semantic_tokens']),
        );
    }
  }
}

/// Converts core line/UTF-16 positions without changing or interpreting text.
List<SemanticSpan> semanticTokenSpans(String source, Object? tokens) {
  if (tokens is! List) {
    throw const FormatException('Missing semantic_tokens array');
  }
  final lines = <(int, int)>[];
  var start = 0;
  for (var i = 0; i < source.length; i++) {
    final unit = source.codeUnitAt(i);
    if (unit == 13 || unit == 10) {
      lines.add((start, i));
      if (unit == 13 &&
          i + 1 < source.length &&
          source.codeUnitAt(i + 1) == 10) {
        i++;
      }
      start = i + 1;
    }
  }
  lines.add((start, source.length));

  int position(Object? value) {
    if (value is! Map || value['line'] is! int || value['character'] is! int) {
      throw const FormatException('Invalid semantic token position');
    }
    final line = value['line'] as int;
    final character = value['character'] as int;
    if (line < 0 || line >= lines.length || character < 0) {
      throw const FormatException('Semantic token position outside source');
    }
    final (first, last) = lines[line];
    final offset = first + character;
    if (offset > last ||
        (offset > first &&
            offset < last &&
            source.codeUnitAt(offset - 1) >= 0xD800 &&
            source.codeUnitAt(offset - 1) <= 0xDBFF &&
            source.codeUnitAt(offset) >= 0xDC00 &&
            source.codeUnitAt(offset) <= 0xDFFF)) {
      throw const FormatException('Semantic token position outside source');
    }
    return offset;
  }

  final spans = <SemanticSpan>[];
  var previousEnd = 0;
  for (final token in tokens) {
    if (token is! Map ||
        token['kind'] is! String ||
        token['modifiers'] is! List ||
        token['span'] is! Map) {
      throw const FormatException('Invalid semantic token');
    }
    final modifiers = token['modifiers'] as List;
    if (modifiers.any((item) => item is! String)) {
      throw const FormatException('Invalid semantic token modifiers');
    }
    final range = token['span'] as Map;
    final first = position(range['start']);
    final last = position(range['end']);
    if (first < previousEnd || first >= last) {
      throw const FormatException('Unordered or empty semantic token');
    }
    spans.add((
      start: first,
      end: last,
      kind: token['kind'] as String,
      modifiers: List<String>.unmodifiable(modifiers.cast<String>()),
    ));
    previousEnd = last;
  }
  return List.unmodifiable(spans);
}
