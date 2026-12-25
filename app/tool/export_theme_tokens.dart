import 'dart:convert';
import 'dart:io';

import 'package:isn_workbench/preferences/shared_tokens.dart';
import 'package:isn_workbench/preferences/theme_document.dart';

const _usage = '''
Usage: dart run tool/export_theme_tokens.dart [--site | --css] [--check] <out>

  <out>            Contract tokens.json: version 1, schemes.light|dark.
  --site <out>     The site's tokens/theme.json shape (themes, motion,
                   share, site role map).
  --css <out>      A delimited CSS block; replaces the block in an existing
                   file or appends it.
  --check          Write nothing; exit 1 if <out> is not up to date.

Reads only the built-ins assets/theme/b-light.json and b-dark.json, and
fails if either has an issue, including WCAG AA contrast.''';

void main(List<String> args) {
  final check = args.contains('--check');
  final rest = args.where((a) => a != '--check').toList();
  final mode = rest.isNotEmpty && rest.first.startsWith('--')
      ? rest.removeAt(0)
      : 'contract';
  if (rest.length != 1 || !{'contract', '--site', '--css'}.contains(mode)) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final assets = Platform.script.resolve('../assets/theme/');
  final themes = <String, ThemeDocument>{};
  for (final name in ['light', 'dark']) {
    final file = File.fromUri(assets.resolve('b-$name.json'));
    final theme = ThemeDocument.parse(file.readAsStringSync());
    final issues = theme.validate();
    if (issues.isNotEmpty) {
      for (final issue in issues) {
        stderr.writeln('b-$name.json ${issue.path}: ${issue.message}');
      }
      exitCode = 65;
      return;
    }
    themes[name] = theme;
  }
  final light = themes['light']!, dark = themes['dark']!;

  final target = File(rest.single);
  final existing = target.existsSync() ? target.readAsStringSync() : null;
  final output = switch (mode) {
    '--site' => _json(siteThemeJson(light, dark)),
    '--css' => replaceCssBlock(existing ?? '', siteCssBlock(light, dark)),
    _ => _json(contractTokens(light, dark)),
  };
  if (check) {
    if (existing?.replaceAll('\r\n', '\n') != output) {
      stderr.writeln('${target.path} is out of date; rerun without --check.');
      exitCode = 1;
    }
    return;
  }
  target.writeAsStringSync(output);
}

String _json(Object value) =>
    '${const JsonEncoder.withIndent('  ').convert(value)}\n';
