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
    StudyId id(Map<String, String> inputs, {String view = 'orbit'}) =>
        siteStudyId(
          revision: '7b0df5f',
          path: 'a/b.isn',
          view: view,
          inputs: inputs,
        );
    expect(id({'g': '9.8', 'h': '1'}), id({'h': '1', 'g': '9.8'}));
    expect(id({'g': '9.8'}), isNot(id({'g': '9.81'})));
    expect(id({'a': '1&b=2'}), isNot(id({'a': '1', 'b': '2'})));
    expect(id(const {}), isNot(id(const {}, view: 'height')));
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

  group('impact before committing', () {
    test('changed span is exact and half-open in UTF-16', () {
      expect(changedSpan('d', 'a 10 - t', 'a 12 - t'), (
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
        query: 'orbit(height)',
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
