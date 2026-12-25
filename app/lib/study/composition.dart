/// The one program the core reads for a study context, and the documents its parts come from.
///
/// The core reads a single source text. A study's context is several immutable documents: the
/// imported libraries and data, the model revision's source, its inputs, the view, and the view's
/// accepted bindings. They are joined in that order, and every span the core reports is mapped
/// back to the document it falls in, as half-open UTF-16 offsets into that document. A span that
/// does not fall inside one document maps to nothing; it is never moved or clipped.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../contracts/workbench.dart';
import '../intake/layers.dart';

/// The document of a model revision's source.
String modelDocument(ModelRevision model) => '${model.study}:${model.id}';

/// The document of a draft's source, which is not a model revision.
String draftDocument(StudyId study, int generation) =>
    '$study:draft:$generation';

/// The document of one model input, `name: expression`, as the core reads it.
String inputDocument(ModelRevision model, String name) =>
    '${model.study}:${model.id}:input:$name';

/// The document of an imported file: pinned repository files by commit, local files by content.
String importDocument(ImportArtifact artifact) => switch (artifact.source) {
  PinnedRepositoryFile(
    :final owner,
    :final repository,
    :final path,
    :final sha,
  ) =>
    'github:$owner/$repository/$path@$sha',
  LocalImportFile(:final name, :final contentId) => 'local:$name#$contentId',
};

/// The document of a view's source: its import when it has one.
String viewDocument(StudyId study, ViewState view) => switch (view.origin) {
  final origin? => importDocument(origin),
  null => '$study:view:${view.id}',
};

/// The document of one accepted Orbit binding, `name: expression`, as the core reads it.
String bindingDocument(OrbitOffer offer, String name) =>
    'offer:${offer.id}@${offer.revision}:$name';

/// One document and its text.
typedef CompositionPart = ({String document, String text});

typedef _Segment = ({String document, int start, int end});

/// A program joined from documents, mapping the core's byte spans back into them.
final class Composition {
  Composition._(this.text, this._segments, [this._layered]);

  /// [program], the model's layers composed by the intake, then [after], each on lines of its
  /// own. A stream several layers define keeps every layer's entries, so the core reads it once.
  factory Composition.layered(
    LayeredProgram program,
    Iterable<CompositionPart> after,
  ) {
    final joined = Composition.of([
      (document: '', text: program.source),
      ...after,
    ]);
    return Composition._(
      joined.text,
      joined._segments.skip(1).toList(growable: false),
      program,
    );
  }

  /// Joins [parts] in order, each on lines of its own.
  factory Composition.of(Iterable<CompositionPart> parts) {
    final text = StringBuffer();
    final segments = <_Segment>[];
    for (final (:document, text: part) in parts) {
      if (text.isNotEmpty && !_endsLine(text)) text.write('\n');
      final start = text.length;
      text.write(part);
      segments.add((document: document, start: start, end: text.length));
    }
    return Composition._(text.toString(), List.unmodifiable(segments));
  }

  /// The model's own documents: its imports, its source and its inputs.
  factory Composition.model(
    ModelRevision model, {
    String? source,
    String? document,
  }) => Composition.of([
    ...programLayers(model, source: source, document: document),
    ...inputParts(model),
  ]);

  /// Everything a read of [context] needs: the model's documents, then the view and its bindings.
  factory Composition.context(TrailContext context) => Composition.of([
    ...programLayers(context.model),
    ...contextParts(context),
  ]);

  /// The documents a model's program is layered from: its library and data imports, in order,
  /// then its source, which is the top layer.
  static List<CompositionPart> programLayers(
    ModelRevision model, {
    String? source,
    String? document,
  }) => [
    for (final artifact in model.imports)
      if (artifact.destination == ImportDestination.library ||
          artifact.destination == ImportDestination.data)
        (document: importDocument(artifact), text: artifact.content),
    (document: document ?? modelDocument(model), text: source ?? model.source),
  ];

  /// The model's inputs, each `name: expression`.
  static List<CompositionPart> inputParts(ModelRevision model) => [
    for (final MapEntry(key: name, value: expression) in model.inputs.entries)
      (document: inputDocument(model, name), text: '$name: $expression'),
  ];

  /// What a read of [context] adds to the model's program: its inputs, the view and its bindings.
  static List<CompositionPart> contextParts(TrailContext context) {
    final (:model, :view, coordinate: _) = context;
    return [
      ...inputParts(model),
      (document: viewDocument(model.study, view), text: view.source),
      if (view.acceptedBindings case final offer?)
        for (final binding in offer.bindings)
          (
            document: bindingDocument(offer, binding.name),
            text: '${binding.name}: ${binding.expression}',
          ),
    ];
  }

  /// The source the core reads.
  final String text;
  final List<_Segment> _segments;
  final LayeredProgram? _layered;

  /// One warning for each layer a later layer overrides, in the documents of both.
  List<StudyDiagnostic> get clashes => _layered?.clashes ?? const [];
  late final Int32List _bytes = _byteOffsets(text);

  /// The document [span] falls in, or `null` when it is not a source span, or does not fall
  /// within a single document.
  SourceRange? range(Object? span) {
    if (span is! Map || span['in'] != 'source') return null;
    final start = _unit(span['start']);
    final end = _unit(span['end']);
    if (start == null || end == null || end < start) return null;
    if (_layered case final program? when start < program.source.length) {
      return end <= program.source.length ? program.locate(start, end) : null;
    }
    for (final segment in _segments) {
      if (segment.start <= start && end <= segment.end) {
        return (
          document: segment.document,
          start: start - segment.start,
          end: end - segment.start,
        );
      }
    }
    return null;
  }

  /// The document [span]'s start falls in, even when the span reaches beyond it.
  String? documentAt(Object? span) {
    if (span is! Map || span['in'] != 'source') return null;
    final start = _unit(span['start']);
    if (start == null) return null;
    if (_layered case final program? when start < program.source.length) {
      return program.locate(start, start + 1)?.document;
    }
    for (final segment in _segments) {
      if (segment.start <= start && start < segment.end) {
        return segment.document;
      }
    }
    return null;
  }

  /// The UTF-16 offset of byte [offset], or `null` when it is not on a character boundary.
  int? _unit(Object? offset) {
    if (offset is! int) return null;
    var low = 0;
    var high = _bytes.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      final bytes = _bytes[middle];
      if (bytes == offset) {
        // A low surrogate shares its byte offset with nothing; step back onto the pair's start.
        return middle > 0 && _bytes[middle - 1] == bytes ? middle - 1 : middle;
      }
      if (bytes < offset) {
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return null;
  }
}

bool _endsLine(StringBuffer text) {
  final last = text.toString();
  return last.endsWith('\n');
}

/// The UTF-8 byte offset of each UTF-16 offset of [text], and of its end. Both units of a
/// surrogate pair are given the pair's offset, so neither is mistaken for a boundary.
Int32List _byteOffsets(String text) {
  final offsets = Int32List(text.length + 1);
  var bytes = 0;
  for (var unit = 0; unit < text.length; unit++) {
    offsets[unit] = bytes;
    final code = text.codeUnitAt(unit);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xD800 &&
        code < 0xDC00 &&
        unit + 1 < text.length &&
        (text.codeUnitAt(unit + 1) & 0xFC00) == 0xDC00) {
      offsets[++unit] = bytes;
      bytes += 4;
    } else {
      bytes += 3;
    }
  }
  offsets[text.length] = bytes;
  assert(bytes == utf8.encode(text).length);
  return offsets;
}
