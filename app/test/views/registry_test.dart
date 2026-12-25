import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/study.dart';
import 'package:isn_workbench/views/registry.dart';

import '../study/support.dart';

const _model = (
  study: 'ball',
  id: 1,
  source: 'height() {\n    [0ₜ ⇒ 5ₜ] : 10 - t,\n}\n',
  inputs: <String, String>{},
  imports: <ImportArtifact>[],
);

void main() {
  test('copies VISN views verbatim from the pinned revision', () {
    final visn = Directory('../../visn/views');
    if (!visn.existsSync()) {
      markTestSkipped('the VISN checkout is not beside this repository');
      return;
    }
    for (final base in visnBuiltIns) {
      final file = File('${visn.path}/${base.path.split('/').last}');
      expect(
        base.source,
        file.readAsStringSync().replaceAll('\r\n', '\n'),
        reason: base.path,
      );
    }
  });

  test('binds only the free names the program leaves free', () {
    final lanes = look(visnBuiltIns.first, _model, 'height');
    expect(lanes.source, startsWith(visnLanesSource));
    expect(lanes.source, endsWith('\ngap: 1\n'));
    expect(lanes.query, 'lane(height, 0)');
    expect(baseOf(lanes)?.id, 'lanes');

    final bound = (
      study: 'ball',
      id: 2,
      source: '${_model.source}r: 3\n',
      inputs: const {'turn': '1'},
      imports: const <ImportArtifact>[],
    );
    expect(look(visnBuiltIns.last, bound, 'height').source, visnOrbitSource);
  });

  test('lists VISN looks, authored and imported views once each', () {
    final imported = (
      study: 'ball',
      id: 3,
      source: _model.source,
      inputs: const <String, String>{},
      imports: [
        (
          source: const PinnedRepositoryFile('a', 'b', 'views/drop.isn', 'c'),
          destination: ImportDestination.view,
          content: 'drop(f) {\n    [⇒] : { mark: dot, y: f(t) },\n}\n',
        ),
      ],
    );
    final views = availableViews(
      model: imported,
      stream: 'height',
      authored: builtInViews,
      current: orbitView,
    );
    expect(views.map((view) => view.id), [
      'lanes:height',
      'orbit:height',
      'orbit',
      'lanes',
      'import:drop.isn',
    ]);
    expect(views.last.query, 'drop(height)');
    expect(views.last.label, 'View: drop');
  });

  group('with the core', () {
    late IsnStudyEngine engine;

    setUp(() async {
      engine = await IsnStudyEngine.open(module: nativeBridge());
    });
    tearDown(() => engine.close());

    Future<ReadFrame> read(ViewState view) => engine.read((
      ticket: 1,
      context: (
        model: _model,
        view: view,
        coordinate: (key: '2', display: '2', number: 2.0),
      ),
    ));

    test('Lanes and Orbit draw the same reading at the same t', () async {
      final lanes = await read(look(visnBuiltIns.first, _model, 'height'));
      final orbit = await read(look(visnBuiltIns.last, _model, 'height'));
      expect(lanes.diagnostics.where((d) => d.severity.index == 0), isEmpty);
      expect(orbit.diagnostics.where((d) => d.severity.index == 0), isEmpty);
      expect(lanes.readings['height']?.display, '8');
      expect(orbit.readings['height']?.display, '8');

      final dot = lanes.marks.single;
      expect(dot.positions['x'], 2);
      expect(dot.positions['y'], 8);
      expect(dot.provenance.channels['y']?.document, 'ball:view:lanes:height');

      final angle = math.pi / 4 * 2;
      final ring = orbit.marks.single;
      expect(ring.positions['x'], closeTo(20 * math.cos(angle), 1e-9));
      expect(ring.positions['y'], closeTo(20 * math.sin(angle), 1e-9));
    });
  });
}
