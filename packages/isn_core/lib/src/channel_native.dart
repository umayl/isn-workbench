import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'channel.dart';

typedef _RespondC = Int32 Function(Pointer<Uint8>, Size, Pointer<Uint8>, Pointer<Uint8>);
typedef _Respond = int Function(Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>);
typedef _AllocC = Pointer<Uint8> Function(Size);
typedef _Alloc = Pointer<Uint8> Function(int);
typedef _FreeC = Void Function(Pointer<Uint8>, Size);
typedef _Free = void Function(Pointer<Uint8>, int);

String get _defaultLibrary => Platform.isWindows
    ? 'isn_bridge.dll'
    : Platform.isMacOS
    ? 'libisn_bridge.dylib'
    : 'libisn_bridge.so';

/// Loads the native library on a helper isolate, which then answers every request.
Future<Channel> openChannel(String? module) async {
  final replies = ReceivePort('isn_core replies');
  final exits = ReceivePort('isn_core exit');
  final Isolate helper;
  try {
    helper = await Isolate.spawn(
      _serve,
      (module ?? _defaultLibrary, replies.sendPort),
      debugName: 'isn_core',
      onExit: exits.sendPort,
    );
  } on Object {
    replies.close();
    exits.close();
    rethrow;
  }
  final channel = _NativeChannel(helper, replies, exits);
  await channel._started.future;
  return channel;
}

final class _NativeChannel implements Channel {
  _NativeChannel(this._helper, this._replies, this._exits) {
    _replies.listen(_receive);
    _exits.listen((_) => _stop('the core\'s isolate exited'));
  }

  final Isolate _helper;
  final ReceivePort _replies;
  final ReceivePort _exits;
  final _started = Completer<void>();
  SendPort? _requests;
  Completer<(int, String)>? _pending;

  void _receive(Object? message) {
    switch (message) {
      case SendPort requests:
        _requests = requests;
        _started.complete();
      case String reason when !_started.isCompleted:
        _started.completeError(IsnCoreUnavailable(reason));
        _close();
      case (int status, String text):
        final pending = _pending;
        _pending = null;
        pending?.complete((status, text));
    }
  }

  void _stop(String reason) {
    if (!_started.isCompleted) _started.completeError(IsnCoreUnavailable(reason));
    _pending?.completeError(StateError(reason));
    _pending = null;
    _close();
  }

  void _close() {
    _replies.close();
    _exits.close();
  }

  @override
  Future<(int, String)> send(Operation operation, String request) {
    final requests = _requests;
    if (requests == null) return Future.error(StateError('the core is closed'));
    final pending = _pending = Completer<(int, String)>();
    requests.send((operation, request));
    return pending.future;
  }

  @override
  Future<void> close() async {
    _requests = null;
    _helper.kill();
    _stop('the core is closed');
  }
}

/// The helper isolate: opens the library, sends back the port for requests, then answers each.
void _serve((String, SendPort) start) {
  final (path, replies) = start;
  final DynamicLibrary library;
  try {
    library = DynamicLibrary.open(path);
  } on Object catch (error) {
    replies.send('$error');
    return;
  }
  final respond = library.lookupFunction<_RespondC, _Respond>('isn_respond');
  final scene = library.lookupFunction<_RespondC, _Respond>('visn_respond');
  final alloc = library.lookupFunction<_AllocC, _Alloc>('isn_alloc');
  final free = library.lookupFunction<_FreeC, _Free>('isn_free');
  final word = sizeOf<IntPtr>();

  int readWord(Pointer<Uint8> at) {
    final bytes = ByteData.sublistView(at.asTypedList(word));
    return word == 8 ? bytes.getUint64(0, Endian.host) : bytes.getUint32(0, Endian.host);
  }

  final requests = ReceivePort('isn_core requests');
  requests.listen((message) {
    final (operation, source) = message as (Operation, String);
    final bytes = utf8.encode(source);
    final request = alloc(bytes.length);
    request.asTypedList(bytes.length).setAll(0, bytes);
    final slots = alloc(2 * word);
    final read = operation == Operation.scene ? scene : respond;
    final status = read(request, bytes.length, slots, slots + word);
    final out = Pointer<Uint8>.fromAddress(readWord(slots));
    final length = readWord(slots + word);
    final text = utf8.decode(out.asTypedList(length));
    free(out, length);
    free(slots, 2 * word);
    free(request, bytes.length);
    replies.send((status, text));
  });
  replies.send(requests.sendPort);
}
