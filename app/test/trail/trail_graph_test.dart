import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/trail/trail_codec.dart';
import 'package:isn_workbench/trail/trail_graph.dart';
import 'package:isn_workbench/trail/trail_impact.dart';

import 'fakes.dart';
import 'trail_store_test.dart' show node, study;

TrailGraph graphOf(String cursor, List<TrailNode> nodes) =>
    (cursor: cursor, nodes: {for (final n in nodes) n.id: n});

void main() {
  group('Undo target (§77)', () {
    test('skips observations and reverting nodes, and what they reverted', () {
      final g = graphOf('6', [
        node('1', null, TrailKind.initial, 1),
        node('2', '1', TrailKind.modelEdit, 2),
        node('3', '2', TrailKind.modelEdit, 3),
        node('4', '3', TrailKind.observation, 3),
        node('5', '4', TrailKind.revertingEdit, 4, reverts: '3'),
        node('6', '5', TrailKind.observation, 4),
      ]);
      expect(g.undoTarget!.id, '2');
    });

    test('looks only at the cursor ancestry, not the newest node', () {
      final g = graphOf('2', [
        node('1', null, TrailKind.initial, 1),
        node('2', '1', TrailKind.modelEdit, 2),
        node('3', '2', TrailKind.modelEdit, 3),
      ]);
      expect(g.undoTarget!.id, '2');
      expect(graphOf('1', g.nodes.values.toList()).undoTarget, isNull);
    });

    test('a revert on another branch does not count', () {
      final g = graphOf('5', [
        node('1', null, TrailKind.initial, 1),
        node('2', '1', TrailKind.modelEdit, 2),
        node('3', '2', TrailKind.modelEdit, 3),
        node('4', '3', TrailKind.revertingEdit, 4, reverts: '3'),
        node('5', '3', TrailKind.observation, 3),
      ]);
      expect(g.undoTarget!.id, '3');
    });
  });

  test('the line follows the cursor, then the newest or preferred branch', () {
    final g = graphOf('2', [
      node('1', null, TrailKind.initial, 1),
      node('2', '1', TrailKind.modelEdit, 2),
      node('3', '2', TrailKind.modelEdit, 3),
      node('4', '2', TrailKind.modelEdit, 4),
      node('5', '3', TrailKind.observation, 3),
    ]);
    expect(g.line('2').map((n) => n.id), ['1', '2', '4']);
    expect(g.line('2', prefer: {'2': '3'}).map((n) => n.id), [
      '1',
      '2',
      '3',
      '5',
    ]);
    expect(g.descendantCount('2'), 3);
    expect(g.ordinal('4'), 4);
  });

  test('§79 example root is an initial node named for the pinned example', () {
    final root = openedExampleRoot(
      example: 'falling-ball',
      revision: '7b0df5f',
      context: initialContext(study),
    );
    expect(root.label, 'Opened falling-ball @ 7b0df5f');
    expect(root.kind, TrailKind.initial);
    expect(root.parent, isNull);
  });

  test('§79 a site link names one study, so a reload resumes its trail', () {
    StudyId id(
      Map<String, String> inputs, {
      String view = 'orbit',
      String coordinateKey = '1/3',
    }) => siteStudyId(
      revision: '7b0df5f',
      path: 'a/b.isn',
      view: view,
      inputs: inputs,
      coordinateKey: coordinateKey,
    );
    expect(id({'g': '9.8', 'h': '1'}), id({'h': '1', 'g': '9.8'}));
    expect(id({'g': '9.8'}), isNot(id({'g': '9.81'})));
    expect(id({'a': '1&b=2'}), isNot(id({'a': '1', 'b': '2'})));
    expect(id(const {}), isNot(id(const {}, view: 'height')));
    final first = id(const {}, coordinateKey: '9007199254740992');
    final second = id(const {}, coordinateKey: '9007199254740993');
    expect(first, id(const {}, coordinateKey: '9007199254740992'));
    expect(first, isNot(second));
    expect(
      id(const {}, coordinateKey: '1/3'),
      isNot(id(const {}, coordinateKey: '1:3')),
    );
  });

  test('§79 a restored trail resumes only from the same baseline', () {
    final root = openedExampleRoot(
      example: 'falling-ball',
      revision: '7b0df5f',
      context: initialContext(study, height: 12),
    );
    final restored = decodeTrail(
      study,
      encodeTrail(
        study,
        graphOf('2', [root, node('2', '1', TrailKind.modelEdit, 2)]),
      ),
    );
    expect(sameBaseline(restored, initialContext(study, height: 12)), isTrue);
    expect(sameBaseline(restored, initialContext(study, height: 14)), isFalse);
  });

  test('baseline compares exact root coordinate keys, not projections', () {
    const first = (
      key: '9007199254740992',
      display: '9007199254740992',
      number: 9007199254740992.0,
    );
    const second = (
      key: '9007199254740993',
      display: '9007199254740993',
      number: 9007199254740992.0,
    );
    final initial = initialContext(study);
    final root = openedExampleRoot(
      example: 'synthetic',
      revision: 'abc',
      context: (model: initial.model, view: initial.view, coordinate: first),
    );
    final graph = graphOf(root.id, [root]);

    expect(first.number, second.number);
    expect(
      sameBaseline(graph, (
        model: initial.model,
        view: initial.view,
        coordinate: (key: first.key, display: 'rounded', number: null),
      )),
      isTrue,
    );
    expect(
      sameBaseline(graph, (
        model: initial.model,
        view: initial.view,
        coordinate: second,
      )),
      isFalse,
    );
  });

  test('baseline includes the view query, spread and explicit bindings', () {
    final baseline = initialContext(study);
    final root = openedExampleRoot(
      example: 'synthetic',
      revision: 'abc',
      context: baseline,
    );
    final graph = graphOf(root.id, [root]);

    TrailContext withView({
      required String query,
      Map<String, String>? spread,
      OrbitOffer? acceptedBindings,
    }) => (
      model: baseline.model,
      view: (
        id: baseline.view.id,
        label: baseline.view.label,
        source: baseline.view.source,
        query: query,
        origin: baseline.view.origin,
        spread: spread,
        acceptedBindings: acceptedBindings,
      ),
      coordinate: baseline.coordinate,
    );

    expect(sameBaseline(graph, withView(query: baseline.view.query)), isTrue);
    expect(sameBaseline(graph, withView(query: 'lanes(1/3)')), isFalse);
    expect(
      sameBaseline(
        graph,
        withView(query: baseline.view.query, spread: {'stream': 'f'}),
      ),
      isFalse,
    );
    expect(
      sameBaseline(
        graph,
        withView(
          query: baseline.view.query,
          acceptedBindings: (
            id: 'offer',
            revision: 1,
            view: 'lanes',
            bindings: [
              (
                name: 'position',
                expression: '1/3',
                rationale: 'the coordinate',
                evidence: <SourceRange>[],
              ),
            ],
          ),
        ),
      ),
      isFalse,
    );
  });

  test('baseline compares binding expressions even when offer ids match', () {
    final initial = initialContext(study);
    TrailContext withBinding(String expression) => (
      model: initial.model,
      coordinate: initial.coordinate,
      view: (
        id: initial.view.id,
        label: initial.view.label,
        source: initial.view.source,
        query: initial.view.query,
        origin: initial.view.origin,
        spread: initial.view.spread,
        acceptedBindings: (
          id: 'offer',
          revision: 1,
          view: initial.view.id,
          bindings: [
            (
              name: 'position',
              expression: expression,
              rationale: 'the coordinate',
              evidence: [(document: 'model', start: 0, end: 1)],
            ),
          ],
        ),
      ),
    );
    final baseline = withBinding('1/3');
    final root = openedExampleRoot(
      example: 'synthetic',
      revision: 'abc',
      context: baseline,
    );
    final graph = graphOf(root.id, [root]);
    expect(sameBaseline(graph, withBinding('1/3')), isTrue);
    expect(sameBaseline(graph, withBinding('2/3')), isFalse);
  });

  test('baseline preserves import and view origins', () {
    final initial = initialContext(study);
    ImportArtifact artifact(String path) => (
      source: PinnedRepositoryFile('owner', 'repo', path, 'abc'),
      destination: ImportDestination.library,
      content: 'value: 1\n',
    );
    TrailContext withOrigins(String modelPath, String viewPath) => (
      coordinate: initial.coordinate,
      model: (
        study: initial.model.study,
        id: initial.model.id,
        source: initial.model.source,
        inputs: initial.model.inputs,
        imports: [artifact(modelPath)],
      ),
      view: (
        id: initial.view.id,
        label: initial.view.label,
        source: initial.view.source,
        query: initial.view.query,
        origin: artifact(viewPath),
        spread: initial.view.spread,
        acceptedBindings: initial.view.acceptedBindings,
      ),
    );
    final root = openedExampleRoot(
      example: 'synthetic',
      revision: 'abc',
      context: withOrigins('model.isn', 'view.isn'),
    );
    final graph = graphOf(root.id, [root]);
    expect(sameBaseline(graph, withOrigins('model.isn', 'view.isn')), isTrue);
    expect(sameBaseline(graph, withOrigins('other.isn', 'view.isn')), isFalse);
    expect(sameBaseline(graph, withOrigins('model.isn', 'other.isn')), isFalse);
  });

  group('impact before committing', () {
    test('changed span is exact and half-open in UTF-16', () {
      expect(changedSpan('d', 'a 10 - position', 'a 12 - position'), (
        document: 'd',
        start: 3,
        end: 4,
      ));
      expect(changedSpan('d', 'ab', 'axb'), (document: 'd', start: 1, end: 1));
      expect(changedSpan('d', 'same', 'same'), isNull);
      expect(changedSpan('d', '[0ₜ ⇒ 5ₜ] : 1', '[0ₜ ⇒ 5ₜ] : 2')!.start, 12);
    });

    test(
      'a return names the reading and marks its provenance reaches',
      () async {
        final engine = FakeStudyEngine();
        final from = initialContext(study, height: 14);
        final frame = await engine.read((ticket: 1, context: from));
        final g = graphOf('2', [
          (
            id: '1',
            parent: null,
            kind: TrailKind.initial,
            context: initialContext(study, height: 12),
            reverts: null,
            label: 'Opened',
            touched: const [],
          ),
          (
            id: '2',
            parent: '1',
            kind: TrailKind.modelEdit,
            context: from,
            reverts: null,
            label: 'Edited source',
            touched: const [],
          ),
        ]);
        final impact = returnImpact(g, '1', displayed: from, frame: frame);
        expect(impact.readings, {'height': Certainty.known});
        expect(impact.marks, {'0': Certainty.known});
        expect(impact.coordinate, isNull);
        expect(impact.laterSteps, 1);
        expect(
          impact.describe(),
          'Height changes · 1 mark redrawn · source differs',
        );
      },
    );

    test('unknown dependencies are said to be unknown, not assumed', () {
      const range = (document: 'store:1', start: 0, end: 1);
      final from = initialContext(study);
      final frame = (
        request: (ticket: 1, context: from),
        marks: [
          (
            id: 'm',
            kind: MarkKind.dot,
            drawn: true,
            positions: const <String, double>{},
            size: null,
            fill: null,
            text: null,
            provenance: (
              mark: range,
              channels: const <String, SourceRange>{},
              dependencies: null,
            ),
          ),
        ],
        readings: {
          'far': (
            kind: ReadingKind.value,
            display: '1',
            exact: true,
            key: null,
            from: range,
          ),
        },
        diagnostics: const <StudyDiagnostic>[],
      );
      final to = (
        model: (
          study: study,
          id: 2,
          source: from.model.source.replaceFirst('10', '11'),
          inputs: const <String, String>{},
          imports: const <ImportArtifact>[],
        ),
        view: lanes,
        coordinate: zero,
      );
      final impact = contextImpact(from, to, frame: frame);
      expect(impact.marks, {'m': Certainty.unknown});
      expect(impact.readings, {'far': Certainty.unknown});
      expect(impact.describe(), startsWith('Far may change'));
    });

    test('view and coordinate changes are named; readings stay when only the view moves', () {
      final from = initialContext(study);
      final orbit = (
        id: 'orbit',
        label: 'View: ◠ Orbit',
        source: 'orbit',
        query: 'orbit(height, {coordinate})',
        origin: null,
        spread: null,
        acceptedBindings: null,
      );
      final viewOnly = contextImpact(from, (
        model: from.model,
        view: orbit,
        coordinate: zero,
      ));
      expect(
        viewOnly.describe(),
        'Readings unchanged · drawn with View: ◠ Orbit instead of View: Lanes',
      );
      final moved = contextImpact(from, (
        model: from.model,
        view: lanes,
        coordinate: two,
      ));
      expect(moved.describe(), 'Every reading moves from 0 to 2');
      expect(
        contextImpact(from, from).describe(),
        'Nothing shown would change',
      );
    });
  });
}
