import 'dart:io';

/// The native bridge built by `dart run tool/build_bridge.dart native` in packages/isn_core.
String nativeBridge() {
  final library = Platform.isWindows
      ? 'isn_bridge.dll'
      : Platform.isMacOS
      ? 'libisn_bridge.dylib'
      : 'libisn_bridge.so';
  return Directory.current.uri
      .resolve('../packages/isn_core/build/$library')
      .toFilePath();
}
