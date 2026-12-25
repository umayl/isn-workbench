/// The ISN core's JSON boundary, `isn::api::respond`, for Dart.
///
/// On the desktop the core is the native library built from `native/isn_bridge`, called through
/// dart:ffi on a helper isolate. On the web it is the same Rust compiled to WebAssembly and run in
/// a Web Worker. Either way a read never runs on the isolate that asks for it.
library;

export 'src/channel.dart' show IsnCoreUnavailable;
export 'src/core.dart';
