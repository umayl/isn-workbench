import 'package:flutter/material.dart';

import '../contracts/workbench.dart';
import 'editor_theme.dart';
import 'isn_lexer.dart';
import 'source_semantics.dart';

/// A diagnostic placed on the current text: its exact range, when it has one.
typedef PlacedDiagnostic = ({StudyDiagnostic diagnostic, int start, int end});

typedef SemanticColors = ({
  Color ink,
  Color name,
  Color key,
  Color number,
  Color punct,
  Color lit,
});

/// Existing notation roles for meanings supplied by the core.
TextStyle? semanticStyle(
  SemanticSpan span,
  SemanticColors colors, {
  String? text,
}) => switch (span.kind) {
  'stream' when span.modifiers.contains('declaration') => TextStyle(
    color: colors.name,
    fontVariations: EditorTheme.heavy,
  ),
  'anchor' => TextStyle(color: colors.name),
  'valueInput' || 'blockKey' => TextStyle(color: colors.key),
  'freeName' || 'builtin' => TextStyle(color: colors.ink),
  'native' => TextStyle(color: colors.name),
  'stream' => TextStyle(color: colors.name),
  'number' => TextStyle(color: colors.number),
  'operator' when text == middleDot => TextStyle(
    color: colors.ink,
    fontVariations: EditorTheme.heavy,
  ),
  'operator' => TextStyle(color: colors.punct),
  'keyword' || 'undefined' => TextStyle(color: colors.lit),
  _ => null,
};

/// Holds the exact source and paints it. Painting never changes the text:
/// every run is a slice of [text], so offsets, selection and the clipboard
/// see exactly what the user wrote.
class SourceController extends TextEditingController {
  SourceController({super.text, required this._theme});

  EditorTheme _theme;
  EditorTheme get theme => _theme;
  set theme(EditorTheme value) {
    if (identical(value, _theme)) return;
    _theme = value;
    notifyListeners();
  }

  String? _lexed;
  List<IsnToken> _tokens = const [];

  /// The lexical tokens of the current text.
  List<IsnToken> get tokens {
    if (_lexed != text) {
      _lexed = text;
      _tokens = lex(text);
    }
    return _tokens;
  }

  SourceSemanticsResult? _semantics;

  /// Semantic names from the core; used only while they describe this text.
  set semantics(SourceSemanticsResult? value) {
    _semantics = value;
    notifyListeners();
  }

  List<PlacedDiagnostic> _diagnostics = const [];
  List<PlacedDiagnostic> get diagnostics => _diagnostics;
  set diagnostics(List<PlacedDiagnostic> value) {
    _diagnostics = value;
    notifyListeners();
  }

  List<(int, int)> _highlights = const [];
  set highlights(List<(int, int)> value) {
    _highlights = value;
    notifyListeners();
  }

  List<(int, int)> _matches = const [];
  int _currentMatch = -1;
  void setMatches(List<(int, int)> matches, int current) {
    _matches = matches;
    _currentMatch = current;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final source = text;
    final base = (style ?? const TextStyle()).merge(_theme.source);
    if (source.isEmpty) return TextSpan(style: base, text: '');
    final tokens = this.tokens;
    final semantic = _semantics?.source == source
        ? _semantics!.spans
        : const <SemanticSpan>[];
    final composing = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    final cuts = <int>{0, source.length};
    for (final t in tokens) {
      cuts
        ..add(t.start)
        ..add(t.end);
    }
    for (final s in semantic) {
      cuts
        ..add(s.start)
        ..add(s.end);
    }
    final marks = [for (final d in _diagnostics) _visible(source, d)];
    for (final m in marks) {
      cuts
        ..add(m.$1)
        ..add(m.$2);
    }
    for (final r in [..._highlights, ..._matches]) {
      cuts
        ..add(r.$1)
        ..add(r.$2);
    }
    if (composing.isValid) {
      cuts
        ..add(composing.start)
        ..add(composing.end);
    }
    final points = cuts.where((c) => c >= 0 && c <= source.length).toList()
      ..sort();
    final children = <TextSpan>[];
    var token = 0;
    var semanticAt = 0;
    for (var p = 0; p + 1 < points.length; p++) {
      final start = points[p], end = points[p + 1];
      if (start == end) continue;
      while (token < tokens.length && tokens[token].end <= start) {
        token++;
      }
      while (semanticAt < semantic.length &&
          semantic[semanticAt].end <= start) {
        semanticAt++;
      }
      final t = token < tokens.length ? tokens[token] : null;
      SemanticSpan? s;
      for (
        var k = semanticAt;
        k < semantic.length && semantic[k].start <= start;
        k++
      ) {
        if (semantic[k].end > start) s = semantic[k];
      }
      var runStyle = _tokenStyle(source, t, s);
      final severity = _severityAt(marks, start);
      if (severity == DiagnosticSeverity.hint) {
        // A hint's rewrite changes no reading: the text it would simplify
        // is faded rather than underlined.
        runStyle = runStyle.copyWith(
          color: (runStyle.color ?? _theme.ink).withValues(alpha: 0.5),
        );
      } else if (severity != null) {
        runStyle = runStyle.copyWith(
          decoration: TextDecoration.underline,
          decorationStyle: severity == DiagnosticSeverity.info
              ? TextDecorationStyle.dotted
              : TextDecorationStyle.wavy,
          decorationColor: _severityColor(severity),
          decorationThickness: 1.6,
        );
      } else if (composing.isValid &&
          start >= composing.start &&
          end <= composing.end) {
        runStyle = runStyle.copyWith(decoration: TextDecoration.underline);
      }
      final background = _backgroundAt(start);
      if (background != null) {
        runStyle = runStyle.copyWith(backgroundColor: background);
      }
      children.add(
        TextSpan(text: source.substring(start, end), style: runStyle),
      );
    }
    return TextSpan(style: base, children: children);
  }

