/// Notation the editor writes itself, and the spellings it accepts as typed.
///
/// Nothing here rewrites what the user wrote: [readmeNotation] styles only
/// text the editor generates (quick fixes, suggestions), and
/// [TagSpellingFormatter] acts on the keystroke that completes a `_t` tag.
library;

import 'package:flutter/services.dart';

import 'isn_lexer.dart';

/// Writes an expression the way the README does: tight `·`, `/` and `^`,
/// spaced `+` and `−`, `ₜ` subscripts, `⇒` and `∞`.
///
/// For generated notation only. It is not a source formatter and must never
/// be applied to the user's text.
String readmeNotation(String expression) {
  final tokens = [
    for (final token in lex(expression))
      if (token.kind != TokenKind.space) token,
  ];
  final out = StringBuffer();
  IsnToken? previous;
  for (var k = 0; k < tokens.length; k++) {
    final token = tokens[k];
    final text = token.of(expression);
    final next = k + 1 < tokens.length ? tokens[k + 1] : null;
    switch (token.kind) {
      case TokenKind.tag:
        out.write(subscriptT);
      case TokenKind.arrow:
        final before = previous != null && previous.kind != TokenKind.open;
        final after = next != null && next.kind != TokenKind.close;
        out
          ..write(before ? ' ' : '')
          ..write(implies)
          ..write(after ? ' ' : '');
      case TokenKind.keyword when text == 'inf':
        out.write(infinity);
      case TokenKind.operator:
        final unary =
            (text == '-' || text == minusSign) &&
            (previous == null ||
                previous.kind == TokenKind.open ||
                previous.kind == TokenKind.operator ||
                previous.kind == TokenKind.comma ||
                previous.kind == TokenKind.colon ||
                previous.kind == TokenKind.arrow);
        out.write(switch (text) {
          '*' || middleDot => middleDot,
          '/' || '^' => text,
          '+' => ' + ',
          _ => unary ? minusSign : ' $minusSign ',
        });
      case TokenKind.comma:
        out.write(next == null || next.kind == TokenKind.close ? ',' : ', ');
      case TokenKind.colon:
        out.write(
          previous?.kind == TokenKind.close &&
                  expression[previous!.start] == ']'
              ? ' : '
              : ': ',
        );
      default:
        out.write(text);
    }
    previous = token;
  }
  return out.toString();
}

/// Turns a `_t` tag into `ₜ` when the keystroke after it ends the tag.
///
/// Only a typed character triggers it, never a paste or a programmatic
/// change, and never inside a comment. `max_temp` stays a name; `max_t`
/// is `max` tagged, as the README defines.
final class TagSpellingFormatter extends TextInputFormatter {
  const TagSpellingFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!newValue.composing.isCollapsed &&
        newValue.composing.isValid &&
        newValue.composing.start >= 0) {
      return newValue;
    }
    final caret = newValue.selection;
    if (!caret.isValid || !caret.isCollapsed) return newValue;
    final end = caret.baseOffset;
    if (newValue.text.length != oldValue.text.length + 1 || end < 1) {
      return newValue;
    }
    final text = newValue.text;
    // The edit must be exactly one inserted character just before the caret.
    if (text.substring(0, end - 1) + text.substring(end) != oldValue.text) {
      return newValue;
    }
    final typed = text.codeUnitAt(end - 1);
    if (isNamePart(typed)) return newValue;
    final tagEnd = end - 1;
    var start = tagEnd;
    while (start > 0 && isNamePart(text.codeUnitAt(start - 1))) {
      start--;
    }
    final word = text.substring(start, tagEnd);
    var cut = word.length;
    var tags = 0;
    while (cut >= 2 && word.substring(cut - 2, cut) == '_t') {
      cut -= 2;
      tags++;
    }
    if (tags == 0 || inLineComment(text, start)) return newValue;
    final prefix = word.substring(0, cut);
    // `1_t` is a tagged number; `1x_t` is not a word the lexer splits.
    if (prefix.isNotEmpty &&
        !isNameStart(prefix.codeUnitAt(0)) &&
        !RegExp(r'^[0-9]+(\.[0-9]+)?$').hasMatch(prefix)) {
      return newValue;
    }
    final replaced = prefix + subscriptT * tags;
    final shift = word.length - replaced.length;
    return TextEditingValue(
      text: text.substring(0, start) + replaced + text.substring(tagEnd),
      selection: TextSelection.collapsed(offset: end - shift),
    );
  }
}

