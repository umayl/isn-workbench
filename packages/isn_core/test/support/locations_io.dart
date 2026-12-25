import 'dart:io';

/// The native library built by tool/build_bridge.dart. `dart test` runs in the package's root.
String get bridge => File(
  'build/${Platform.isWindows
      ? 'isn_bridge.dll'
      : Platform.isMacOS
      ? 'libisn_bridge.dylib'
      : 'libisn_bridge.so'}',
).absolute.path;

Future<String> fixture(String name) => File('test/fixtures/$name').readAsString();

/// Whether the tests run in a browser.
const onTheWeb = false;
