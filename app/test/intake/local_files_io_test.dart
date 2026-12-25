import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/intake/local_files_io.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory('.dart_tool/intake_drop_test').create(recursive: true);
    addTearDown(() => root.delete(recursive: true));
  });

  test('a desktop drop reads files and names what it cannot take', () async {
    final study = File('${root.path}/decay.isn')..writeAsStringSync('k = 1/2\n');
    final binary = File('${root.path}/image.isn')..writeAsBytesSync([0xff, 0xfe, 0x00]);
    final folder = await Directory('${root.path}/library').create();

    final (files, problems) = await readDrop([
      (path: study.path, folder: false),
      (path: binary.path, folder: false),
      (path: folder.path, folder: false),
    ]);

    expect(files, [(name: 'decay.isn', content: 'k = 1/2\n')]);
    expect(problems, [
      'image.isn: Not UTF-8 text',
      'library is a folder. Open a folder as a study; import one file at a time.',
    ]);
  });
}
