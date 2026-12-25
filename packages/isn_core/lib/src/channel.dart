/// What `isn_respond` returns (native/isn_bridge/src/lib.rs), the exit codes of `isn json`.
abstract final class Status {
  /// A response.
  static const response = 0;

  /// The request itself cannot be read.
  static const unreadable = 2;

  /// The core stopped without a response: it panicked, or on the web its module trapped.
  static const failed = 101;
}

enum Operation { read, scene }

/// Carries requests to the core, one at a time, and answers them off the calling isolate.
abstract interface class Channel {
  /// The [Status] and the text that goes with it. Never called while an earlier call is pending.
  Future<(int, String)> send(Operation operation, String request);

  /// Stops the core. A read already running is not interrupted on the desktop.
  Future<void> close();
}

/// The core could not be started: the native library or the WebAssembly module was not found, or
/// did not load.
final class IsnCoreUnavailable implements Exception {
  const IsnCoreUnavailable(this.message);

  final String message;

  @override
  String toString() => 'IsnCoreUnavailable: $message';
}
