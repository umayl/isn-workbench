import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/study.dart';

import 'support.dart';

const _ball =
    'height() {\n    [0ₜ ⇒ 5ₜ] : 10 - t,\n}\n\n'
    'r: 10\nπ: 3.141592653589793\nturn: 2·π/5\n';

const _dropView = (
  id: 'drop',
  label: 'View: Drop',
  source: 'drop() {\n    [⇒] : { mark: dot, x: t, y: height(t) },\n}\n',
  query: 'drop',
  origin: null,
  spread: null,
  acceptedBindings: null,
);

ModelRevision _model(
  String source, {
  int id = 1,
  Map<String, String> inputs = const {},
}) => (study: 's', id: id, source: source, inputs: inputs, imports: const []);

AxisCoordinate _at(String key) =>
    (key: key, display: key, number: double.tryParse(key));

ReadRequest _request(
  int ticket,
  ModelRevision model, {
  ViewState view = _dropView,
  String at = '2',
}) =>
    (ticket: ticket, context: (model: model, view: view, coordinate: _at(at)));

/// The text a range covers, in the document it names.
String _text(SourceRange range, Map<String, String> documents) =>
    documents[range.document]!.substring(range.start, range.end);

void main() {
  late IsnStudyEngine engine;

  setUp(() async {
    engine = await IsnStudyEngine.open(module: nativeBridge());
  });
  tearDown(() => engine.close());

  test('reads every model stream, with the line that supplied it', () async {
    final model = _model(_ball);
    final frame = await engine.read(_request(1, model));
    final documents = {
      modelDocument(model): _ball,
      viewDocument('s', _dropView): _dropView.source,
    };

    expect(frame.readings.keys, ['height', 'r', 'π', 'turn']);
    final height = frame.readings['height']!;
    expect(height.kind, ReadingKind.value);
    expect(height.display, '8');
    expect(height.exact, isTrue);
    expect(_text(height.from!, documents), '[0ₜ ⇒ 5ₜ] : 10 - t');
    expect(_text(frame.readings['r']!.from!, documents), 'r: 10');
    expect(frame.diagnostics, isEmpty);

    final dot = frame.marks.single;
    expect(dot.id, 'drop');
    expect(dot.kind, MarkKind.dot);
    expect(dot.drawn, isTrue);
    expect(dot.positions, {'x': 2.0, 'y': 8.0});
    expect(dot.size, isNull);
    expect(dot.fill, isNull);
    expect(dot.provenance.dependencies, isNull);
    expect(_text(dot.provenance.mark!, documents), 'mark: dot');
    expect(dot.provenance.channels.keys, unorderedEquals(['x', 'y']));
    expect(_text(dot.provenance.channels['y']!, documents), 'y: height(t)');
  });

  test('a gap is a reading, and an absent position stays absent', () async {
    final frame = await engine.read(_request(1, _model(_ball), at: '7'));
    final height = frame.readings['height']!;
    expect(height.kind, ReadingKind.gap);
    expect(height.display, 'no value');
    expect(height.from, isNull);
    final dot = frame.marks.single;
    expect(dot.drawn, isFalse);
    expect(dot.positions, {'x': 7.0});
    expect(dot.provenance.channels.keys, ['x']);
  });

  test('free names stay unbound and symbolic', () async {
    const source = 'level() {\n    [0ₜ ⇒] : 2·a + 1,\n}\n';
    const view = (
      id: 'orbit',
      label: 'View: Orbit',
      source:
          'orbit() {\n    [⇒] : { mark: dot, x: radius·cos(turn·t), '
          'y: level(t) },\n}\n',
      query: 'orbit',
      origin: null,
      spread: null,
      acceptedBindings: null,
    );
    final frame = await engine.read(
      _request(1, _model(source), view: view, at: '4'),
    );
    final level = frame.readings['level']!;
    expect(level.kind, ReadingKind.value);
    expect(level.display, '2·a + 1');
    expect(level.exact, isNull);
    expect(frame.readings.keys, ['level']);

    final dot = frame.marks.single;
    expect(dot.drawn, isFalse);
    expect(dot.positions, isEmpty);
    expect(
      frame.diagnostics.map((d) => d.code),
      everyElement(isIn(['unbound', 'not-a-number'])),
    );
    expect(frame.diagnostics, isNotEmpty);
    for (final diagnostic in frame.diagnostics) {
      if (diagnostic.range case final range?) {
        expect(range.document, viewDocument('s', view));
      }
    }
  });

  test(
    'inputs and accepted bindings are read from their own documents',
    () async {
      const source = 'height() {\n    [0ₜ ⇒ 5ₜ] : 10 - t,\n}\n';
      const offer = (
        id: 'offer-1',
        revision: 1,
        view: 'orbit',
        bindings: [
          (
            name: 'turn',
            expression: '2·3.14/5',
            rationale: 'one revolution over the extent',
            evidence: <SourceRange>[],
          ),
        ],
      );
      const view = (
        id: 'orbit',
        label: 'View: Orbit',
        source: 'orbit() {\n    [⇒] : { mark: dot, x: (r + height(t))·cos(turn·t) },\n}\n',
        query: 'orbit',
        origin: null,
        spread: null,
        acceptedBindings: offer,
      );
      final model = _model(source, inputs: {'r': '10'});
      final frame = await engine.read(_request(1, model, view: view, at: '0'));
      expect(frame.readings.keys, ['height', 'r']);
      expect(frame.readings['r']!.from, (
        document: inputDocument(model, 'r'),
        start: 0,
        end: 'r: 10'.length,
      ));
      final dot = frame.marks.single;
      expect(dot.drawn, isTrue);
      expect(dot.positions, {'x': 20.0});
      expect(dot.provenance.channels['x']!.document, viewDocument('s', view));
      expect(frame.diagnostics, isEmpty);
    },
  );

  test('a newer read supersedes an older one', () async {
    final model = _model(_ball);
    final older = engine.read(_request(1, model, at: '1'));
    final newer = engine.read(_request(2, model, at: '3'));
    await expectLater(older, throwsA(isA<StudySuperseded>()));
    final frame = await newer;
    expect(frame.request.ticket, 2);
    expect(frame.readings['height']!.display, '7');
  });

  test('checking a draft does not cancel a read', () async {
    final model = _model(_ball);
    final read = engine.read(_request(1, model));
    final check = engine.validate(model, (
      base: 1,
      generation: 3,
      source: _ball.replaceFirst('10 - t', '12 - t'),
      diagnostics: const [],
    ));
    expect((await read).readings['height']!.display, '8');
    expect((await check).diagnostics, isEmpty);
  });

  test('a broken draft is diagnosed at its exact span in the draft', () async {
    final model = _model(_ball);
    final draft = _ball.replaceFirst('10 - t', '10 - ');
    final check = await engine.validate(model, (
      base: 1,
      generation: 5,
      source: draft,
      diagnostics: const [],
    ));
    expect(check.generation, 5);
    final error = check.diagnostics.firstWhere(
      (d) => d.severity == DiagnosticSeverity.error,
    );
    expect(error.range!.document, draftDocument('s', 5));
    expect(error.range!.start, greaterThanOrEqualTo(draft.indexOf('10 - ')));
    expect(error.range!.end, lessThanOrEqualTo(draft.indexOf(',\n}') + 1));
    // What changed, in the displayed revision's document.
    final changed = check.affected!.single;
    expect(changed.document, modelDocument(model));
    expect(_ball.substring(changed.start, changed.end), 't');
  });

  test('a newer check supersedes an older one', () async {
    final model = _model(_ball);
    final older = engine.validate(model, (
      base: 1,
      generation: 1,
      source: _ball,
      diagnostics: const [],
    ));
    final newer = engine.validate(model, (
      base: 1,
      generation: 2,
      source: _ball,
      diagnostics: const [],
    ));
    await expectLater(older, throwsA(isA<StudySuperseded>()));
    final check = await newer;
    expect(check.generation, 2);
    expect(check.affected, isEmpty);
  });

  test('a clean draft is read as it is checked, so publishing it reads nothing new', () async {
    final model = _model(_ball);
    await engine.read(_request(1, model));
    final draft = _ball.replaceFirst('10 - t', '12 - t');
    await engine.validate(model, (
      base: 1,
      generation: 2,
      source: draft,
      diagnostics: const [],
    ));
    await engine.speculation;
    final sent = engine.requests;
    final frame = await engine.read(_request(2, _model(draft, id: 2)));
    expect(engine.requests, sent);
    expect(frame.readings['height']!.display, '10');
    expect(frame.marks.single.positions, {'x': 2.0, 'y': 10.0});
    expect(frame.diagnostics, isEmpty);
  });

  test('a broken draft is not read ahead', () async {
    final model = _model(_ball);
    await engine.read(_request(1, model));
    final sent = engine.requests;
    await engine.validate(model, (
      base: 1,
      generation: 2,
      source: _ball.replaceFirst('10 - t', '10 - '),
      diagnostics: const [],
    ));
    await engine.speculation;
    expect(engine.requests, sent + 1);
  });

  test(
    'an imported library is layered under the model, not defined twice',
    () async {
      const library = (
        source: PinnedRepositoryFile('isn', 'lib', 'falls.isn', 'abc123'),
        destination: ImportDestination.library,
        content: 'height() {\n    [0ₜ ⇒ 10ₜ] : 1,\n}\n',
      );
      final model = (
        study: 's',
        id: 1,
        source: _ball,
        inputs: const <String, String>{},
        imports: const [library],
      );
      final documents = {
        modelDocument(model): _ball,
        importDocument(library): library.content,
      };

      final early = await engine.read(_request(1, model));
      expect(early.readings['height']!.display, '8');
      expect(
        _text(early.readings['height']!.from!, documents),
        '[0ₜ ⇒ 5ₜ] : 10 - t',
      );
      final late = await engine.read(_request(2, model, at: '7'));
      expect(late.readings['height']!.display, '1');
      expect(late.readings['height']!.from!.document, importDocument(library));
      expect(late.marks.single.positions, {'x': 7.0, 'y': 1.0});

      final check = await engine.validate(model, (
        base: 1,
        generation: 2,
        source: _ball,
        diagnostics: const [],
      ));
      expect(check.diagnostics.map((d) => d.code), ['layer-overridden']);
      expect(check.diagnostics.single.range!.document, importDocument(library));
    },
  );

  test('the budget ends a read as unfinished, not as a value', () async {
    engine.budget = 100;
    const source = 'count() {\n    [0ₜ ⇒] : count(t - 1ₜ) + 1,\n}\n';
    final frame = await engine.read(_request(1, _model(source), at: '100000'));
    expect(frame.readings['count']!.kind, ReadingKind.unfinished);
    expect(frame.readings['count']!.display, startsWith('unfinished'));
  });
}
