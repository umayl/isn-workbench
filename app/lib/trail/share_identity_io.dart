import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'share_identity.dart';
import 'storage/trail_storage_io.dart';

String identity(String fragment) =>
    'shared:${DateTime.now().microsecondsSinceEpoch}:${Random().nextInt(0x7fffffff)}';

void remember(OpenedTrailResume value, {bool clearAddress = false}) =>
    FileOpenedTrailResume(defaultTrailDirectory()).write(value);

OpenedTrailResume? resume() =>
    FileOpenedTrailResume(defaultTrailDirectory()).read();

/// Stored separately from the graph so an opening never replaces a study.
final class FileOpenedTrailResume {
  FileOpenedTrailResume(this.directory);

  final Directory directory;

  File get _file =>
      File('${directory.path}${Platform.pathSeparator}opened-trail.json');

  void write(OpenedTrailResume value) {
    directory.createSync(recursive: true);
    final next = File('${_file.path}.next');
    next.writeAsStringSync(
      jsonEncode(encodeOpenedTrailResume(value)),
      flush: true,
    );
    next.renameSync(_file.path);
  }

  OpenedTrailResume? read() {
    if (!_file.existsSync()) return null;
    try {
      return decodeOpenedTrailResume(
        jsonDecode(_file.readAsStringSync()) as Map,
      );
    } on Object {
      throw const FormatException('The opened trail cannot be resumed.');
    }
  }
}
