import 'dart:js_interop';

import 'package:web/web.dart' as web;

// `dart test` serves the package's root and loads each test from a page in test/.

/// The WebAssembly module built by tool/build_bridge.dart.
String get bridge => Uri.base.resolve('../build/isn_bridge.wasm').toString();

Future<String> fixture(String name) async {
  final response = await web.window
      .fetch(Uri.base.resolve('fixtures/$name').toString().toJS)
      .toDart;
  if (!response.ok) throw StateError('fixtures/$name: ${response.status}');
  return (await response.text().toDart).toDart;
}

/// Whether the tests run in a browser, where the core runs in a Web Worker.
const onTheWeb = true;
