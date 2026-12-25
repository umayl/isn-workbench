import 'dart:convert';

import '../contracts/workbench.dart';
import 'intake_issue.dart';

/// A named, immutable document taking part in a program: the study's own source or one import.
typedef Layer = ({String document, String source});

typedef OutlineParam = ({String name, bool anchor});
typedef OutlineEntry = ({SourceRange span, SourceRange scope});

/// One stream of the core's outline (docs/json.md III), with UTF-16 ranges into [document].
typedef OutlineStream = ({
  String name,
  SourceRange span,
  SourceRange nameSpan,
  List<OutlineParam> params,
  List<OutlineEntry> entries,
});

typedef Outline = ({
  List<OutlineStream> streams,
  List<StudyDiagnostic> diagnostics,
});

/// The UTF-16 index of UTF-8 byte offset [byte] in [text]; the core reports byte offsets.
int utf16Offset(String text, int byte) {
  var bytes = 0;
  var index = 0;
  while (index < text.length && bytes < byte) {
    final unit = text.codeUnitAt(index);
    if (unit < 0x80) {
      bytes += 1;
      index += 1;
    } else if (unit < 0x800) {
      bytes += 2;
      index += 1;
    } else if (unit >= 0xD800 &&
        unit <= 0xDBFF &&
        index + 1 < text.length) {
      bytes += 4;
      index += 2;
    } else {
      bytes += 3;
      index += 1;
    }
  }
  return index;
}

DiagnosticSeverity _severity(String? name) => switch (name) {
  'error' => DiagnosticSeverity.error,
  'warning' => DiagnosticSeverity.warning,
  'hint' => DiagnosticSeverity.hint,
  _ => DiagnosticSeverity.info,
};

/// Reads the outline of [source], named [document], through the core.
Future<Outline> outlineOf(
  CoreRespond respond,
  String document,
  String source,
) async {
  final json = await _check(respond, source);
  SourceRange range(Map<String, dynamic> span) => (
    document: document,
    start: utf16Offset(source, span['start'] as int),
    end: utf16Offset(source, span['end'] as int),
  );
  final streams = <OutlineStream>[
    for (final item
        in ((json['outline'] as Map?)?['streams'] as List? ?? const []))
      if (item case final Map<String, dynamic> stream)
        (
          name: stream['name'] as String,
          span: range(stream['span'] as Map<String, dynamic>),
          nameSpan: range(stream['name_span'] as Map<String, dynamic>),
          params: List.unmodifiable([
            for (final p in (stream['params'] as List).cast<Map>())
              (name: p['name'] as String, anchor: p['anchor'] == true),
          ]),
          entries: List.unmodifiable([
            for (final e in (stream['entries'] as List).cast<Map>())
              (
                span: range(e['span'] as Map<String, dynamic>),
                scope: range(e['scope'] as Map<String, dynamic>),
              ),
          ]),
        ),
  ];
  return (
    streams: List<OutlineStream>.unmodifiable(streams),
    diagnostics: List<StudyDiagnostic>.unmodifiable(
      _diagnostics(json, (start, end) {
        return (
          document: document,
          start: utf16Offset(source, start),
          end: utf16Offset(source, end),
        );
      }),
    ),
  );
}

Future<Map<String, dynamic>> _check(CoreRespond respond, String source) async {
  final text = await respond(jsonEncode({'source': source, 'outline': true}));
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const IntakeIssue(
      IntakeProblem.unreadable,
      'The core answered with something that is not JSON.',
    );
  }
  if (json is! Map<String, dynamic> || json['isn_json'] != 0) {
    throw const IntakeIssue(
      IntakeProblem.unreadable,
      'The core answered in an unsupported format.',
    );
  }
  return json;
}

List<StudyDiagnostic> _diagnostics(
  Map<String, dynamic> json,
  SourceRange? Function(int start, int end) locate,
) => [
  for (final item in (json['diagnostics'] as List? ?? const []).cast<Map>())
    () {
      final labels = (item['labels'] as List? ?? const []).cast<Map>();
      final primary = labels.where((l) => l['primary'] == true).firstOrNull;
      final span = primary?['span'] as Map?;
      return (
        fixes: const <DiagnosticFix>[],
        severity: _severity(item['severity'] as String?),
        code: item['code'] as String? ?? '',
        message: item['message'] as String? ?? '',
        range: span == null || span['in'] != 'source'
            ? null
            : locate(span['start'] as int, span['end'] as int),
      );
    }(),
];

typedef _Segment = ({
  int start,
  int end,
  String document,
  int? documentStart,
  SourceRange? stands,
});

/// Layers composed into one program the current core reads, per README VIII.E and design
/// record §66: a stream defined by several layers with the same inputs keeps every layer's
/// entries in layer order, so a later layer wins only where it covers. Streams with different
/// inputs stay as written and remain `defined-twice`. Everything else is copied verbatim.
final class LayeredProgram {
  LayeredProgram._(
    this.layers,
    this.source,
    this._segments,
    this.clashes,
    this.streams,
  );

  final List<Layer> layers;

  /// The composed text sent to the core. Not a document: map its offsets with [locate].
  final String source;

  /// One warning per overridden layer of a stream defined more than once.
  final List<StudyDiagnostic> clashes;

  /// Each layer's own streams, keyed by document.
  final Map<String, List<OutlineStream>> streams;
  final List<_Segment> _segments;

  /// Maps a half-open UTF-16 range of [source] back to the document it was copied from. Text
  /// the composition wrote itself maps to the stream name it stands for. Returns `null` for a
  /// range that crosses layers rather than fabricating one.
  SourceRange? locate(int start, int end) {
    for (final segment in _segments) {
      if (start < segment.start || start > segment.end) continue;
      if (start == segment.end && end > start) continue;
      if (segment.stands case final stands?) return stands;
      if (end > segment.end) return null;
      final offset = segment.documentStart! - segment.start;
      return (
        document: segment.document,
        start: start + offset,
        end: end + offset,
      );
    }
    return null;
  }

