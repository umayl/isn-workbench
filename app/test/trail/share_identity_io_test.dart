import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/trail/share_identity.dart';
import 'package:isn_workbench/trail/share_identity_io.dart';

void main() {
  test('opened trail survives a new storage instance and replaces its pointer', () {
    final directory = Directory(
      'test${Platform.pathSeparator}trail${Platform.pathSeparator}.resume-test',
    );
    addTearDown(() {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });
    final first = (
      study: 'shared:first',
      cursor: '2',
      coordinate: (key: '1/3', display: '⅓', number: 1 / 3),
      readingQuery: 'v',
      alsoRead: <String>['g'],
      queries: <String, String>{'v': 'v({coordinate})'},
      draftSource: 'v: +',
      draftBase: 2,
      rawMode: true,
      resumeAsShared: true,
    );
    final second = (
      study: 'shared:second',
      cursor: '3',
      coordinate: (key: 'π', display: 'π', number: null as double?),
      readingQuery: 'x',
      alsoRead: <String>[],
      queries: <String, String>{},
      draftSource: null as String?,
      draftBase: null as int?,
      rawMode: false,
      resumeAsShared: false,
    );
    final writer = FileOpenedTrailResume(directory);
    expect(writer.read(), isNull);
    writer.write(first);
    final reader = FileOpenedTrailResume(directory);
    expect(reader.read()!.study, first.study);
    expect(reader.read()!.coordinate, first.coordinate);
    expect(reader.read()!.queries, first.queries);
    expect(reader.read()!.draftSource, first.draftSource);
    expect(reader.read()!.draftBase, first.draftBase);
    expect(reader.read()!.rawMode, isTrue);
    expect(reader.read()!.resumeAsShared, isTrue);
    writer.write(second);
    expect(reader.read()!.study, second.study);
    expect(reader.read()!.coordinate, second.coordinate);
    expect(reader.read()!.draftSource, isNull);
    expect(reader.read()!.rawMode, isFalse);
    expect(reader.read()!.resumeAsShared, isFalse);
  });

  test('older resume records still restore as opened studies', () {
    final old = decodeOpenedTrailResume({
      'study': 'shared:old',
      'cursor': '1',
      'key': '0',
      'display': '0',
      'number': '0.0',
      'readingQuery': 'v',
      'alsoRead': <String>[],
      'queries': <String, String>{},
    });
    expect(old.resumeAsShared, isTrue);
    expect(old.draftSource, isNull);
  });
}
