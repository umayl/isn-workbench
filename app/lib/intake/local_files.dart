import 'package:flutter/widgets.dart';

import 'local_files_none.dart'
    if (dart.library.js_interop) 'local_files_web.dart'
    if (dart.library.io) 'local_files_io.dart'
    as platform;
import 'manifest.dart';

typedef PickedFile = ({String name, String content});

/// A folder opened as a project: its `.isn` files and its manifest, if it has one. The entry
/// file is the user's choice among [studies]; none is guessed.
typedef ProjectFolder = ({
  String name,
  List<({String path, String content})> studies,
  Manifest? manifest,
});

/// Files, folders and drops on this platform.
abstract interface class LocalFiles {
  /// Whether the platform has its own file chooser. Without one, [openPath] reads a typed path.
  bool get canChoose;

  /// Whether files can be dropped on the window.
  bool get canDrop;

  /// Whether paths can be read directly (desktop).
  bool get canOpenPaths;

  /// Lets the user choose files. An empty list means cancelled.
  Future<List<PickedFile>> chooseFiles();

  /// Lets the user choose a folder. `null` means cancelled.
  Future<ProjectFolder?> chooseFolder();

  /// Reads the file or folder at [path]: a file gives one [PickedFile], a folder a project.
  Future<Object> openPath(String path);

  /// Starts delivering drops. [dragging] reports while files are held over the window. Returns a
  /// function that stops listening.
  ///
  /// Platforms whose drops arrive through a widget (desktop) do it in [dropTarget] instead, and
  /// this returns a function that does nothing; the region uses both.
  void Function() listenForDrops({
    required void Function(bool over) dragging,
    required void Function(List<PickedFile> files, List<String> problems)
    dropped,
  });

  /// [child], wrapped to receive drops where the platform needs a widget for them.
  Widget dropTarget({
    required Widget child,
    required void Function(bool over) dragging,
    required void Function(List<PickedFile> files, List<String> problems)
    dropped,
  });
}

LocalFiles get localFiles => platform.localFiles;

/// The project made from [files] (relative paths with `/`), as both platforms read folders.
ProjectFolder projectOf(
  String name,
  List<({String path, String content})> files,
) {
  final studies = [
    for (final f in files)
      if (f.path.toLowerCase().endsWith('.isn')) f,
  ]..sort((a, b) => a.path.compareTo(b.path));
  final manifest = files
      .where((f) => f.path == manifestFileName)
      .map((f) => parseManifest(f.path, f.content))
      .firstOrNull;
  return (name: name, studies: List.unmodifiable(studies), manifest: manifest);
}