  /// The diagnostics of the composed program, mapped to their documents, then [clashes].
  Future<List<StudyDiagnostic>> check(CoreRespond respond) async {
    final json = await _check(respond, source);
    return List.unmodifiable([
      ..._diagnostics(
        json,
        (start, end) =>
            locate(utf16Offset(source, start), utf16Offset(source, end)),
      ),
      ...clashes,
    ]);
  }

  static Future<LayeredProgram> compose(
    CoreRespond respond,
    List<Layer> layers,
  ) async {
    final outlines = <String, List<OutlineStream>>{};
    for (final layer in layers) {
      if (outlines.containsKey(layer.document)) {
        throw ArgumentError.value(
          layer.document,
          'layers',
          'Duplicate document',
        );
      }
      outlines[layer.document] =
          (await outlineOf(respond, layer.document, layer.source)).streams;
    }

    // Streams with the same name and inputs in more than one layer, in layer order.
    final byName = <String, List<(Layer, OutlineStream)>>{};
    for (final layer in layers) {
      for (final stream in outlines[layer.document]!) {
        byName.putIfAbsent(stream.name, () => []).add((layer, stream));
      }
    }
    final merged = <String, List<(Layer, OutlineStream)>>{
      for (final MapEntry(:key, :value) in byName.entries)
        if (value.map((v) => v.$1.document).toSet().length > 1 &&
            value.every((v) => _sameParams(v.$2, value.first.$2)))
          key: value,
    };
    final cut = {
      for (final group in merged.values)
        for (final (_, stream) in group) stream.span,
    };

    final text = StringBuffer();
    final segments = <_Segment>[];
    void copy(String document, String source, int start, int end) {
      if (end <= start) return;
      segments.add((
        start: text.length,
        end: text.length + end - start,
        document: document,
        documentStart: start,
        stands: null,
      ));
      text.write(source.substring(start, end));
    }

    void write(String words, SourceRange stands) {
      segments.add((
        start: text.length,
        end: text.length + words.length,
        document: stands.document,
        documentStart: null,
        stands: stands,
      ));
      text.write(words);
    }

    for (final layer in layers) {
      final removed =
          outlines[layer.document]!
              .map((s) => s.span)
              .where(cut.contains)
              .toList()
            ..sort((a, b) => a.start.compareTo(b.start));
      var at = 0;
      for (final span in removed) {
        copy(layer.document, layer.source, at, span.start);
        at = span.end;
      }
      copy(layer.document, layer.source, at, layer.source.length);
      if (!text.toString().endsWith('\n')) write('\n', _whole(layer));
    }

    final clashes = <StudyDiagnostic>[];
    for (final MapEntry(key: name, value: group) in merged.entries) {
      final first = group.first.$2;
      final params = [
        for (final p in first.params) p.anchor ? '${p.name}ₜ' : p.name,
      ];
      write(
        params.isEmpty ? '$name() {\n' : '$name(${params.join(', ')}) {\n',
        first.nameSpan,
      );
      for (final (layer, stream) in group) {
        for (final entry in stream.entries) {
          write('    ', stream.nameSpan);
          if (entry.scope.start == entry.scope.end) {
            final value = _shorthandValue(layer.source, stream, entry);
            if (value == null) {
              copy(
                layer.document,
                layer.source,
                entry.span.start,
                entry.span.end,
              );
            } else {
              write('[⇒] : ', stream.nameSpan);
              copy(layer.document, layer.source, value, entry.span.end);
            }
          } else {
            copy(layer.document, layer.source, entry.span.start, entry.span.end);
          }
          write(',\n', stream.nameSpan);
        }
      }
      write('}\n', first.nameSpan);
      for (var i = 0; i + 1 < group.length; i++) {
        final (under, stream) = group[i];
        final over = group
            .skip(i + 1)
            .map((g) => g.$1.document)
            .where((d) => d != under.document)
            .toSet();
        if (over.isEmpty) continue;
        clashes.add((
          fixes: const <DiagnosticFix>[],
          severity: DiagnosticSeverity.warning,
          code: 'layer-overridden',
          message:
              '`$name` from ${under.document} is layered under '
              '${over.join(', ')}: the later layer wins wherever it covers, '
              'so entries here are overridden there.',
          range: stream.nameSpan,
        ));
      }
    }

    return LayeredProgram._(
      List.unmodifiable(layers),
      text.toString(),
      List.unmodifiable(segments),
      List.unmodifiable(clashes),
      Map.unmodifiable({
        for (final MapEntry(:key, :value) in outlines.entries)
          key: List<OutlineStream>.unmodifiable(value),
      }),
    );
  }
}

SourceRange _whole(Layer layer) =>
    (document: layer.document, start: 0, end: layer.source.length);

bool _sameParams(OutlineStream a, OutlineStream b) =>
    a.params.length == b.params.length &&
    [
      for (var i = 0; i < a.params.length; i++) a.params[i] == b.params[i],
    ].every((same) => same);

/// The start of the value in a shorthand entry such as `r: 10`, whose scope is empty: just after
/// the first `:` at bracket depth zero following the stream's name.
int? _shorthandValue(String source, OutlineStream stream, OutlineEntry entry) {
  var depth = 0;
  for (var i = stream.nameSpan.end; i < entry.span.end; i++) {
    switch (source[i]) {
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        depth--;
      case ':' when depth == 0:
        var start = i + 1;
        while (start < entry.span.end && source[start] == ' ') {
          start++;
        }
        return start;
    }
  }
  return null;
}
