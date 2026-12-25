import 'dart:ui' show FontVariation;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/editor/notation_text.dart';

void main() {
  test('rendered source preserves whitespace and notation verbatim', () {
    const source = '\t[0ₜ ⇒ 3ₜ] : g  · t² / 2 - x^2, \n\n';
    expect(notationSpan(source).toPlainText(), source);
  });

  test('only U+00B7 is given a heavier glyph in notation', () {
    const source = 'g·t² - .5·x';
    const weight = FontVariation('wght', 700);
    final span = notationSpan(source);
    for (var i = 0; i < source.length; i++) {
      final run = span.getSpanForPosition(TextPosition(offset: i)) as TextSpan;
      expect(
        run.style?.fontVariations,
        source[i] == '·' ? [weight] : null,
        reason: 'character ${source[i]} at offset $i',
      );
    }
  });
}
