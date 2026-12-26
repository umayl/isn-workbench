import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/study.dart';

import 'support.dart';

const _source =
    'height(position) {\n    [0ₜ ⇒ 5ₜ] : 10 - position,\n}\n\n'
    'third: 1/3\n';

const _view = (
  id: 'drop',
  label: 'View: Drop',
  source: 'drop(position) {\n    [⇒] : { mark: dot, x: position, y: height(position) },\n}\n',
  query: 'drop({coordinate})',
  origin: null,
  acceptedBindings: null,
  spread: null,
);

TrailContext _context(String at) => (
  model: (
    study: 's',
    id: 1,
    source: _source,
    inputs: const <String, String>{},
    imports: const <ImportArtifact>[],
  ),
  view: _view,
  coordinate: (key: at, display: at, number: double.tryParse(at)),
);

void main() {
  group('coordinates over a range', () {
    test('are exact, and include the end a step lands on', () {
      expect(coordinatesOver('0', '1', '0.25'), [
        '0',
        '0.25',
        '0.5',
        '0.75',
        '1',
      ]);
      expect(coordinatesOver('0', '1', '1/3'), ['0', '1/3', '2/3', '1']);
      expect(coordinatesOver('-0.5', '0.4', '0.3'), [
        '-0.5',
        '-0.2',
        '0.1',
        '0.4',
      ]);
      expect(coordinatesOver('0', '0.9', '0.5'), ['0', '0.5']);
    });

    test('are never invented for a step that is not usable', () {
      expect(() => coordinatesOver('0', '1', '0'), throwsArgumentError);
      expect(() => coordinatesOver('0', '1', 'period'), throwsArgumentError);
      expect(() => coordinatesOver('2', '1', '1'), throwsArgumentError);
    });
  });

  test('a cell with a comma, quote or line break is quoted', () {
    const reading = (
      kind: 'value',
      display: 'a, "b"',
      type: 'expression',
      value: 'a, "b"',
      exact: null,
    );
    expect(
      readingsCsv('t', [
        (at: '1', readings: {'s': reading}),
      ]),
      't,s\r\n1,"a, ""b"""\r\n',
    );
  });

  group('exports read by the core', () {
    late IsnStudyEngine engine;
    setUp(() async {
      engine = await IsnStudyEngine.open(
        module: nativeBridge(),
        queries: const {'height': 'height({coordinate})'},
      );
    });
    tearDown(() => engine.close());

    test('a reading at t keeps exact rationals as strings', () async {
      final json = jsonDecode(
        readingJson(await engine.exportAt(_context('2.5'))),
      ) as Map<String, dynamic>;
      expect(json['at'], '2.5');
      final readings = json['readings'] as Map<String, dynamic>;
      expect(readings.keys, ['height', 'third']);
      expect(readings['height'], {
        'kind': 'value',
        'type': 'number',
        'value': '15/2',
        'exact': true,
        'display': isA<String>(),
      });
      expect(readings['third']['value'], '1/3');
      expect(readings['third']['exact'], isTrue);
    });

    test('a reading over a range has a column per stream', () async {
      final frames = await engine.exportOver(
        _context('0'),
        coordinatesOver('4', '6', '1'),
      );
      final csv = readingsCsv('t', frames);
      final lines = csv.split('\r\n');
      expect(lines[0], 't,height,third');
      expect(lines[1], '4,6,1/3');
      expect(lines[2], '5,5,1/3');
      expect(lines[3], '6,no value,1/3');
      expect(lines.last, isEmpty);
    });
  });
}
