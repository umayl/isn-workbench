import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/study.dart';
import 'package:isn_workbench/views/registry.dart';
import 'package:isn_workbench/views/view_editor.dart';

import '../study/support.dart';

const _model = (
  study: 'ball',
  id: 1,
  source: 'height(position) {\n    [0ₜ ⇒ 5ₜ] : 10 - position,\n}\n',
  inputs: <String, String>{},
  imports: <ImportArtifact>[],
);

void main() {
  test('copies VISN views verbatim from the registry revision', () async {
    const blobs = {
      'views/lanes.isn': 'dea5ab8063b50d54ffe3f96bc0816d99e18a04ee',
      'views/orbit.isn': '12524cd33a7465609ad966c948a34e4737b91407',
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
    expect(lanes.query, 'lane(height, 0, {coordinate})');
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

  test('expression looks retain their query identity and adapted origin', () {
    final first = look(
      visnBuiltIns.first,
      _model,
      'height',
      readingQuery: 'height({coordinate})',
    );
    final second = look(
      visnBuiltIns.first,
      _model,
      'height',
      readingQuery: 'height(1)',
    );
    expect(first.id, isNot(second.id));
    expect(baseOf(first)?.id, 'lanes');
    expect(viewOrigin(first), 'Adapted from VISN views/lanes.isn @ 7885663');
    expect(
      viewOrigin(editedView(first, '${first.source}// changed\n')),
      'Written in this study',
    );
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
      engine = await IsnStudyEngine.open(
        module: nativeBridge(),
        queries: const {'height': 'height({coordinate})'},
      );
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
      final lanes = await read(
        look(visnBuiltIns.first, _model, 'height', positionInput: true),
      );
      final orbit = await read(
        look(visnBuiltIns.last, _model, 'height', positionInput: true),
      );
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

    test('an input-free stream is read without inventing an input', () async {
      const model = (
        study: 'constant',
        id: 1,
        source: 'signal() { [0ₜ ⇒ 5ₜ] : 7, }\n',
        inputs: <String, String>{},
        imports: <ImportArtifact>[],
      );
      final frame = await engine.read((
        ticket: 2,
        context: (
          model: model,
          view: look(visnBuiltIns.first, model, 'signal'),
          coordinate: (key: '2', display: '2', number: 2.0),
        ),
      ));
      expect(frame.readings['signal']!.key, '7');
      expect(frame.marks.single.positions, {'x': 2.0, 'y': 7.0});
      expect(frame.diagnostics, isEmpty);
    });

    test('Orbit honors imported radius and model layer precedence', () async {
      for (final destination in [
        ImportDestination.library,
        ImportDestination.data,
      ]) {
        for (final radius in [5, 7]) {
          final model = (
            study: 'imported',
            id: radius,
            source: '${_model.source}${radius == 7 ? 'r: 7\n' : ''}',
            inputs: const <String, String>{},
            imports: [
              (
                source: const LocalImportFile('radius.isn', 'radius'),
                destination: destination,
                content: 'r: 5\n',
              ),
            ],
          );
          for (final adapted in [false, true]) {
            final frame = await engine.read((
              ticket: radius,
              context: (
                model: model,
                view: look(
                  visnBuiltIns.last,
                  model,
                  'height',
                  positionInput: !adapted,
                  readingQuery: adapted ? 'height({coordinate})' : null,
                ),
                coordinate: (key: '0', display: '0', number: 0.0),
              ),
            ));
            expect(frame.marks.single.positions['x'], radius + 10);
          }
        }
      }
    });

    test('adapter leaves names referenced by model inputs unbound', () async {
      for (final (base, freeNames) in [
        (
          visnBuiltIns.first,
          [
            'workbench_lanes',
            'workbench_position',
            'workbench_row',
            'workbench_gap',
          ],
        ),
        (
          visnBuiltIns.last,
          [
            'workbench_orbit',
            'workbench_position',
            'workbench_r',
            'workbench_turn',
          ],
        ),
      ]) {
        for (final name in freeNames) {
          final model = (
            study: 'free-input',
            id: 1,
            source: 'height(position) { [⇒] : scale, }\n',
            inputs: {'scale': name},
            imports: const <ImportArtifact>[],
          );
          final frame = await engine.read((
            ticket: 1,
            context: (
              model: model,
              view: look(
                base,
                model,
                'height',
                readingQuery: 'height({coordinate})',
              ),
              coordinate: (key: '2', display: '2', number: 2.0),
            ),
          ));
          expect(frame.readings['height']?.display, name);
        }
      }
    });

    test('view imports do not bind the model, while inputs do', () async {
      for (final radius in [null, 5]) {
        final model = (
          study: 'view-import',
          id: 1,
          source: _model.source,
          inputs: radius == null ? <String, String>{} : {'r': '$radius'},
          imports: const [
            (
              source: LocalImportFile('view.isn', 'view'),
              destination: ImportDestination.view,
              content: 'r: 100\n',
            ),
          ],
        );
        final frame = await engine.read((
          ticket: 1,
          context: (
            model: model,
            view: look(
              visnBuiltIns.last,
              model,
              'height',
              readingQuery: 'height({coordinate})',
            ),
            coordinate: (key: '0', display: '0', number: 0.0),
          ),
        ));
        expect(frame.marks.single.positions['x'], (radius ?? 12) + 10);
      }
    });
  });
}
