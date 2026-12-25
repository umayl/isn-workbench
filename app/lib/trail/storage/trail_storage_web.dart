import 'dart:js_interop';

import '../../contracts/workbench.dart';
import 'trail_storage.dart';

TrailStorage platformStorage() => const WebTrailStorage();

@JS('localStorage')
external _Storage get _localStorage;

extension type _Storage._(JSObject _) implements JSObject {
  external String? getItem(String key);
  external void setItem(String key, String value);
}

/// `localStorage`: one key per study. `setItem` is atomic for a key.
final class WebTrailStorage implements TrailStorage {
  const WebTrailStorage();

  static String keyFor(StudyId study) => 'isn-workbench.trail.v1.$study';

  @override
  Future<String?> read(StudyId study) async =>
      _localStorage.getItem(keyFor(study));

  @override
  Future<void> write(StudyId study, String text) async =>
      _localStorage.setItem(keyFor(study), text);
}
