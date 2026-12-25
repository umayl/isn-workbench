import 'dart:convert';
import 'dart:io';

import '../../contracts/workbench.dart';
import 'trail_storage.dart';

TrailStorage platformStorage() => FileTrailStorage(defaultTrailDirectory());

/// The per-user application data folder, without a plugin.
Directory defaultTrailDirectory() {
  final env = Platform.environment;
  String? base;
  if (Platform.isWindows) {
    base = env['APPDATA'] ?? env['LOCALAPPDATA'];
    if (base != null) return Directory('$base\\ISN Workbench\\trails');
  } else if (Platform.isMacOS) {
    base = env['HOME'];
    if (base != null) {
      return Directory(
        '$base/Library/Application Support/ISN Workbench/trails',
      );
    }
  } else {
    base =
        env['XDG_DATA_HOME'] ??
        (env['HOME'] == null ? null : '${env['HOME']}/.local/share');
    if (base != null) return Directory('$base/isn-workbench/trails');
  }
  throw UnsupportedError('No home or application data folder for trails');
}

/// One JSON file per study. A write goes to a sibling file that is flushed
/// and then renamed over the old one, so a crash leaves one whole version.
final class FileTrailStorage implements TrailStorage {
  FileTrailStorage(this.directory);

  final Directory directory;

  File fileFor(StudyId study) => File(
    '${directory.path}${Platform.pathSeparator}'
    '${base64Url.encode(utf8.encode(study)).replaceAll('=', '')}.trail.json',
  );

  @override
  Future<String?> read(StudyId study) async {
    final file = fileFor(study);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  @override
  Future<void> write(StudyId study, String text) async {
    await directory.create(recursive: true);
    final file = fileFor(study);
    final next = File('${file.path}.next');
    await next.writeAsString(text, flush: true);
    await next.rename(file.path);
  }
}
