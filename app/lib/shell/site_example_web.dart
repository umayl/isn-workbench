import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

// This single-screen app must not put a Flutter route between it and the site.
void configureHistory() => ui_web.urlStrategy = null;

@JS('fetch')
external JSPromise<_Response> _fetch(JSString url, JSAny? options);

extension type _Response(JSObject _) implements JSObject {
  external JSBoolean get ok;
  external JSNumber get status;
  external JSString get url;
  external JSPromise<JSString> text();
}

@JS('workbenchReturnToExample')
external void _returnToExample(JSString url);

Future<String> fetchSnapshot(Uri url) async {
  final response = await _fetch(
    url.toString().toJS,
    {'redirect': 'error'}.jsify(),
  ).toDart;
  if (!response.ok.toDart || Uri.parse(response.url.toDart) != url) {
    throw StateError(
      'Could not load the pinned example (${response.status.toDartInt}).',
    );
  }
  return (await response.text().toDart).toDart;
}

void returnToExample(Uri url) => _returnToExample(url.toString().toJS);
