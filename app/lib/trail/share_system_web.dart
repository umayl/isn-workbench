import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('navigator')
external JSObject get _navigator;

bool get available => _navigator.has('share');

Future<bool> share(Uri url) async {
  if (!available) throw UnsupportedError('System sharing is unavailable.');
  final request = {'url': url.toString()}.jsify();
  final promise = _navigator.callMethod<JSPromise<JSAny?>>(
    'share'.toJS,
    request,
  );
  try {
    await promise.toDart;
    return true;
  } on Object catch (error) {
    if ('$error'.contains('AbortError')) return false;
    rethrow;
  }
}
