import 'dart:js_interop';

import 'fetch.dart';

@JS('fetch')
external JSPromise<_Response> _fetch(JSString url, JSAny init);

extension type _Response._(JSObject _) implements JSObject {
  external int get status;
  external JSPromise<JSString> text();
}

@JS('localStorage')
external _Storage? get _localStorage;

extension type _Storage._(JSObject _) implements JSObject {
  external JSString? getItem(JSString key);
  external void setItem(JSString key, JSString value);
}

Future<FetchResponse> fetchPlatform(
  Uri url, {
  Map<String, String> headers = const {},
}) async {
  final _Response response;
  try {
    response = await _fetch(
      url.toString().toJS,
      {'headers': headers, 'cache': 'no-store'}.jsify()!,
    ).toDart;
  } catch (error) {
    throw FetchOffline('$error');
  }
  return (status: response.status, body: (await response.text().toDart).toDart);
}

ImportCache platformCache(String? directory) => _StorageCache();

/// Local storage holds the exact copies; a full or blocked store keeps them for this session.
final class _StorageCache implements ImportCache {
  final _memory = MemoryImportCache();

  static String _key(String key) => 'isn-workbench.import:$key';

  @override
  Future<String?> read(String key) async {
    try {
      final stored = _localStorage?.getItem(_key(key).toJS)?.toDart;
      if (stored != null) return stored;
    } catch (_) {}
    return _memory.read(key);
  }

  @override
  Future<void> write(String key, String content) async {
    await _memory.write(key, content);
    try {
      _localStorage?.setItem(_key(key).toJS, content.toJS);
    } catch (_) {}
  }
}
