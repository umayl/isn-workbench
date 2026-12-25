import '../contracts/workbench.dart';
import 'isn_lexer.dart';

/// One replacement the editor offers for a diagnostic. [replacement] is
/// generated notation in README style; the rest of the source is untouched.
typedef QuickFix = ({String title, int start, int end, String replacement});

/// The fixes to offer for [diagnostic]: the core's own, when it sent any
/// that lie in [source]; otherwise the editor's for the codes it knows.
/// A hint is only ever fixed by the core, which proved its rewrite changes
/// no reading.
List<QuickFix> diagnosticFixes(
  String source,
  StudyDiagnostic diagnostic,
  (int, int) range,
  bool Function(SourceRange range) inSource,
) {
  final provided = <QuickFix>[
    for (final fix in diagnostic.fixes)
      if (inSource(fix.range) &&
          fix.range.start >= 0 &&
          fix.range.start <= fix.range.end &&
          fix.range.end <= source.length)
        (
          title: fix.title,
          start: fix.range.start,
          end: fix.range.end,
          replacement: fix.replacement,
        ),
  ];
  if (provided.isNotEmpty || diagnostic.severity == DiagnosticSeverity.hint) {
    return provided;
  }
  return quickFixes(source, diagnostic, range);
}

/// Fixes for the codes the core reports, computed from the exact text under
/// the diagnostic's own range. Nothing is offered without a range.
List<QuickFix> quickFixes(
  String source,
  StudyDiagnostic diagnostic,
  (int, int) range,
) {
  final (start, end) = range;
  if (start < 0 || end > source.length || end <= start) return const [];
  final text = source.substring(start, end);
  switch (diagnostic.code) {
    case 'juxtaposition':
      final product = _juxtaposed(text);
      if (product == null) return const [];
      return [
        (
          title: 'Write the product as $product',
          start: start,
          end: end,
          replacement: product,
        ),
      ];
    case 'ambiguous-division':
      final slash = _lastTopLevel(text, '/');
      if (slash == null) return const [];
      final left = text.substring(0, slash).trimRight();
      final right = text.substring(slash + 1).trimLeft();
      final split = _firstOperand(right);
      if (split == null) return const [];
      final (first, rest) = split;
      final product = _juxtaposed(right) ?? right;
      final divisor = '$left/($product)';
      final scaled = '($left/$first)·$rest';
      return [
        (
          title: 'Divide by the product: $divisor',
          start: start,
          end: end,
          replacement: divisor,
        ),
        (
          title: 'Multiply the quotient: $scaled',
          start: start,
          end: end,
          replacement: scaled,
        ),
      ];
    case 'tagged-definition':
      final colon = RegExp(r'[ \t]*:[ \t]*').matchAsPrefix(source, end);
      if (colon == null) return const [];
      final point = '[$text] : ';
      return [
        (
          title: 'Write a value at the point: $point…',
          start: start,
          end: colon.end,
          replacement: point,
        ),
      ];
  }
  return const [];
}

/// `2v` → `2·v`, `a b` → `a·b`: a tight `·` between side-by-side values.
String? _juxtaposed(String text) {
  final tokens = lex(text);
  final out = StringBuffer();
  IsnToken? previous;
  var inserted = false;
  for (var k = 0; k < tokens.length; k++) {
    final token = tokens[k];
    if (token.kind == TokenKind.space) {
      final next = k + 1 < tokens.length ? tokens[k + 1] : null;
      if (previous != null &&
          next != null &&
          _ends(previous) &&
          _begins(next, text)) {
        out.write('·');
        inserted = true;
        previous = null;
        continue;
      }
      out.write(token.of(text));
      continue;
    }
    if (previous != null && _ends(previous) && _begins(token, text)) {
      out.write('·');
      inserted = true;
    }
    out.write(token.of(text));
    previous = token;
  }
  return inserted ? out.toString() : null;
}

bool _ends(IsnToken t) =>
    t.kind == TokenKind.number ||
    t.kind == TokenKind.name ||
    t.kind == TokenKind.keyword ||
    t.kind == TokenKind.tag ||
    t.kind == TokenKind.superscript ||
    t.kind == TokenKind.close;

bool _begins(IsnToken t, String text) =>
    t.kind == TokenKind.number ||
    t.kind == TokenKind.name ||
    t.kind == TokenKind.keyword ||
    (t.kind == TokenKind.open && text[t.start] == '(');

int? _lastTopLevel(String text, String operator) {
  var depth = 0;
  int? found;
  for (final token in lex(text)) {
    if (token.kind == TokenKind.open) depth++;
    if (token.kind == TokenKind.close) depth--;
    if (depth == 0 &&
        token.kind == TokenKind.operator &&
        token.of(text) == operator) {
      found = token.start;
    }
  }
  return found;
}

/// The first value of `2v` or `2 v`, and what follows it.
(String, String)? _firstOperand(String text) {
  final tokens = [
    for (final t in lex(text))
      if (t.kind != TokenKind.space) t,
  ];
  if (tokens.length < 2) return null;
  var k = 1;
  while (k < tokens.length &&
      (tokens[k].kind == TokenKind.tag ||
          tokens[k].kind == TokenKind.superscript)) {
    k++;
  }
  if (k >= tokens.length) return null;
  return (
    text.substring(0, tokens[k - 1].end),
    text.substring(tokens[k].start),
  );
}
