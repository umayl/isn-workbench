import 'dart:js_interop';

import 'preferences_storage.dart';

@JS('localStorage')
external _Storage? get _localStorage;

extension type _Storage(JSObject _) implements JSObject {
  external String? getItem(String key);
  external void setItem(String key, String value);
}

const _key = 'isn.workbench.preferences';

PreferencesBackend createBackend() {
  try {
    final storage = _localStorage;
    if (storage == null) return MemoryPreferencesBackend();
    storage.getItem(_key);
    return _LocalStorageBackend(storage);
  } catch (_) {
    // Storage blocked by the browser, e.g. third-party or private mode.
    return MemoryPreferencesBackend();
  }
}

final class _LocalStorageBackend implements PreferencesBackend {
  _LocalStorageBackend(this._storage);

  final _Storage _storage;

  @override
  String get location => 'This browser’s storage for this site';

  @override
  bool get persistent => true;

  @override
  Future<String?> read() async => _storage.getItem(_key);

  @override
  Future<void> write(String contents) async => _storage.setItem(_key, contents);

  @override
  Future<String?> keepAside(String contents) async {
    final key = '$_key.unreadable';
    _storage.setItem(key, contents);
    return key;
  }
}
