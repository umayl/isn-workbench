import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/intake/intake_issue.dart';
import 'package:isn_workbench/shell/tool_ports.dart';
import 'package:isn_workbench/shell/workbench_controller.dart';
import 'package:isn_workbench/trail/share_import.dart';
import 'package:isn_workbench/trail/share_link.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/trail_codec.dart';
import 'package:isn_workbench/trail/trail_document.dart';
import 'package:isn_workbench/trail/trail_store.dart';

import '../intake/support.dart';
import '../study/support.dart';
import 'fakes.dart';

TrailNode _node(
  String id,
  String? parent,
  TrailKind kind,
  TrailContext context,
) => (
  id: id,
  parent: parent,
  kind: kind,
  context: context,
  reverts: null,
  label: 'Decision $id',
  touched: const [],
);

void main() {
  test(
    'valid ISN pins dependencies across branches and retains imported context',
    () async {
      final core = await openNativeCore();
      final respond = respondThrough(core);
      TrailContext context(int revision, String value) => (
        model: (
          study: 'study',
          id: revision,
          source: '// source comment\nv: -g + offset\n',
          inputs: const {'offset': '1/3'},
          imports: [
            (
              source: PinnedRepositoryFile('owner', 'repo', 'g.isn', '0' * 40),
              destination: ImportDestination.library,
              content: 'g: $value\n',
            ),
          ],
        ),
        view: lanes,
        coordinate: (key: '1/3', display: '⅓', number: 1 / 3),
      );
      final a = context(1, '10');
      final b = context(2, '12');
      final c = context(3, '10');
      final graph = (
        cursor: '3',
        nodes: <TrailId, TrailNode>{
          '1': _node('1', null, TrailKind.initial, a),
          '2': _node('2', '1', TrailKind.modelEdit, b),
          '3': _node('3', '1', TrailKind.modelEdit, c),
        },
      );
      final shared = (
        scope: ShareScope.trail,
        study: 'study',
        graph: graph,
        active: c,
        readingQuery: 'v',
        alsoRead: const <String>[],
        queries: const <String, String>{},
      );
      final result = await writeTrailDocument(
        shared: shared,
        draftSource: 'v: broken +',
        respond: respond,
      );
      expect(result.excludesDraft, isTrue);
      expect(result.text, contains('trail()'));
      expect(result.text, contains('defs()'));
      expect(result.text, contains('g_1: 10'));
      expect(result.text, contains('g_2: 12'));
      expect(result.text, contains('v_1: -g_1 + offset_1'));
      expect(result.text, contains('v_2: -g_2 + offset_1'));
      final parsed = jsonDecode(
        await respond(
          jsonEncode({'source': result.text, 'query': 'v_2', 'at': '0'}),
        ),
      ) as Map<String, dynamic>;
      expect(parsed['diagnostics'], isEmpty);
      expect(parsed['display'], '-35/3');
      final restored = await readTrailDocument(result.text, respond);
      expect(encodeTrail('study', restored.graph), encodeTrail('study', graph));
      expect(restored.active.model.imports.single.content, 'g: 10\n');
      expect(restored.active.model.inputs, {'offset': '1/3'});
      expect(
        restored.active.model.source,
        '// source comment\nv: -g + offset\n',
      );
      expect(restored.graph.nodes['2']!.parent, '1');
      final edited = result.text.replaceFirst(
        'v_1: -g_1 + offset_1',
        'v_1: -g_1 + offset_1 + 1',
      );
      final changed = await readTrailDocument(edited, respond);
      expect(
        changed.graph.nodes['1']!.context.model.source,
        contains('-g + offset + 1'),
      );
      expect(
        changed.graph.nodes['2']!.context.model.source,
        isNot(contains('+ 1')),
      );
      expect(
        changed.graph.nodes['3']!.context.model.source,
        contains('-g + offset + 1'),
      );
      expect(changed.active.model.imports.single.content, 'g: 10\n');
      await expectLater(
        readTrailDocument(
          result.text.replaceFirst('g_1: 10', 'g_1: 11'),
          respond,
        ),
        throwsA(isA<TrailDocumentException>()),
      );
      await expectLater(
        readTrailDocument(
          result.text.replaceFirst('v_1: -g_1', 'v_1: -g_2'),
          respond,
        ),
        throwsA(isA<TrailDocumentException>()),
      );
      await expectLater(
        readTrailDocument(
          result.text.replaceFirst('g: g_1', 'g: g'),
          respond,
          onWarning: (_) {},
        ),
        throwsA(isA<TrailDocumentException>()),
      );
      await expectLater(
        readTrailDocument(result.text.replaceFirst('g_1: 10\n\n', ''), respond),
        throwsA(
          isA<TrailDocumentException>().having(
            (e) => e.line,
            'line',
            isNotNull,
          ),
        ),
      );
      final warnings = <TrailDocumentWarning>[];
      final withUnused = result.text.replaceFirst(
        '// Workbench metadata (version 1)',
        'unused_1: 42\n\n// Workbench metadata (version 1)',
      );
      final warned = await readTrailDocument(
        withUnused,
        respond,
        onWarning: warnings.add,
      );
      expect(warned.active.model.source, restored.active.model.source);
      expect(warnings, hasLength(1));
      expect(warnings.single.message, contains('unused_1'));
      expect(warnings.single.line, greaterThan(0));
      await expectLater(
        readTrailDocument(withUnused, respond),
        throwsA(isA<TrailDocumentException>()),
      );
      final link = createShareLink(
        base: Uri.parse('https://isn-lang.org/workbench/'),
        study: 'study',
        graph: restored.graph,
        active: restored.active,
        scope: ShareScope.trail,
        readingQuery: 'v',
      );
      final received = rehomeSharedTrail(readShareLink(link)!, 'received');
      final store = PersistentTrailStore(MemoryTrailStorage());
      await store.installNew(received.study, received.graph);
      final engine = await ShellBridgeEngine.open(
        nativeBridge(),
        readingQuery: 'v',
      );
      addTearDown(engine.close);
      final controller = await WorkbenchController.open(
        engine: engine,
        trail: store,
        initial: received.graph.nodes['1']!.context,
      );
      addTearDown(controller.close);
      await controller.dispatch(
        ScrubTo(received.active.coordinate, ScrubPhase.end),
      );
      expect(controller.state.frame!.request.context.coordinate.key, '1/3');
      expect(controller.state.frame!.readings['v']!.key, '-29/3');
      expect(controller.state.trail.nodes['2']!.parent, '1');
    },
  );

  test('edited stored definitions restore unsuffixed source', () async {
    final core = await openNativeCore();
    final respond = respondThrough(core);
    final context = initialContext('study');
    final shared = (
      scope: ShareScope.trail,
      study: 'study',
      graph: (
        cursor: '1',
        nodes: {'1': _node('1', null, TrailKind.initial, context)},
      ),
      active: context,
      readingQuery: 'height',
      alsoRead: const <String>[],
      queries: const <String, String>{},
    );
    final result = await writeTrailDocument(
      shared: shared,
      draftSource: context.model.source,
      respond: respond,
    );
    expect(result.excludesDraft, isFalse);
    final edited = result.text.replaceFirst('10 - position', '11 - position');
    final restored = await readTrailDocument(edited, respond);
    expect(restored.active.model.source, contains('11 - position'));
    expect(restored.active.model.source, isNot(contains('position_1')));
    expect(restored.graph.nodes['1']!.context.model, restored.active.model);
  });

  test(
    'recursive groups re-version together and avoid authored name collisions',
    () async {
      final core = await openNativeCore();
      final respond = respondThrough(core);
      TrailContext context(int revision, String value) => (
        model: (
          study: 'study',
          id: revision,
          source: 'a: b\nb: a + n\nn: $value\na_1: 7\n',
          inputs: const <String, String>{},
          imports: const <ImportArtifact>[],
        ),
        view: lanes,
        coordinate: zero,
      );
      final first = context(1, '1');
      final second = context(2, '2');
      final shared = (
        scope: ShareScope.trail,
        study: 'study',
        graph: (
          cursor: '2',
          nodes: {
            '1': _node('1', null, TrailKind.initial, first),
            '2': _node('2', '1', TrailKind.modelEdit, second),
          },
        ),
        active: second,
        readingQuery: 'n',
        alsoRead: const <String>[],
        queries: const <String, String>{},
      );
      final result = await writeTrailDocument(
        shared: shared,
        draftSource: second.model.source,
        respond: respond,
      );
      expect(result.text, contains('a_2: b_1'));
      expect(result.text, contains('b_1: a_2 + n_1'));
      expect(result.text, contains('a_3: b_2'));
      expect(result.text, contains('b_2: a_3 + n_2'));
      expect(result.text, contains('a_1_1: 7'));
      final reopened = await readTrailDocument(
        result.text.replaceAll('\n', '\r\n'),
        respond,
      );
      expect(
        encodeTrail('study', reopened.graph),
        encodeTrail('study', shared.graph),
      );
    },
  );

  test(
    'hand edits move unaffected provenance and reject overlapping ranges',
    () async {
      final core = await openNativeCore();
      final respond = respondThrough(core);
      final initial = initialContext('study');
      final model = initial.model;
      final context = (
        model: (
          study: model.study,
          id: model.id,
          source: 'x: 1\ny: 2\n',
          inputs: model.inputs,
          imports: model.imports,
        ),
        view: initial.view,
        coordinate: initial.coordinate,
      );
      SharedTrail trail(SourceRange range) {
        final node = _node('1', null, TrailKind.initial, context);
        return (
          scope: ShareScope.trail,
          study: 'study',
          graph: (
            cursor: '1',
            nodes: {
              '1': (
                id: node.id,
                parent: node.parent,
                kind: node.kind,
                context: node.context,
                reverts: node.reverts,
                label: node.label,
                touched: [range],
              ),
            },
          ),
          active: context,
          readingQuery: 'y',
          alsoRead: const <String>[],
          queries: const <String, String>{},
        );
      }

      final document = await writeTrailDocument(
        shared: trail((document: 'study:1', start: 5, end: 9)),
        draftSource: context.model.source,
        respond: respond,
      );
      final restored = await readTrailDocument(
        document.text.replaceFirst('x_1: 1', 'x_1: 1000'),
        respond,
      );
      expect(restored.graph.nodes['1']!.touched.single, (
        document: 'study:1',
        start: 8,
        end: 12,
      ));
      final overlapping = await writeTrailDocument(
        shared: trail((document: 'study:1', start: 0, end: 4)),
        draftSource: context.model.source,
        respond: respond,
      );
      await expectLater(
        readTrailDocument(
          overlapping.text.replaceFirst('x_1: 1', 'x_1: 1000'),
          respond,
        ),
        throwsA(isA<TrailDocumentException>()),
      );
    },
  );

  test(
    'directory can select a consistent recorded version at a step',
    () async {
      final core = await openNativeCore();
      final respond = respondThrough(core);
      TrailContext context(int revision, String value) {
        final initial = initialContext('study');
        return (
          model: (
            study: 'study',
            id: revision,
            source: '// keep comment\nx: $value\ny: x + 1\n',
            inputs: const <String, String>{},
            imports: const <ImportArtifact>[],
          ),
          view: initial.view,
          coordinate: initial.coordinate,
        );
      }

      final a = context(1, '1');
      final b = context(2, '2');
      final shared = (
        scope: ShareScope.trail,
        study: 'study',
        graph: (
          cursor: '2',
          nodes: {
            '1': _node('1', null, TrailKind.initial, a),
            '2': _node('2', '1', TrailKind.modelEdit, b),
          },
        ),
        active: b,
        readingQuery: 'y',
        alsoRead: const <String>[],
        queries: const <String, String>{},
      );
      final result = await writeTrailDocument(
        shared: shared,
        draftSource: b.model.source,
        respond: respond,
      );
      final edited = result.text.replaceFirst(
        '[0_t]: { x: x_1, y: y_1 }',
        '[0_t]: { x: x_2, y: y_2 }',
      );
      expect(edited, isNot(result.text));
      final warnings = <TrailDocumentWarning>[];
      final restored = await readTrailDocument(
        edited,
        respond,
        onWarning: warnings.add,
      );
      expect(warnings.map((w) => w.message).join(' '), contains('x_1'));
      expect(warnings.map((w) => w.message).join(' '), contains('y_1'));
      expect(
        restored.graph.nodes['1']!.context.model.source,
        '// keep comment\nx: 2\ny: x + 1\n',
      );
      expect(restored.graph.nodes['2']!.context.model.source, b.model.source);
      final inconsistent = result.text.replaceFirst(
        '[0_t]: { x: x_1, y: y_1 }',
        '[0_t]: { x: x_2, y: y_1 }',
      );
      await expectLater(
        readTrailDocument(inconsistent, respond),
        throwsA(isA<TrailDocumentException>()),
      );
      final missing = result.text.replaceFirst(
        '[0_t]: { x: x_1, y: y_1 }',
        '[0_t]: { x: x_99, y: y_1 }',
      );
      await expectLater(
        readTrailDocument(missing, respond),
        throwsA(
          isA<TrailDocumentException>().having(
            (e) => e.line,
            'line',
            isNotNull,
          ),
        ),
      );
    },
  );

  test('directory gaps warn for keys without a stored version', () async {
    final core = await openNativeCore();
    final respond = respondThrough(core);
    final base = initialContext('study');
    final context = (
      model: (
        study: 'study',
        id: 1,
        source: '// source\nx: 1\ny: 2\n',
        inputs: const <String, String>{},
        imports: const <ImportArtifact>[],
      ),
      view: base.view,
      coordinate: base.coordinate,
    );
    final shared = (
      scope: ShareScope.trail,
      study: 'study',
      graph: (
        cursor: '1',
        nodes: {'1': _node('1', null, TrailKind.initial, context)},
      ),
      active: context,
      readingQuery: 'y',
      alsoRead: const <String>[],
      queries: const <String, String>{},
    );
    final document = await writeTrailDocument(
      shared: shared,
      draftSource: context.model.source,
      respond: respond,
    );
    final edited = document.text.replaceFirst(
      '[0_t]: { x: x_1, y: y_1 }',
      '[0_t]: { x: x, y: y_1 }',
    );
    expect(edited, isNot(document.text));
    final warnings = <TrailDocumentWarning>[];
    final restored = await readTrailDocument(
      edited,
      respond,
      onWarning: warnings.add,
    );
    expect(restored.active.model.source, '// source\n\ny: 2\n');
    expect(
      warnings.map((w) => w.message).join(' '),
      contains('key x has no stored version'),
    );
    expect(warnings.every((w) => w.line > 0), isTrue);
    await expectLater(
      readTrailDocument(edited, respond),
      throwsA(isA<TrailDocumentException>()),
    );
  });

  test('the directory reflects reordering and deletion at each step', () async {
    final core = await openNativeCore();
    final respond = respondThrough(core);
    TrailContext context(int revision, String source) => (
      model: (
        study: 'study',
        id: revision,
        source: source,
        inputs: const <String, String>{},
        imports: const <ImportArtifact>[],
      ),
      view: lanes,
      coordinate: zero,
    );
    final first = context(1, 'x: 1\ny: 2\n');
    final second = context(2, 'y: 2\nx: 1\n');
    final third = context(3, 'y: 2\n');
    final shared = (
      scope: ShareScope.trail,
      study: 'study',
      graph: (
        cursor: '3',
        nodes: {
          '1': _node('1', null, TrailKind.initial, first),
          '2': _node('2', '1', TrailKind.modelEdit, second),
          '3': _node('3', '2', TrailKind.modelEdit, third),
        },
      ),
      active: third,
      readingQuery: 'y',
      alsoRead: const <String>[],
      queries: const <String, String>{},
    );
    final result = await writeTrailDocument(
      shared: shared,
      draftSource: third.model.source,
      respond: respond,
    );
    Future<List<String>> keys(String at) async {
      final response = jsonDecode(
        await respond(
          jsonEncode({'source': result.text, 'query': 'defs', 'at': at}),
        ),
      ) as Map<String, dynamic>;
      final reading = response['reading'] as Map<String, dynamic>;
      final value = reading['value'] as Map<String, dynamic>;
      return (value['entries'] as List)
          .map((entry) => (entry as Map)['key'] as String)
          .toList();
    }

    expect(await keys('0'), ['x', 'y']);
    expect(await keys('1'), ['y', 'x']);
    expect(await keys('2'), ['y']);
  });
}
