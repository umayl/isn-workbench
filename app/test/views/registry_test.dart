import 'dart:convert';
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
  test('copies VISN views verbatim from the registry revision', () async {
    // The bridge's VISN revision predates these views. These fixtures are from
    // the separate registry revision; their object ids are from its Git tree.
    const blobs = {
      'views/lanes.isn': '2dde759eaf963848581115973eaab367fb6b027b',
      'views/orbit.isn': '52f503786b5a1470e8f806ca300288fba57985db',
    };
    final checkout = Platform.environment['VISN_CHECKOUT'];
    for (final base in visnBuiltIns) {
      final file = File('test/fixtures/visn/$visnRevision/${base.path}');
      final source = file.readAsStringSync().replaceAll('\r\n', '\n');
      final blob = await Process.start('git', ['hash-object', '--stdin']);
      blob.stdin.add(utf8.encode(source));
      await blob.stdin.close();
      final hash = await utf8.decoder.bind(blob.stdout).join();
      final errors = await utf8.decoder.bind(blob.stderr).join();
      expect(await blob.exitCode, 0, reason: errors);
      expect(hash.trim(), blobs[base.path], reason: base.path);
      expect(base.source, source, reason: base.path);
      if (checkout != null && checkout.isNotEmpty) {
        final pinned = Process.runSync(
          'git',
          ['-C', checkout, 'show', '$visnRevision:${base.path}'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(pinned.exitCode, 0, reason: pinned.stderr.toString());
        expect(
          (pinned.stdout as String).replaceAll('\r\n', '\n'),
          source,
          reason: '$visnRevision:${base.path}',
        );
      }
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
