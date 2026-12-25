import 'dart:convert';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';

import 'local_files.dart';

LocalFiles get localFiles => const _Desktop();

// file_selector and desktop_drop serve desktop windows; other io platforms read typed paths.
final _desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

// The first group is the dialog's default filter, so it lists every kind the intake takes.
const _types = [
  XTypeGroup(
    label: 'ISN, theme or manifest',
    extensions: ['isn', 'json', 'manifest'],
  ),
  XTypeGroup(label: 'ISN', extensions: ['isn']),
  XTypeGroup(label: 'Theme', extensions: ['json']),
  XTypeGroup(label: 'Manifest', extensions: ['manifest']),
];

/// The desktop chooses with the system file dialog (file_selector), takes drops on the window
/// (desktop_drop) and also reads typed paths.
final class _Desktop implements LocalFiles {
  const _Desktop();

  @override
  bool get canChoose => _desktop;

  @override
  bool get canDrop => _desktop;

  @override
  bool get canOpenPaths => true;

  @override
  Future<List<PickedFile>> chooseFiles() async {
    final chosen = await openFiles(acceptedTypeGroups: _types);
    return [
      for (final file in chosen)
        (name: file.name, content: await _text(File(file.path))),
    ];
  }

  @override
  Future<ProjectFolder?> chooseFolder() async {
    final path = await getDirectoryPath();
    if (path == null) return null;
    return await openPath(path) as ProjectFolder;
  }

  @override
  Future<Object> openPath(String path) async {
    final type = await FileSystemEntity.type(path);
    switch (type) {
      case FileSystemEntityType.file:
        return (name: _base(path), content: await _text(File(path)));
      case FileSystemEntityType.directory:
        final root = Directory(path);
        final files = <({String path, String content})>[];
        await for (final entity in root.list(
          recursive: true,
          followLinks: false,
        )) {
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

  @override
  Widget dropTarget({
    required Widget child,
    required void Function(bool over) dragging,
    required void Function(List<PickedFile> files, List<String> problems)
    dropped,
  }) => !_desktop
      ? child
      : DropTarget(
          onDragEntered: (_) => dragging(true),
          onDragExited: (_) => dragging(false),
          onDragDone: (detail) async {
            dragging(false);
            final (files, problems) = await readDrop([
              for (final item in detail.files)
                (path: item.path, folder: item is DropItemDirectory),
            ]);
            dropped(files, problems);
          },
          child: child,
        );
}

/// Reads dropped [items] as files to preview; folders and unreadable files become problems
/// that say why, never silent skips.
Future<(List<PickedFile>, List<String>)> readDrop(
  List<({String path, bool folder})> items,
) async {
  final files = <PickedFile>[];
  final problems = <String>[];
  for (final item in items) {
    final name = _base(item.path);
    if (item.folder ||
        await FileSystemEntity.type(item.path) ==
            FileSystemEntityType.directory) {
      problems.add(
        '$name is a folder. Open a folder as a study; import one file at a time.',
      );
      continue;
    }
    try {
      files.add((name: name, content: await _text(File(item.path))));
    } on FileSystemException catch (error) {
      problems.add('$name: ${error.message}');
    }
  }
  return (files, problems);
}

String _base(String path) {
  final parts = path
      .replaceAll(r'\', '/')
      .split('/')
      .where((p) => p.isNotEmpty);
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
