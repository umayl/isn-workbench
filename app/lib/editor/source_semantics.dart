import 'dart:convert';

import 'package:isn_core/isn_core.dart';

import 'isn_lexer.dart';

/// A name whose meaning the core reported, in UTF-16 offsets of [source].
typedef SemanticSpan = ({int start, int end, NameRole role, bool anchor});

/// Names the core resolved for one exact source text.
typedef SourceSemanticsResult = ({String source, List<SemanticSpan> spans});

/// Where semantic highlighting comes from. The editor falls back to the
/// lexer for anything it does not cover, and while it has not answered.
abstract interface class SourceSemantics {
  /// Returns `null` when the answer was superseded or is unavailable.
  Future<SourceSemanticsResult?> resolve(String source);
}

/// Semantic names from the core's outline (`isn::api::respond` with
/// `outline: true`): every stream and binding the core defines, and every
/// input with whether it is an anchor. Uses of an input inside its stream
/// are resolved against that stream's span.
///
/// The pinned core has no semantic-token field yet (design record §66);
/// when it gains one, this is the only place that changes.
final class CoreOutlineSemantics implements SourceSemantics {
  CoreOutlineSemantics(this.core);

  /// A core of the editor's own, so its requests never drop the reader's.
  final IsnCore core;

  @override
  Future<SourceSemanticsResult?> resolve(String source) async {
    final Answer answer;
    try {
      answer = await core.respond(
        jsonEncode({'source': source, 'outline': true}),
      );
    } on Object {
      return null;
    }
    if (answer is! Responded) return null;
    final json = jsonDecode(answer.json) as Map<String, dynamic>;
    if (json['isn_json'] != 0) return null;
    final outline = json['outline'] as Map<String, dynamic>?;
    if (outline == null) return null;
    return (source: source, spans: outlineSpans(source, outline));
  }
}

/// Maps a core outline to semantic spans over [source].
List<SemanticSpan> outlineSpans(String source, Map<String, dynamic> outline) {
  final offsets = Utf16Offsets(source);
  final spans = <SemanticSpan>[];
  final tokens = lex(source);
  for (final stream
      in (outline['streams'] as List).cast<Map<String, dynamic>>()) {
    final name = _range(stream['name_span'], offsets);
    if (name != null) {
      spans.add((
        start: name.$1,
        end: name.$2,
        role: NameRole.definition,
        anchor: false,
      ));
    }
    final body = _range(stream['span'], offsets);
    final inputs = <String, bool>{};
    for (final param
        in (stream['params'] as List).cast<Map<String, dynamic>>()) {
      final range = _range(param['span'], offsets);
      final text = param['name'] as String;
      final anchor = param['anchor'] == true;
      inputs[text] = anchor;
      if (range != null && source.startsWith(text, range.$1)) {
        spans.add((
          start: range.$1,
          end: range.$1 + text.length,
          role: NameRole.parameter,
          anchor: anchor,
        ));
      }
    }
    if (body == null || inputs.isEmpty) continue;
    for (final token in tokens) {
      if (token.kind != TokenKind.name ||
          token.start < body.$1 ||
          token.end > body.$2 ||
          token.role == NameRole.key) {
        continue;
      }
      final anchor = inputs[token.of(source)];
      if (anchor != null) {
        spans.add((
          start: token.start,
          end: token.end,
          role: NameRole.parameter,
          anchor: anchor,
        ));
      }
    }
  }
  spans.sort((a, b) => a.start.compareTo(b.start));
  return spans;
}

(int, int)? _range(Object? span, Utf16Offsets offsets) {
  if (span is! Map<String, dynamic> || span['in'] != 'source') return null;
  final start = offsets.fromByte(span['start'] as int);
  final end = offsets.fromByte(span['end'] as int);
  if (start == null || end == null || end < start) return null;
  return (start, end);
}

/// Converts the core's UTF-8 byte offsets to UTF-16 offsets of one text.
final class Utf16Offsets {
  Utf16Offsets(String text) {
    var byte = 0;
    for (var i = 0; i < text.length; i++) {
      _byUtf16.add(byte);
      final c = text.codeUnitAt(i);
      if (c >= 0xD800 && c <= 0xDBFF && i + 1 < text.length) {
        _byUtf16.add(byte);
        i++;
        byte += 4;
      } else {
        byte += c < 0x80
            ? 1
            : c < 0x800
            ? 2
            : 3;
      }
    }
    _byUtf16.add(byte);
  }

  final _byUtf16 = <int>[];

  /// The UTF-16 offset at [byte], or `null` if it falls inside a character.
  int? fromByte(int byte) {
    var lo = 0, hi = _byUtf16.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final value = _byUtf16[mid];
      if (value == byte) {
        // The first of a surrogate pair's two entries.
        var at = mid;
        while (at > 0 && _byUtf16[at - 1] == byte) {
          at--;
        }
        return at;
      }
      if (value < byte) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return null;
  }
}