/// Whether [offset] lies after a `//` on its line.
bool inLineComment(String text, int offset) {
  final lineStart = text.lastIndexOf('\n', offset > 0 ? offset - 1 : 0) + 1;
  return text.substring(lineStart, offset).contains('//');
}

/// Spells a typed `=>` as `⇒` and a typed `*` as `·`, the moment the
/// keystroke completes them.
///
/// Only a single typed character triggers it, never a paste, an IME
/// composition or a programmatic change, and never inside a comment.
/// Backspace straight after a spelling gives back what was typed, so the
/// ASCII form is always one keystroke away.
final class SymbolSpellingFormatter extends TextInputFormatter {
  ({TextEditingValue value, int at, String ascii})? _last;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final last = _last;
    _last = null;
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) {
      return newValue;
    }
    final caret = newValue.selection;
    if (!caret.isValid || !caret.isCollapsed) return newValue;
    final end = caret.baseOffset;
    final text = newValue.text;
    final old = oldValue.text;

    if (last != null &&
        oldValue.text == last.value.text &&
        oldValue.selection == last.value.selection &&
        end == last.at &&
        text.length == old.length - 1 &&
        text == old.substring(0, end) + old.substring(end + 1)) {
      return TextEditingValue(
        text: text.replaceRange(end, end, last.ascii),
        selection: TextSelection.collapsed(offset: end + last.ascii.length),
      );
    }

    if (end < 1 || text.length != old.length + 1) return newValue;
    if (text.substring(0, end - 1) + text.substring(end) != old) {
      return newValue;
    }
    final typed = text[end - 1];
    final (int start, String ascii, String symbol) spelling;
    if (typed == '>' && end >= 2 && text[end - 2] == '=') {
      spelling = (end - 2, '=>', implies);
    } else if (typed == '*') {
      spelling = (end - 1, '*', middleDot);
    } else {
      return newValue;
    }
    final (start, ascii, symbol) = spelling;
    if (inLineComment(text, start)) return newValue;
    final spelled = TextEditingValue(
      text: text.replaceRange(start, end, symbol),
      selection: TextSelection.collapsed(offset: start + symbol.length),
    );
    _last = (value: spelled, at: start, ascii: ascii);
    return spelled;
  }
}

/// Keeps the indentation of the line when Enter is typed, and adds one level
/// after an opening bracket.
final class IndentFormatter extends TextInputFormatter {
  const IndentFormatter({this.unit = '    '});

  final String unit;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final caret = newValue.selection;
    if (!caret.isValid || !caret.isCollapsed || caret.baseOffset < 1) {
      return newValue;
    }
    final end = caret.baseOffset;
    final text = newValue.text;
    if (text.codeUnitAt(end - 1) != 0x0A) return newValue;
    final old = oldValue.selection;
    if (!old.isValid) return newValue;
    // Exactly the selection replaced by one line break.
    if (text.length != oldValue.text.length - (old.end - old.start) + 1 ||
        old.start != end - 1 ||
        text.substring(0, end - 1) != oldValue.text.substring(0, old.start)) {
      return newValue;
    }
    final lineStart = text.lastIndexOf('\n', end - 2) + 1;
    final line = text.substring(lineStart, end - 1);
    final indent = RegExp(r'^[ \t]*').firstMatch(line)![0]!;
    final trimmed = line.trimRight();
    final opens =
        trimmed.isNotEmpty && '([{'.contains(trimmed[trimmed.length - 1]);
    final insert = opens ? indent + _unitLike(indent) : indent;
    if (insert.isEmpty) return newValue;
    return TextEditingValue(
      text: text.substring(0, end) + insert + text.substring(end),
      selection: TextSelection.collapsed(offset: end + insert.length),
    );
  }

  String _unitLike(String indent) => indent.startsWith('\t') ? '\t' : unit;
}
