import 'dart:convert';
import 'dart:io';

import 'local_files.dart';

LocalFiles get localFiles => const _Desktop();

/// The desktop reads typed paths. A native chooser and window drops need plugins the app does
/// not depend on yet (file_selector, desktop_drop), so [canChoose] and [canDrop] are false.
final class _Desktop implements LocalFiles {
  const _Desktop();

  @override
  bool get canChoose => false;

  @override
  bool get canDrop => false;

  @override
  bool get canOpenPaths => true;

  @override
  Future<List<PickedFile>> chooseFiles() async => const [];

  @override
  Future<ProjectFolder?> chooseFolder() async => null;

  @override
  Future<Object> openPath(String path) async {
    final type = await FileSystemEntity.type(path);
    switch (type) {
      case FileSystemEntityType.file:
        return (name: _base(path), content: await _text(File(path)));
      case FileSystemEntityType.directory:
        final root = Directory(path);
        final files = <({String path, String content})>[];
        await for (final entity in root.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final relative = entity.path
              .substring(root.path.length)
              .replaceAll(r'\', '/')
              .replaceFirst(RegExp('^/+'), '');
          if (!relative.toLowerCase().endsWith('.isn') &&
              relative != 'isn.manifest') {
            continue;
          }
          files.add((path: relative, content: await _text(entity)));
        }
        return projectOf(_base(path), files);
      default:
        throw FileSystemException('Nothing to open here', path);
    }
  }

  @override
  void Function() listenForDrops({
    required void Function(bool over) dragging,
    required void Function(List<PickedFile> files, List<String> problems)
    dropped,
  }) => () {};
}

String _base(String path) {
  final parts = path.replaceAll(r'\', '/').split('/').where((p) => p.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

Future<String> _text(File file) async {
  final bytes = await file.readAsBytes();
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw FileSystemException('Not UTF-8 text', file.path);
  }
}
