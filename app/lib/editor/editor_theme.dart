import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;

/// The editor's roles, read from the built-in role tokens
/// (`assets/theme/b-dark.json`, `b-light.json`).
final class EditorTheme {
  const EditorTheme({
    required this.ground,
    required this.raised,
    required this.ink,
    required this.name,
    required this.key,
    required this.number,
    required this.punct,
    required this.gutter,
    required this.dim,
    required this.lit,
    required this.selection,
    required this.label,
    required this.error,
    required this.warning,
    required this.hint,
    required this.edge,
    required this.hairline,
    required this.cursorWidth,
    required this.notationFont,
    required this.uiFont,
    required this.size,
    required this.lineHeight,
  });

  /// Reads the shape of `assets/theme/b-*.json`.
  factory EditorTheme.fromTokens(Map<String, dynamic> tokens) {
    T token<T>(String path) {
      dynamic value = tokens;
      for (final key in path.split('.')) {
        value = (value as Map<String, dynamic>)[key];
      }
      return value as T;
    }

    Color color(String path) {
      final [value, ...alpha] = token<String>(path).split('/');
      final ink = value.startsWith('@')
          ? color('global.${value.substring(1)}')
          : _hex(value);
      return alpha.isEmpty
          ? ink
          : ink.withValues(alpha: double.parse(alpha.single));
    }

    double number(String path) => token<num>(path).toDouble();

    return EditorTheme(
      ground: color('global.surface.ground'),
      raised: color('global.surface.raised'),
      ink: color('regions.notation.ink'),
      name: color('regions.notation.name'),
      key: color('regions.notation.key'),
      number: color('regions.notation.number'),
      punct: color('regions.notation.punct'),
      gutter: color('regions.notation.gutter'),
      dim: color('regions.notation.dim'),
      lit: color('regions.notation.lit'),
      selection: color('regions.notation.selection'),
      label: color('global.ink.3'),
      error: color('global.meaning.error'),
      warning: color('global.meaning.warning'),
      hint: color('global.meaning.hint'),
      edge: color('regions.context.edge'),
      hairline: number('global.line.hair'),
      cursorWidth: number('global.line.cursor'),
      notationFont: token('global.font.notation'),
      uiFont: token('global.font.ui'),
      size: number('regions.notation.size'),
      lineHeight: number('regions.notation.lineHeight'),
    );
  }

  /// The workbench defaults dark.
  static Future<EditorTheme> load({bool dark = true}) async {
    final text = await rootBundle.loadString(
      'assets/theme/b-${dark ? 'dark' : 'light'}.json',
    );
    return EditorTheme.fromTokens(jsonDecode(text) as Map<String, dynamic>);
  }

  final Color ground;
  final Color raised;
  final Color ink;
  final Color name;
  final Color key;
  final Color number;
  final Color punct;
  final Color gutter;
  final Color dim;
  final Color lit;
  final Color selection;
  final Color label;
  final Color error;
  final Color warning;
  final Color hint;
  final Color edge;
  final double hairline;
  final double cursorWidth;
  final String notationFont;
  final String uiFont;
  final double size;
  final double lineHeight;

  /// Victor Mono's ligatures and contextual alternates are off, so every
  /// character the user typed is drawn as itself, one cell each.
  static const noLigatures = [
    FontFeature.disable('calt'),
    FontFeature.disable('liga'),
    FontFeature.disable('dlig'),
  ];

  static const heavy = [FontVariation('wght', 700)];
  static const regular = [FontVariation('wght', 400)];

  TextStyle get source => TextStyle(
    color: ink,
    fontFamily: notationFont,
    fontSize: size,
    height: lineHeight,
    fontFeatures: noLigatures,
    fontVariations: regular,
  );

  StrutStyle get strut => StrutStyle(
    fontFamily: notationFont,
    fontSize: size,
    height: lineHeight,
    forceStrutHeight: true,
  );

  TextStyle get ui => TextStyle(fontFamily: uiFont, fontSize: 15, color: ink);
}

Color _hex(String value) {
  final digits = value.substring(1);
  final rgb = int.parse(digits.substring(0, 6), radix: 16);
  final alpha = digits.length == 8
      ? int.parse(digits.substring(6), radix: 16)
      : 0xff;
  return Color((alpha << 24) | rgb);
}
