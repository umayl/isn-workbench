import 'dart:io';

import 'preferences_storage.dart';

PreferencesBackend createBackend() {
  final directory = preferencesDirectory();
  if (directory == null) return MemoryPreferencesBackend();
  return FilePreferencesBackend(File('${directory.path}${Platform.pathSeparator}preferences.json'));
}

/// The per-user configuration folder for the platform.
Directory? preferencesDirectory() {
  final env = Platform.environment;
  final sep = Platform.pathSeparator;
  String? base;
  if (Platform.isWindows) {
    base = env['APPDATA'];
  } else if (Platform.isMacOS) {
    final home = env['HOME'];
    if (home != null) base = '$home/Library/Application Support';
  } else {
    base = env['XDG_CONFIG_HOME'] ??
        (env['HOME'] == null ? null : '${env['HOME']}/.config');
  }
  if (base == null || base.isEmpty) return null;
  return Directory('$base${sep}ISN Workbench');
}

final class FilePreferencesBackend implements PreferencesBackend {
  FilePreferencesBackend(this.file);

  final File file;

  @override
  String get location => file.path;

  @override
  bool get persistent => true;

  @override
  Future<String?> read() async {
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  /// Writes beside the file and renames, so a crash never leaves half a file.
  @override
  Future<void> write(String contents) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(contents, flush: true);
    if (Platform.isWindows && await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  @override
  Future<String?> keepAside(String contents) async {
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
      RegExp('[^0-9]'),
      '',
    );
    final aside = File('${file.path}.unreadable-$stamp');
    await file.parent.create(recursive: true);
    await aside.writeAsString(contents, flush: true);
    return aside.path;
  }
}
