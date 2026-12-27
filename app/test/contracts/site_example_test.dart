import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/history/history.dart';
import 'package:isn_workbench/shell/tool_ports.dart';
import 'package:isn_workbench/shell/site_example.dart';
import 'package:isn_workbench/shell/workbench_screen.dart';
import 'package:isn_workbench/views/registry.dart';

import '../study/support.dart';

const _sha = '0123456789abcdef0123456789abcdef01234567';

Uri _address([Map<String, String> overrides = const {}]) =>
    Uri.https('isn-lang.org', '/workbench/', {
      'snapshot': '/examples/snapshots/$_sha/fall.json',
      't': '17/7',
      'view': 'orbit',
      'return': '/examples/?mode=all&t=2#fall',
      ...overrides,
    });

void main() {
  test('site history replays the complete selected expression', () async {
    final link = ExampleLink.fromUri(_address({'t': '7/3'}))!;
    final study = SiteStudy.decode(
      link,
      jsonEncode({
        'version': 1,
        'revision': _sha,
        'path': 'fall.isn',
        'title': 'Falling example',
        'source': 'drop(startₜ, position) { [startₜ ⇒] : position + start, }\n',
        'readingQuery': 'drop(1ₜ, {coordinate})',
        'views': [
          {
            'id': 'orbit',
            'label': 'View: Orbit',
            'source': '',
            'query': 'draw',
          },
        ],
      }),
    );
    final context = study.initial;
    final altered = (
      study: context.model.study,
      id: 2,
      source: context.model.source.replaceFirst(
        'position + start',
        'position + start + 1',
      ),
      inputs: context.model.inputs,
      imports: context.model.imports,
    );
    TrailNode node(String id, String? parent, TrailContext context) => (
      id: id,
      parent: parent,
      kind: parent == null ? TrailKind.initial : TrailKind.modelEdit,
      context: context,
      reverts: null,
      label: id,
      touched: const <SourceRange>[],
    );
    final trail = (
      cursor: '2',
      nodes: {
        '1': node('1', null, context),
        '2': node('2', '1', (
          model: altered,
          view: context.view,
          coordinate: context.coordinate,
        )),
      },
    );
    final query = historyQueryForReading(
      study.readingQuery,
      context,
      siteReadingQuery: study.readingQuery,
    );
    final replay = await HistoryReplay.open(module: nativeBridge());
    addTearDown(replay.close);
    final readings = await replay.readAll(HistoryReplay.steps(trail), query);
    expect(readings.map((reading) => reading.value?.key), ['10/3', '13/3']);
  });

  test(
    'an exact linked reading restores the example URL and authored inputs',
    () {
      final link = ExampleLink.fromUri(
        _address({
          'bindings': jsonEncode({'r': '10', 'π': '3.14159'}),
        }),
      )!;
      expect(link.coordinate, '17/7');
      expect(link.returnUrl.path, '/examples/');
      expect(link.returnUrl.fragment, 'fall');
      expect(link.returnUrl.queryParameters, {'mode': 'all', 't': '17/7'});

      const source = 'drop(position) { [0ₜ ⇒ 3ₜ] : 3 - position, }\n\n';
      final snapshot = jsonEncode({
        'version': 1,
        'revision': _sha,
        'path': 'fall.isn',
        'title': 'Falling example',
        'source': source,
        'readingQuery': 'drop({coordinate})',
        'views': [
          {
            'id': 'orbit',
            'label': 'View: ◠ Orbit',
            'source': '',
            'query': 'draw',
          },
        ],
      });
      final study = SiteStudy.decode(link, snapshot);
      expect(study.initial.model.source, source);
      expect(study.initial.coordinate.key, '17/7');
      expect(study.initial.model.inputs, {'r': '10', 'π': '3.14159'});
      expect(study.initial.view.query, 'draw');
      expect(study.readingQuery, 'drop({coordinate})');
      expect(
        () => SiteStudy.decode(link, snapshot.replaceFirst(_sha, 'wrong')),
        throwsFormatException,
      );
    },
  );

  test('site study identity preserves exact coordinates across reloads', () {
    final snapshot = jsonEncode({
      'version': 1,
      'revision': _sha,
      'path': 'fall.isn',
      'title': 'Falling example',
      'source': 'drop: 1\n',
      'readingQuery': 'drop',
      'views': [
        {'id': 'orbit', 'label': 'View: Orbit', 'source': '', 'query': 'draw'},
      ],
    });

    SiteStudy open(String key) =>
        SiteStudy.decode(ExampleLink.fromUri(_address({'t': key}))!, snapshot);
    final first = open('9007199254740992');
    final again = open('9007199254740992');
    final other = open('9007199254740993');
    expect(first.initial.coordinate.number, other.initial.coordinate.number);
    expect(first.initial.model.study, again.initial.model.study);
    expect(first.initial.model.study, isNot(other.initial.model.study));
  });

  test('site reading expression drives both generated looks', () async {
    final link = ExampleLink.fromUri(_address({'t': '7/3'}))!;
    final snapshot = jsonEncode({
      'version': 1,
      'revision': _sha,
      'path': 'fall.isn',
      'title': 'Falling example',
      'source': 'drop(startₜ, position) { [startₜ ⇒] : position + start, }\n',
      'readingQuery': 'drop(1ₜ, {coordinate})',
      'views': [
        {'id': 'orbit', 'label': 'View: Orbit', 'source': '', 'query': 'draw'},
      ],
    });

    final study = SiteStudy.decode(link, snapshot);
    final engine = await ShellBridgeEngine.open(
      nativeBridge(),
      readingQuery: study.readingQuery,
    );
    addTearDown(engine.close);
    final views = availableViews(
      model: study.initial.model,
      stream: study.readingQuery,
      readingQuery: study.readingQuery,
      authored: study.views,
      current: study.initial.view,
    );
    for (final view in views.take(2)) {
      final frame = await engine.read((
        ticket: 1,
        context: (
          model: study.initial.model,
          view: view,
          coordinate: study.initial.coordinate,
        ),
      ));
      expect(frame.readings[study.readingQuery]!.key, '10/3');
      expect(frame.marks.single.drawn, isTrue, reason: view.id);
      final point = frame.marks.single.positions;
      if (view.id.startsWith('lanes:')) {
        expect(point['x'], closeTo(7 / 3, 1e-12));
        expect(point['y'], closeTo(10 / 3, 1e-12));
      } else {
        final angle = math.pi / 4 * 7 / 3;
        expect(point['x'], closeTo((12 + 10 / 3) * math.cos(angle), 1e-10));
        expect(point['y'], closeTo((12 + 10 / 3) * math.sin(angle), 1e-10));
      }
      expect(frame.diagnostics, isEmpty, reason: view.id);
    }
  });

  test(
    'site looks preserve fixed inputs, names, and shifted-anchor gaps',
    () async {
      for (final (expression, expected) in [
        ('drop(1ₜ, 7/2)', '9/2'),
        ('drop(1ₜ, workbench_position)', '6'),
      ]) {
        final link = ExampleLink.fromUri(_address({'t': '7/3'}))!;
        final study = SiteStudy.decode(
          link,
          jsonEncode({
            'version': 1,
            'revision': _sha,
            'path': 'fall.isn',
            'title': 'Falling example',
            'source':
                'workbench_position: 5\n'
                'drop(startₜ, position) { [startₜ ⇒] : position + start, }\n',
            'readingQuery': expression,
            'views': [
              {
                'id': 'orbit',
                'label': 'View: Orbit',
                'source': '',
                'query': 'draw',
              },
            ],
          }),
        );
        final engine = await ShellBridgeEngine.open(
          nativeBridge(),
          readingQuery: study.readingQuery,
        );
        addTearDown(engine.close);
        final views = availableViews(
          model: study.initial.model,
          stream: study.readingQuery,
          readingQuery: study.readingQuery,
        );
        for (final view in views.take(2)) {
          Future<ReadFrame> read(String key) => engine.read((
            ticket: 1,
            context: (
              model: study.initial.model,
              view: view,
              coordinate: (
                key: key,
                display: key,
                number: double.tryParse(key),
              ),
            ),
          ));
          final atRational = await read('7/3');
          expect(atRational.readings[expression]!.key, expected);
          expect(atRational.marks.single.drawn, isTrue, reason: view.id);
          final point = atRational.marks.single.positions;
          final value = expected == '9/2' ? 4.5 : 6.0;
          if (view.id.startsWith('lanes:')) {
            expect(point['x'], closeTo(7 / 3, 1e-12));
            expect(point['y'], value);
          } else {
            expect(
              math.sqrt(point['x']! * point['x']! + point['y']! * point['y']!),
              closeTo(12 + value, 1e-10),
            );
          }
          expect(atRational.diagnostics, isEmpty, reason: view.id);
          final boundary = await read('1');
          expect(boundary.readings[expression]!.key, expected);
          expect(boundary.marks.single.drawn, isTrue, reason: view.id);
          final gap = await read('1/2');
          expect(gap.readings[expression]!.kind, ReadingKind.gap);
          expect(gap.marks.single.drawn, isFalse, reason: view.id);
        }
      }
    },
  );

  test('generated look defaults do not bind free names in a reading', () async {
    for (final (name, base) in [
      ('gap', visnBuiltIns.first),
      ('r', visnBuiltIns.last),
    ]) {
      final expression = 'drop($name)';
      final model = (
        study: 'free',
        id: 1,
        source: 'drop(position) { [⇒] : position, }\n',
        inputs: const <String, String>{},
        imports: const <ImportArtifact>[],
      );
      final engine = await ShellBridgeEngine.open(
        nativeBridge(),
        readingQuery: expression,
      );
      addTearDown(engine.close);
      final view = look(base, model, expression, readingQuery: expression);
      final frame = await engine.read((
        ticket: 1,
        context: (
          model: model,
          view: view,
          coordinate: (key: '2', display: '2', number: 2.0),
        ),
      ));
      expect(frame.readings[expression]!.display, name);
      expect(frame.marks.single.drawn, isFalse, reason: name);
      expect(
        frame.diagnostics.map((diagnostic) => diagnostic.code),
        contains('unbound'),
      );
    }
  });

  test('site expression adapters also draw input-free readings', () async {
    const model = (
      study: 'constant',
      id: 1,
      source: 'signal() { [⇒] : 7/2, }\n',
      inputs: <String, String>{},
      imports: <ImportArtifact>[],
    );
    final engine = await ShellBridgeEngine.open(
      nativeBridge(),
      readingQuery: 'signal',
    );
    addTearDown(engine.close);
    final views = availableViews(
      model: model,
      stream: 'signal',
      readingQuery: 'signal',
    );
    for (final view in views.take(2)) {
      final frame = await engine.read((
        ticket: 1,
        context: (
          model: model,
          view: view,
          coordinate: (key: '2', display: '2', number: 2.0),
        ),
      ));
      expect(frame.readings['signal']!.key, '7/2');
      expect(frame.marks.single.drawn, isTrue, reason: view.id);
      expect(frame.diagnostics, isEmpty, reason: view.id);
    }
  });

  test('cross-origin and unpinned links cannot open a study', () {
    expect(
      ExampleLink.fromUri(Uri.https('isn-lang.org', '/workbench/')),
      isNull,
    );
    for (final override in [
      {'return': '//elsewhere.test/#fall'},
      {'snapshot': '/examples/snapshots/main/fall.json'},
      {'return': '/workbench/#fall'},
    ]) {
      expect(
        () => ExampleLink.fromUri(_address(override)),
        throwsFormatException,
      );
    }
  });
}
