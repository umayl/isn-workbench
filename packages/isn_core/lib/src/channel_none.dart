import 'channel.dart';

/// A platform with neither dart:ffi nor dart:js_interop has no way to reach the core.
Future<Channel> openChannel(String? module) async =>
    throw const IsnCoreUnavailable('this platform has neither dart:ffi nor dart:js_interop');
