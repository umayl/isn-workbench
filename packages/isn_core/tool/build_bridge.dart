// Builds the core for the tests: the native library for this machine and the WebAssembly module,
// both from native/isn_bridge, copied into build/ beside this package's pubspec.
//
//     dart run tool/build_bridge.dart [native] [web]
//
// With no argument it builds both. Cargo's own CARGO_TARGET_DIR is respected.
import 'dart:convert';
import 'dart:io';

final _package = File.fromUri(Platform.script).parent.parent;
final _manifest = File.fromUri(_package.uri.resolve('../../native/isn_bridge/Cargo.toml')).path;

Future<void> main(List<String> args) async {
  final targets = args.isEmpty ? const ['native', 'web'] : args;
  final output = Directory.fromUri(_package.uri.resolve('build/'))..createSync(recursive: true);
  final target = await _targetDirectory();
  for (final name in targets) {
    final (cargoArgs, built) = switch (name) {
      'native' => (const <String>[], 'release/${_nativeLibrary()}'),
      'web' => (
        const ['--target', 'wasm32-unknown-unknown'],
        'wasm32-unknown-unknown/release/isn_bridge.wasm',
      ),
      _ => throw ArgumentError('unknown target `$name`: expected `native` or `web`'),
    };
    await _run('cargo', [
      'build',
      '--release',
      '--locked',
      '--manifest-path',
      _manifest,
      ...cargoArgs,
    ]);
    final from = File('$target/$built');
    final to = from.copySync(File.fromUri(output.uri.resolve(from.uri.pathSegments.last)).path);
    stdout.writeln('$name: ${to.path}');
  }
}

String _nativeLibrary() => Platform.isWindows
    ? 'isn_bridge.dll'
    : Platform.isMacOS
    ? 'libisn_bridge.dylib'
    : 'libisn_bridge.so';

Future<String> _targetDirectory() async {
  final result = await Process.run('cargo', [
    'metadata',
    '--format-version',
    '1',
    '--no-deps',
    '--manifest-path',
    _manifest,
  ], runInShell: Platform.isWindows);
  if (result.exitCode != 0) {
    throw ProcessException('cargo', ['metadata'], '${result.stderr}', result.exitCode);
  }
  return (jsonDecode(result.stdout as String) as Map<String, Object?>)['target_directory']
      as String;
}

Future<void> _run(String executable, List<String> args) async {
  final process = await Process.start(
    executable,
    args,
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  final code = await process.exitCode;
  if (code != 0) throw ProcessException(executable, args, 'exited with $code', code);
}