  TextStyle _tokenStyle(String source, IsnToken? t, SemanticSpan? s) {
    final th = _theme;
    if (s != null) {
      final resolved = semanticStyle(s, (
        ink: th.ink,
        name: th.name,
        key: th.key,
        number: th.number,
        punct: th.punct,
        lit: th.lit,
      ), text: source.substring(s.start, s.end));
      if (resolved != null) return resolved;
    }
    if (t == null) return const TextStyle();
    return switch (t.kind) {
      TokenKind.comment => TextStyle(
        color: th.dim,
        fontStyle: FontStyle.italic,
      ),
      TokenKind.number || TokenKind.superscript => TextStyle(color: th.number),
      TokenKind.keyword => TextStyle(color: th.lit),
      TokenKind.tag => TextStyle(color: th.key),
      TokenKind.arrow ||
      TokenKind.open ||
      TokenKind.close ||
      TokenKind.comma ||
      TokenKind.colon => TextStyle(color: th.punct),
      TokenKind.operator =>
        source[t.start] == middleDot
            // U+00B7 is drawn heavier so it never reads as a full stop.
            ? TextStyle(color: th.ink, fontVariations: EditorTheme.heavy)
            : TextStyle(color: th.punct),
      TokenKind.name => switch (t.role) {
        NameRole.definition => TextStyle(
          color: th.name,
          fontVariations: EditorTheme.heavy,
        ),
        NameRole.parameter => TextStyle(color: th.key),
        NameRole.key => TextStyle(color: th.key),
        NameRole.call => TextStyle(color: th.name),
        _ => TextStyle(color: th.ink),
      },
      TokenKind.space || TokenKind.unknown => const TextStyle(),
    };
  }

  /// A diagnostic's range as drawn. An empty range, such as the end of the
  /// file, is drawn on the character beside it; its own range is unchanged.
  (int, int, DiagnosticSeverity) _visible(String source, PlacedDiagnostic d) {
    var (start, end) = (d.start, d.end);
    if (end <= start) {
      if (start < source.length &&
          source[start] != '\n' &&
          source[start] != '\r') {
        end = start + 1;
      } else {
        var back = start;
        while (back > 0 &&
            (source[back - 1] == '\n' || source[back - 1] == '\r')) {
          back--;
        }
        start = back > 0 ? back - 1 : 0;
        end = start < source.length ? start + 1 : start;
      }
    }
    return (start, end, d.diagnostic.severity);
  }

  DiagnosticSeverity? _severityAt(
    List<(int, int, DiagnosticSeverity)> marks,
    int offset,
  ) {
    DiagnosticSeverity? worst;
    for (final (start, end, severity) in marks) {
      if (offset >= start &&
          offset < end &&
          (worst == null || severity.index < worst.index)) {
        worst = severity;
      }
    }
    return worst;
  }

  Color _severityColor(DiagnosticSeverity severity) => switch (severity) {
    DiagnosticSeverity.error => _theme.error,
    DiagnosticSeverity.warning => _theme.warning,
    _ => _theme.hint,
  };

  Color? _backgroundAt(int offset) {
    for (var i = 0; i < _matches.length; i++) {
      final (start, end) = _matches[i];
      if (offset >= start && offset < end) {
        return _theme.lit.withValues(alpha: i == _currentMatch ? 0.28 : 0.12);
      }
    }
    for (final (start, end) in _highlights) {
      if (offset >= start && offset < end) {
        return _theme.lit.withValues(alpha: 0.14);
      }
    }
    return null;
  }
}
