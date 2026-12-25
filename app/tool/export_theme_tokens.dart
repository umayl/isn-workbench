import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(
      'Usage: dart run tool/export_theme_tokens.dart <tokens.json>',
    );
    exitCode = 64;
    return;
  }

  final assets = Platform.script.resolve('../assets/theme/');
  final schemes = <String, Object?>{};
  for (final name in ['light', 'dark']) {
    final file = File.fromUri(assets.resolve('b-$name.json'));
    final tokens = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final global = tokens['global'] as Map<String, dynamic>;
    final lines = global['line'] as Map<String, dynamic>;
    final fonts = global['font'] as Map<String, dynamic>;
    schemes[name] = {
      'surface': global['surface'],
      'ink': global['ink'],
      'meaning': global['meaning'],
      'hairline': lines['hair'],
      'notationFace': fonts['notation'],
      'motion': tokens['motion'],
    };
  }
  final json = const JsonEncoder.withIndent('  ')
      .convert({'version': 1, 'schemes': schemes});
  File(args.single).writeAsStringSync('$json\n');
}
