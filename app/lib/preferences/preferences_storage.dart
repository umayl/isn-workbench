/// Where preferences live. Conditional imports pick a file on desktop,
/// `localStorage` on the web, or memory when neither is available.
library;

import 'preferences_storage_memory.dart'
    if (dart.library.io) 'preferences_storage_io.dart'
    if (dart.library.js_interop) 'preferences_storage_web.dart'
    as platform;

abstract interface class PreferencesBackend {
  /// Human-readable location for Settings › Save & load.
  String get location;

  /// False when nothing survives a restart.
  bool get persistent;

  Future<String?> read();

  Future<void> write(String contents);

  /// Keeps an unreadable file aside before it is replaced.
  Future<String?> keepAside(String contents);
}

PreferencesBackend defaultPreferencesBackend() => platform.createBackend();

final class MemoryPreferencesBackend implements PreferencesBackend {
  MemoryPreferencesBackend([this.contents]);

  String? contents;
  String? keptAside;
  int writes = 0;

  @override
  String get location => 'Memory only — lost when the workbench closes';

  @override
  bool get persistent => false;

  @override
  Future<String?> read() async => contents;

  @override
  Future<void> write(String contents) async {
    writes++;
    this.contents = contents;
  }

  @override
  Future<String?> keepAside(String contents) async {
    keptAside = contents;
    return 'memory';
  }
}
