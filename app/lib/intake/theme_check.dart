import 'dart:convert';
import 'dart:math' as math;

import '../contracts/workbench.dart';

/// Data-only checks for a theme before Settings applies it (design record §75 E). Preferences
/// owns the full theme schema; intake reports what can be told from the file itself.
List<StudyDiagnostic> checkTheme(String document, String content) {
  final diagnostics = <StudyDiagnostic>[];
  void report(DiagnosticSeverity severity, String code, String message) =>
      diagnostics.add((
        fixes: const <DiagnosticFix>[],
        severity: severity,
        code: code,
        message: message,
        range: null,
      ));
  final Object? json;
  try {
    json = jsonDecode(content);
  } on FormatException catch (error) {
    report(
      DiagnosticSeverity.error,
      'theme-not-json',
      'A theme is JSON data; this file is not JSON (${error.message}).',
    );
    return diagnostics;
  }
  if (json is! Map<String, Object?>) {
    report(
      DiagnosticSeverity.error,
      'theme-not-object',
      'A theme is a JSON object of roles.',
    );
    return diagnostics;
  }

  final external = RegExp(
    r'([a-z][a-z0-9+.-]*:\/\/|url\s*\(|data:|\.(ttf|otf|woff2?|png|jpe?g|gif|svg|webp)\b)',
    caseSensitive: false,
  );
  void walk(String path, Object? value) {
    switch (value) {
      case final String text when external.hasMatch(text):
        report(
          DiagnosticSeverity.error,
          'theme-not-data',
          '`$path` refers to a file or address ("$text"). Themes are data only: '
              'no remote fonts, images or URLs.',
        );
      case final Map<String, Object?> map:
        map.forEach((key, child) => walk(path.isEmpty ? key : '$path.$key', child));
      case final List<Object?> list:
        for (final (i, child) in list.indexed) {
          walk('$path[$i]', child);
        }
    }
  }

  walk('', json);

  final reduced = _at(json, ['motion', 'reduced']);
  if (reduced is Map &&
      (reduced['mode'] == 'none' ||
          reduced['mode'] == 'off' ||
          reduced['enabled'] == false)) {
    report(
      DiagnosticSeverity.error,
      'theme-reduced-motion',
      'A theme cannot turn off reduced motion (`motion.reduced`).',
    );
  }

  final ground = _colour(json, _at(json, ['global', 'surface', 'ground']));
  final ink = _colour(json, _at(json, ['global', 'ink', '1']));
  if (ground != null && ink != null) {
    final ratio = _contrast(ground, ink);
    // 4.5:1 is WCAG 2.2 success criterion 1.4.3 (AA, normal text): an external standard.
    if (ratio < 4.5) {
      report(
        DiagnosticSeverity.warning,
        'theme-contrast',
        'Ink on ground contrasts ${ratio.toStringAsFixed(2)}:1, below WCAG AA 4.5:1.',
      );
    } else {
      report(
        DiagnosticSeverity.info,
        'theme-contrast',
        'Ink on ground contrasts ${ratio.toStringAsFixed(2)}:1 (WCAG AA asks 4.5:1).',
      );
    }
  } else {
    report(
      DiagnosticSeverity.info,
      'theme-contrast-unchecked',
      'No `global.surface.ground` and `global.ink.1` colours to check contrast.',
    );
  }
  return diagnostics;
}

Object? _at(Object? json, List<String> path) {
  var value = json;
  for (final key in path) {
    if (value is! Map) return null;
    value = value[key];
  }
  return value;
}

/// A `#RRGGBB` colour, following one `@group.role` alias in the same theme.
List<double>? _colour(Object? theme, Object? value, [int depth = 0]) {
  if (value is! String || depth > 4) return null;
  if (value.startsWith('@')) {
    final path = value.substring(1).split('/').first.split('.');
    return _colour(theme, _at(theme, ['global', ...path]), depth + 1);
  }
  final hex = RegExp(r'^#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$').firstMatch(value);
  if (hex == null) return null;
  final rgb = int.parse(hex.group(1)!, radix: 16);
  return [rgb >> 16 & 0xff, rgb >> 8 & 0xff, rgb & 0xff].map((c) => c / 255).toList();
}

double _luminance(List<double> rgb) {
  double linear(double c) =>
      c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2]);
}

double _contrast(List<double> a, List<double> b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
