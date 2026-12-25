/// A parsed theme: role tokens, per-region sections and motion. Pure Dart so
/// the site exporter reads the built-ins through the same code.
library;

import 'dart:convert';

import 'colour.dart';
import 'motion_spec.dart';
import 'theme_schema.dart';

export 'colour.dart';
export 'motion_spec.dart';
export 'theme_schema.dart';

enum IssueLevel { error, warning }

typedef ThemeIssue = ({IssueLevel level, String path, String message});

typedef ContrastCheck = ({
  String token,
  String background,
  ColourUse use,
  Rgba foreground,
  Rgba backdrop,
  double ratio,
  double minimum,
});

extension ContrastCheckResult on ContrastCheck {
  bool get passes => ratio + 1e-9 >= minimum;
}

final class ThemeDocument {
  ThemeDocument._(this._json);

  /// Parses theme JSON. Throws [FormatException] for unreadable data; use
  /// [validate] for the full list of issues.
  factory ThemeDocument.parse(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('A theme is a JSON object.');
    }
    return ThemeDocument.fromJson(json);
  }

  factory ThemeDocument.fromJson(Map<String, dynamic> json) =>
      ThemeDocument._(_deepCopy(json) as Map<String, dynamic>);

  /// Fills every token missing from [partial] from [base], so an imported
  /// theme that sets only some roles stays complete.
  factory ThemeDocument.layered(ThemeDocument base, Map<String, dynamic> partial) {
    final merged = _deepCopy(base._json) as Map<String, dynamic>;
    _merge(merged, partial);
    return ThemeDocument._(merged);
  }

  final Map<String, dynamic> _json;

  Map<String, dynamic> toJson() => _deepCopy(_json) as Map<String, dynamic>;

  String encode() => '${const JsonEncoder.withIndent('  ').convert(_json)}\n';

  String get name => (raw('global.name') as String?) ?? 'Untitled theme';

  /// `light` or `dark`; decides the platform brightness of the workbench.
  String get scheme => _json['scheme'] == 'light' ? 'light' : 'dark';

  bool get isDark => scheme == 'dark';

  Object? raw(String path) {
    Object? value = _json;
    for (final key in path.split('.')) {
      if (value is! Map) return null;
      value = value[key];
    }
    return value;
  }

  bool has(String path) => raw(path) != null;

  ThemeDocument withValue(String path, Object? value) {
    final copy = toJson();
    final keys = path.split('.');
    Map<String, dynamic> node = copy;
    for (final key in keys.take(keys.length - 1)) {
      node = (node[key] ??= <String, dynamic>{}) as Map<String, dynamic>;
    }
    if (value == null) {
      node.remove(keys.last);
    } else {
      node[keys.last] = value;
    }
    return ThemeDocument._(copy);
  }

  ThemeDocument renamed(String name) => withValue('global.name', name);

  /// The global path a `@role` alias points at, or null for a literal.
  static String? aliasTarget(Object? value) {
    if (value is! String || !value.startsWith('@')) return null;
    final path = value.substring(1).split('/').first;
    return 'global.$path';
  }

  static double? aliasAlpha(Object? value) {
    if (value is! String) return null;
    final parts = value.split('/');
    return parts.length == 2 ? double.tryParse(parts[1]) : null;
  }

  Rgba colour(String path) {
    final result = _colour(path, {});
    if (result case (final Rgba value, null)) return value;
    throw FormatException(result.$2!);
  }

  Rgba? tryColour(String path) => _colour(path, {}).$1;

  (Rgba?, String?) _colour(String path, Set<String> seen) {
    if (!seen.add(path)) return (null, '$path: alias cycle');
    final value = raw(path);
    if (value is! String) return (null, '$path: missing colour');
    final [ink, ...alpha] = value.split('/');
    if (alpha.length > 1) return (null, '$path: "$value" has two alphas');
    final factor = alpha.isEmpty ? 1.0 : double.tryParse(alpha.single);
    if (factor == null || factor < 0 || factor > 1) {
      return (null, '$path: alpha in "$value" must be 0–1');
    }
    final Rgba base;
    if (ink.startsWith('@')) {
      final (resolved, error) = _colour('global.${ink.substring(1)}', seen);
      if (resolved == null) return (null, '$path → $error');
      base = resolved;
    } else {
      final parsed = Rgba.tryParse(ink);
      if (parsed == null) {
        return (null, '$path: "$value" is not #RRGGBB, #RRGGBBAA or @role');
      }
      base = parsed;
    }
    return (base.withAlpha(base.a * factor), null);
  }

  double number(String path) {
    final result = _number(path, {});
    if (result case (final double value, null)) return value;
    throw FormatException(result.$2!);
  }

  (double?, String?) _number(String path, Set<String> seen) {
    if (!seen.add(path)) return (null, '$path: alias cycle');
    final value = raw(path);
    if (value is num) return (value.toDouble(), null);
    if (value is String && value.startsWith('@')) {
      final (resolved, error) = _number('global.${value.substring(1)}', seen);
      return resolved == null ? (null, '$path → $error') : (resolved, null);
    }
    return (null, '$path: missing number');
  }

  String font(String path) => raw(path) as String;

  ReducedMotion get defaultReduced {
    final json = raw('motion.reduced');
    if (json is Map) {
      final parsed = parseReduced(json);
      if (parsed.value != null) return parsed.value!;
    }
    return (mode: ReducedMode.crossfade, duration: 160);
  }

  MotionSpec motion(String name) {
    final parsed = parseMotion(name, raw('motion.$name'), defaultReduced);
    if (parsed.spec case final spec?) return spec;
    throw FormatException(parsed.error!);
  }

  /// Every issue: schema, types, ranges, fonts, motion and contrast.
  List<ThemeIssue> validate() {
    final issues = <ThemeIssue>[];
    void error(String path, String message) =>
        issues.add((level: IssueLevel.error, path: path, message: message));
    if (_json['scheme'] != 'light' && _json['scheme'] != 'dark') {
      error('scheme', 'scheme must be "light" or "dark"');
    }
    if (raw('global.name') is! String) error('global.name', 'missing name');
    for (final spec in themeSchema) {
      switch (spec.kind) {
        case TokenKind.colour:
          final (_, problem) = _colour(spec.path, {});
          if (problem != null) error(spec.path, problem);
        case TokenKind.number:
          final (value, problem) = _number(spec.path, {});
          if (problem != null) {
            error(spec.path, problem);
          } else if (value! < spec.min! || value > spec.max!) {
            error(
              spec.path,
              '${spec.label} must be ${spec.min}–${spec.max}'
              '${spec.unit ?? ''}; it is $value',
            );
          }
        case TokenKind.font:
          final value = raw(spec.path);
          if (value is! String) {
            error(spec.path, 'missing font');
          } else if (spec.sharing != Sharing.siteOnly &&
              !bundledFonts.contains(value)) {
            error(
              spec.path,
              '"$value" is not bundled; themes cannot load fonts '
              '(${bundledFonts.join(', ')})',
            );
          }
        case TokenKind.motion:
          final parsed = parseMotion(
            spec.label,
            raw(spec.path),
            defaultReduced,
          );
          if (parsed.error != null) error(spec.path, parsed.error!);
      }
    }
    void noRemote(String path, Object? value) {
      if (value is Map) {
        for (final entry in value.entries) {
          noRemote(path.isEmpty ? '${entry.key}' : '$path.${entry.key}',
              entry.value);
        }
      } else if (value is List) {
        for (final item in value) {
          noRemote(path, item);
        }
      } else if (value is String &&
          RegExp(r'://|url\(|@import|^//|data:', caseSensitive: false)
              .hasMatch(value)) {
        error(path, 'themes are data only; links and URLs are not allowed');
      }
    }

    noRemote('', _json);
    final reduced = raw('motion.reduced');
    if (reduced is! Map) {
      error('motion.reduced', 'a theme must keep a reduced-motion substitute');
    } else if (parseReduced(reduced).error case final problem?) {
      error('motion.reduced', problem);
    }
    for (final check in contrast()) {
      if (!check.passes) {
        error(
          check.token,
          '${themeSchemaByPath[check.token]?.label ?? check.token} on '
          '${check.background}: ${check.ratio.toStringAsFixed(2)}:1, '
          'needs ${check.minimum}:1 (${check.use.label})',
        );
      }
    }
    return issues;
  }

  Rgba? _backdrop(String expression) {
    final parts = expression.split(' over ');
    var colour = tryColour(parts.last);
    if (colour == null) return null;
    for (final top in parts.reversed.skip(1)) {
      final layer = tryColour(top);
      if (layer == null) return null;
      colour = layer.over(colour!);
    }
    return colour!.opaque ? colour : colour.over(tryColour('global.surface.ground')!);
  }

  /// Contrast of every checked token against each of its backgrounds.
  List<ContrastCheck> contrast() => [
    for (final spec in themeSchema)
      if (spec.use case final use? when use.minimum > 0)
        for (final background in spec.on)
          if ((tryColour(spec.path), _backdrop(background))
              case (final fg?, final bg?))
            (
              token: spec.path,
              background: background,
              use: use,
              foreground: fg.over(bg),
              backdrop: bg,
              ratio: contrastRatio(fg.over(bg), bg),
              minimum: use.minimum,
            ),
  ];
}

Object? _deepCopy(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => <String, dynamic>{
    for (final entry in map.entries) '${entry.key}': _deepCopy(entry.value),
  },
  final List<dynamic> list => [for (final item in list) _deepCopy(item)],
  _ => value,
};

void _merge(Map<String, dynamic> into, Map<String, dynamic> from) {
  for (final entry in from.entries) {
    final existing = into[entry.key];
    if (existing is Map<String, dynamic> && entry.value is Map) {
      _merge(existing, _deepCopy(entry.value) as Map<String, dynamic>);
    } else {
      into[entry.key] = _deepCopy(entry.value);
    }
  }
}
