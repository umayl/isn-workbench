import 'package:flutter/widgets.dart';

import 'local_files.dart';

LocalFiles get localFiles => const _None();

final class _None implements LocalFiles {
  const _None();

  @override
  bool get canChoose => false;

  @override
  bool get canDrop => false;

  @override
  bool get canOpenPaths => false;

  @override
  Future<List<PickedFile>> chooseFiles() async => const [];

  @override
  Future<ProjectFolder?> chooseFolder() async => null;

  @override
  Future<Object> openPath(String path) =>
      Future.error(UnsupportedError('No file access on this platform'));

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
  }) => child;
}
