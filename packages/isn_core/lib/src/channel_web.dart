import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'channel.dart';
import 'worker_source.dart';

extension type _Start._(JSObject _) implements JSObject {
  external factory _Start({String module});
}

extension type _Request._(JSObject _) implements JSObject {
  external factory _Request({String request, bool scene});
}

extension type _Reply._(JSObject _) implements JSObject {
  external bool? get ready;
  external String? get error;
  external int? get status;
  external String? get text;
}

/// Starts the worker and has it compile the module at [module], resolved against the page.
Future<Channel> openChannel(String? module) async {
  final url = Uri.base.resolve(module ?? 'isn_bridge.wasm').toString();
  final script = web.URL.createObjectURL(
    web.Blob([workerSource.toJS].toJS, web.BlobPropertyBag(type: 'text/javascript')),
  );
  final channel = _WebChannel(web.Worker(script.toJS), script);
  channel._worker.postMessage(_Start(module: url));
  try {
    await channel._started.future;
  } on Object {
    await channel.close();
    rethrow;
  }
  return channel;
}

final class _WebChannel implements Channel {
  _WebChannel(this._worker, this._script) {
    _worker.onmessage = ((web.MessageEvent event) => _receive(event.data as _Reply)).toJS;
    _worker.onerror = ((web.Event event) => _stop(
      event.isA<web.ErrorEvent>() ? (event as web.ErrorEvent).message : 'the core\'s worker failed',
    )).toJS;
  }

  final web.Worker _worker;
  final String _script;
  final _started = Completer<void>();
  Completer<(int, String)>? _pending;
  bool _closed = false;

  void _receive(_Reply reply) {
    if (!_started.isCompleted) {
      if (reply.ready == true) {
        _started.complete();
      } else {
        _started.completeError(IsnCoreUnavailable(reply.error ?? 'the module did not load'));
      }
      return;
    }
    final pending = _pending;
    _pending = null;
    pending?.complete((reply.status!, reply.text!));
  }

  void _stop(String reason) {
    if (!_started.isCompleted) _started.completeError(IsnCoreUnavailable(reason));
    _pending?.completeError(StateError(reason));
    _pending = null;
  }

  @override
  Future<(int, String)> send(Operation operation, String request) {
    if (_closed) return Future.error(StateError('the core is closed'));
    final pending = _pending = Completer<(int, String)>();
    _worker.postMessage(_Request(request: request, scene: operation == Operation.scene));
    return pending.future;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _worker.terminate();
    web.URL.revokeObjectURL(_script);
    _stop('the core is closed');
  }
}
