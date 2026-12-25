import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/widgets.dart';

import 'local_files.dart';

LocalFiles get localFiles => const _Browser();

@JS('document')
external _Document get _document;

@JS('window')
external _EventTarget get _window;

extension type _Document._(JSObject _) implements JSObject {
  external _Input createElement(String tag);
  external _Element get body;
}

extension type _EventTarget._(JSObject _) implements JSObject {
  external void addEventListener(String type, JSFunction listener);
  external void removeEventListener(String type, JSFunction listener);
}

extension type _Element._(JSObject _) implements _EventTarget {
  external void append(_Element child);
  external void remove();
}

extension type _Input._(JSObject _) implements _Element {
  external set type(String value);
  external set multiple(bool value);
  external set webkitdirectory(bool value);
  external _FileList? get files;
  external void click();
  external _Style get style;
}

extension type _Style._(JSObject _) implements JSObject {
  external set display(String value);
}

extension type _FileList._(JSObject _) implements JSObject {
  external int get length;
  external _File? item(int index);
}

extension type _File._(JSObject _) implements JSObject {
  external String get name;
  external String get webkitRelativePath;
  external JSPromise<JSString> text();
}

extension type _DragEvent._(JSObject _) implements JSObject {
  external void preventDefault();
  external _DataTransfer? get dataTransfer;
}

extension type _DataTransfer._(JSObject _) implements JSObject {
  external _FileList? get files;
  external JSArray<JSString> get types;
  external set dropEffect(String value);
}

final class _Browser implements LocalFiles {
  const _Browser();

  @override
  bool get canChoose => true;

  @override
  bool get canDrop => true;

  @override
  bool get canOpenPaths => false;

  @override
  Future<List<PickedFile>> chooseFiles() async {
    final files = await _choose(folder: false);
    return [
      for (final file in files) (name: file.name, content: await _read(file)),
    ];
  }

  @override
  Future<ProjectFolder?> chooseFolder() async {
    final files = await _choose(folder: true);
    if (files.isEmpty) return null;
    final relative = [
      for (final file in files) (path: file.webkitRelativePath, file: file),
    ];
    final name = relative.first.path.split('/').first;
    final contents = <({String path, String content})>[];
    for (final (:path, :file) in relative) {
      final inside = path.contains('/')
          ? path.substring(path.indexOf('/') + 1)
          : path;
      if (!inside.toLowerCase().endsWith('.isn') && inside != 'isn.manifest') {
        continue;
      }
      contents.add((path: inside, content: await _read(file)));
    }
    return projectOf(name, contents);
  }

  Future<List<_File>> _choose({required bool folder}) {
    final done = Completer<List<_File>>();
    final input = _document.createElement('input')
      ..type = 'file'
      ..multiple = !folder;
    if (folder) input.webkitdirectory = true;
    input.style.display = 'none';
    void finish(JSAny? _) {
      if (done.isCompleted) return;
      final list = input.files;
      done.complete([
        if (list != null)
          for (var i = 0; i < list.length; i++) ?list.item(i),
      ]);
      input.remove();
    }

    input.addEventListener('change', finish.toJS);
    input.addEventListener('cancel', finish.toJS);
    _document.body.append(input);
    input.click();
    return done.future;
  }

  @override
  Future<Object> openPath(String path) =>
      Future.error(UnsupportedError('A browser tab cannot read paths'));

  @override
  void Function() listenForDrops({
    required void Function(bool over) dragging,
    required void Function(List<PickedFile> files, List<String> problems)
    dropped,
  }) {
    var depth = 0;
    bool carriesFiles(_DragEvent event) =>
        event.dataTransfer?.types.toDart.any((t) => t.toDart == 'Files') ??
        false;
    final enter = ((_DragEvent event) {
      if (!carriesFiles(event)) return;
      event.preventDefault();
      if (depth++ == 0) dragging(true);
    }).toJS;
    final over = ((_DragEvent event) {
      if (!carriesFiles(event)) return;
      event.preventDefault();
      event.dataTransfer?.dropEffect = 'copy';
    }).toJS;
    final leave = ((_DragEvent event) {
      if (!carriesFiles(event)) return;
      if (depth > 0 && --depth == 0) dragging(false);
    }).toJS;
    final drop = ((_DragEvent event) {
      if (!carriesFiles(event)) return;
      event.preventDefault();
      depth = 0;
      dragging(false);
      final list = event.dataTransfer?.files;
      final files = [
        if (list != null)
          for (var i = 0; i < list.length; i++) ?list.item(i),
      ];
      unawaited(() async {
        final read = <PickedFile>[];
        final problems = <String>[];
        for (final file in files) {
          try {
            read.add((name: file.name, content: await _read(file)));
          } catch (_) {
            problems.add('${file.name} could not be read as a text file.');
          }
        }
        dropped(read, problems);
      }());
    }).toJS;
    _window
      ..addEventListener('dragenter', enter)
      ..addEventListener('dragover', over)
      ..addEventListener('dragleave', leave)
      ..addEventListener('drop', drop);
    return () {
      _window
        ..removeEventListener('dragenter', enter)
        ..removeEventListener('dragover', over)
        ..removeEventListener('dragleave', leave)
        ..removeEventListener('drop', drop);
    };
  }

  @override
  Widget dropTarget({
    required Widget child,
    required void Function(bool over) dragging,
    required void Function(List<PickedFile> files, List<String> problems)
    dropped,
  }) => child;
}

Future<String> _read(_File file) async => (await file.text().toDart).toDart;
