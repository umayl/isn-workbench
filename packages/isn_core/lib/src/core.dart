import 'dart:async';

import 'channel.dart';
import 'channel_none.dart'
    if (dart.library.js_interop) 'channel_web.dart'
    if (dart.library.ffi) 'channel_native.dart';

/// What the core gave for one request.
sealed class Answer {
  const Answer();
}

/// A JSON response from ISN or VISN.
final class Responded extends Answer {
  const Responded(this.json);

  /// The response's JSON text.
  final String json;

  @override
  String toString() => 'Responded($json)';
}

/// The request itself cannot be read: the line `isn json` writes to standard error when it exits
/// with 2, as for an unknown field.
final class Unreadable extends Answer {
  const Unreadable(this.reason);

  final String reason;

  @override
  String toString() => 'Unreadable($reason)';
}

/// The core stopped without a response: it panicked, or on the web its module trapped, as it does
/// when the browser's stack runs out. The next request is read by a fresh instance on the web.
final class Failed extends Answer {
  const Failed(this.message);

  final String message;

  @override
  String toString() => 'Failed($message)';
}

/// A newer request was made, or the core was closed, before this one was answered. Its response,
/// if the core still produces one, is dropped.
final class Dropped extends Answer {
  const Dropped();

  @override
  String toString() => 'Dropped()';
}

/// The core, answering requests in the shape of docs/json.md off the calling isolate: on a helper
/// isolate through dart:ffi on the desktop, and in a Web Worker on the web.
///
/// The latest request wins. Requests are read one at a time, and a new request drops every
/// request made before it that has not been answered yet. A request still waiting is never read;
/// one already being read runs to the end, because the core cannot stop a read early, and its
/// response is dropped. So an answer is only ever delivered for the newest request, and a dropped
/// request's future completes with [Dropped] as soon as the newer request is made.
///
/// Each [IsnCore] is one such line of requests. Readers that must not drop each other's requests,
/// such as two panels, open one each.
final class IsnCore {
  IsnCore._(this._channel);

  /// Starts the core.
  ///
  /// [module] is, on the desktop, the path of the native library built from `native/isn_bridge`,
  /// by default `isn_bridge.dll`, `libisn_bridge.so` or `libisn_bridge.dylib` found where the
  /// platform finds libraries. On the web it is the URL of `isn_bridge.wasm`, by default beside
  /// the page. Throws [IsnCoreUnavailable] if it cannot be loaded.
  static Future<IsnCore> open({String? module}) async => IsnCore._(await openChannel(module));

  /// Starts [count] cores at once, as [open] does each, listed in the order they became ready, so
  /// the first is the one to read with first. On the web they share one compilation of the
  /// module. If any cannot be started, those that were are closed and the error is thrown.
  static Future<List<IsnCore>> openAll(int count, {String? module}) async {
    final ready = <IsnCore>[];
    try {
      await Future.wait([
        for (var i = 0; i < count; i++)
          openChannel(module).then((channel) => ready.add(IsnCore._(channel))),
      ]);
    } on Object {
      await Future.wait(ready.map((core) => core.close()));
      rethrow;
    }
    return List.unmodifiable(ready);
  }

  final Channel _channel;

  /// The newest request that has not been sent, and the answer of the newest request.
  (Operation, String)? _waiting;
  Completer<Answer>? _newest;
  bool _sending = false;
  bool _closed = false;

  /// Answers [request], a JSON request in the shape of docs/json.md, as `isn json` would.
  ///
  /// Completes with [Dropped] once a newer request is made, or the core is closed, before this
  /// one is answered.
  Future<Answer> respond(String request) => _submit(Operation.read, request);

  /// Reads one VISN scene in the shape of VISN's docs/scene.md, sharing [respond]'s queue.
  Future<Answer> scene(String request) => _submit(Operation.scene, request);

  Future<Answer> _submit(Operation operation, String request) {
    if (_closed) throw StateError('the core is closed');
    _drop();
    final answer = _newest = Completer<Answer>();
    _waiting = (operation, request);
    _send();
    return answer.future;
  }

  /// Stops the core, dropping any request not answered yet.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _drop();
    await _channel.close();
  }

  void _drop() {
    final newest = _newest;
    if (newest != null && !newest.isCompleted) newest.complete(const Dropped());
    _waiting = null;
  }

  Future<void> _send() async {
    if (_sending) return;
    _sending = true;
    for (var request = _waiting; request != null; request = _waiting) {
      final answer = _newest!;
      _waiting = null;
      Answer result;
      try {
        final (status, text) = await _channel.send(request.$1, request.$2);
        result = switch (status) {
          Status.response => Responded(text),
          Status.unreadable => Unreadable(text),
          _ => Failed(text),
        };
      } on Object catch (error) {
        result = Failed('$error');
      }
      if (!answer.isCompleted) answer.complete(result);
    }
    _sending = false;
  }
}
