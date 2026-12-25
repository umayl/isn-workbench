import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/storage/trail_storage_io.dart';
import 'package:isn_workbench/trail/trail_codec.dart';
import 'package:isn_workbench/trail/trail_graph.dart';
import 'package:isn_workbench/trail/trail_store.dart';

import 'fakes.dart';

const study = 'store';

TrailNode node(
  String id,
  String? parent,
  TrailKind kind,
  int revision, {
  String? source,
  String? reverts,
  AxisCoordinate coordinate = zero,
  ViewState view = lanes,
  Map<String, String> inputs = const {},
  List<ImportArtifact> imports = const [],
}) => (
  id: id,
  parent: parent,
  kind: kind,
  context: (
    model: (
      study: study,
      id: revision,
      source: source ?? heightModel(10 + revision),
      inputs: inputs,
      imports: imports,
    ),
    view: view,
    coordinate: coordinate,
  ),
  reverts: reverts,
  label: id,
  touched: const [],
);

final class FailingStorage implements TrailStorage {
  FailingStorage(this.inner);

  final TrailStorage inner;
  bool fail = false;

  @override
  Future<String?> read(StudyId study) => inner.read(study);

  @override
  Future<void> write(StudyId study, String text) => fail
      ? Future.error(const FileSystemException('disk full'))
      : inner.write(study, text);
}

void main() {
  test('codec keeps every field, verbatim source and non-finite numbers', () {
    const pinned = (
      source: PinnedRepositoryFile(
        'umayl',
        'visn',
        'views/orbit.visn',
        'abcdef0123456789',
      ),
      destination: ImportDestination.view,
      content: 'orbit(f) {}\r\n',
    );
    final local = (
      source: const LocalImportFile('solver.isn', 'sha256:00'),
      destination: ImportDestination.library,
      content: 'euler(f, y, h, a_t) {}',
    );
    final view = (
      id: 'orbit',
      label: 'View: ◠ Orbit',
      source: 'orbit(f) {}',
      query: 'orbit(height)',
      origin: pinned,
      spread: null,
      acceptedBindings: (
        id: 'offer-1',
        revision: 2,
        view: 'orbit',
        bindings: [
          (
            name: 'turn',
            expression: '2·π/5',
            rationale: 'one revolution over the extent',
            evidence: [(document: 'store:2', start: 3, end: 9)],
          ),
        ],
      ),
    );
    final graph = (
      cursor: '2',
      nodes: {
        '1': node(
          '1',
          null,
          TrailKind.initial,
          1,
          source: ' a\r\n\tb ',
          imports: [local],
        ),
        '2': (
          id: '2',
          parent: '1',
          kind: TrailKind.observation,
          context: (
            model: node(
              '1',
              null,
              TrailKind.initial,
              1,
              source: ' a\r\n\tb ',
              imports: [local],
            ).context.model,
            view: view,
            coordinate: (key: 'inf', display: '∞', number: double.infinity),
          ),
          reverts: null,
          label: '◇ View: ◠ Orbit',
          touched: [(document: 'store:1', start: 0, end: 2)],
        ),
      },
    );
    final text = encodeTrail(study, graph);
    final back = decodeTrail(study, text);
    expect(encodeTrail(study, back), text);
    expect(back.cursor, '2');
    expect(back.nodes['1']!.context.model.source, ' a\r\n\tb ');
    final restored = back.nodes['2']!;
    expect(restored.context.coordinate.number, double.infinity);
    expect(restored.context.view.origin!.source, isA<PinnedRepositoryFile>());
    expect(
      restored.context.view.acceptedBindings!.bindings.single.evidence.single,
      (document: 'store:2', start: 3, end: 9),
    );
    expect(
      restored.context.model.imports.single.source,
      isA<LocalImportFile>(),
    );
    expect(restored.touched.single, (document: 'store:1', start: 0, end: 2));
    // A revision is stored once and shared after restore.
    expect(
      identical(back.nodes['1']!.context.model, restored.context.model),
      isTrue,
    );
  });

  test(
    'restore reads what append and moveCursor wrote, in a new process',
    () async {
      final dir = scratch('store');
      final store = PersistentTrailStore(FileTrailStorage(dir));
      expect(await store.restore(study), isNull);
      await store.append(study, node('1', null, TrailKind.initial, 1));
      await store.append(study, node('2', '1', TrailKind.modelEdit, 2));
      await store.moveCursor(study, '1');
      await store.append(study, node('3', '1', TrailKind.modelEdit, 3));

      final reopened = await PersistentTrailStore(FileTrailStorage(dir))
          .restore(study);
      expect(reopened!.cursor, '3');
      expect(reopened.nodes.keys, ['1', '2', '3']);
      expect(reopened.childrenOf('1').map((n) => n.id), ['2', '3']);
      expect(
        () => (reopened.nodes as Map)['4'] = reopened.nodes['1'],
        throwsUnsupportedError,
      );
      // No temporary file is left behind.
      expect(dir.listSync().map((f) => f.path.endsWith('.trail.json')), [true]);
    },
  );

  test(
    'a failed write changes neither the file nor the cached graph',
    () async {
      final storage = FailingStorage(MemoryTrailStorage());
      final store = PersistentTrailStore(storage);
      await store.append(study, node('1', null, TrailKind.initial, 1));
      await store.append(study, node('2', '1', TrailKind.modelEdit, 2));
      storage.fail = true;
      await expectLater(
        store.append(study, node('3', '2', TrailKind.modelEdit, 3)),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        store.moveCursor(study, '1'),
        throwsA(isA<FileSystemException>()),
      );
      storage.fail = false;
      final graph = (await store.restore(study))!;
      expect(graph.cursor, '2');
      expect(graph.nodes.keys, ['1', '2']);
      // The queue keeps working after a failure.
      await store.append(study, node('3', '2', TrailKind.modelEdit, 3));
      expect((await store.restore(study))!.cursor, '3');
    },
  );

  test('a corrupt file is reported and never overwritten', () async {
    final storage = MemoryTrailStorage()
      ..texts[study] = '{"format":"isn-trail","version":1,';
    final store = PersistentTrailStore(storage);
    await expectLater(
      store.restore(study),
      throwsA(isA<TrailFormatException>()),
    );
    await expectLater(
      store.append(study, node('1', null, TrailKind.initial, 1)),
      throwsA(isA<TrailFormatException>()),
    );
    expect(storage.texts[study], '{"format":"isn-trail","version":1,');
    storage.texts['other'] = encodeTrail('elsewhere', (
      cursor: '1',
      nodes: {'1': node('1', null, TrailKind.initial, 1)},
    ));
    await expectLater(
      PersistentTrailStore(storage).restore('other'),
      throwsA(isA<TrailFormatException>()),
    );
  });

  group('append keeps the trail honest', () {
    late PersistentTrailStore store;
    setUp(() async {
      store = PersistentTrailStore(MemoryTrailStorage());
      await store.append(study, node('1', null, TrailKind.initial, 1));
      await store.append(study, node('2', '1', TrailKind.modelEdit, 2));
      await store.append(
        study,
        node('3', '2', TrailKind.observation, 2, coordinate: two),
      );
    });

    Future<void> rejects(TrailNode n) =>
        expectLater(store.append(study, n), throwsA(isA<TrailRejected>()));

    test(
      'rejects a second root, a reused id and a parent other than the cursor',
      () async {
        await rejects(node('4', null, TrailKind.initial, 4));
        await rejects(node('2', '3', TrailKind.modelEdit, 4));
        await rejects(node('4', '1', TrailKind.modelEdit, 4));
        await expectLater(
          store.moveCursor(study, 'nope'),
          throwsA(isA<TrailRejected>()),
        );
      },
    );

    test('an observation never changes the model', () async {
      await rejects(
        node('4', '3', TrailKind.observation, 2, source: heightModel(99)),
      );
      await rejects(
        node('4', '3', TrailKind.observation, 2, inputs: {'r': '10'}),
      );
      await store.append(study, node('4', '3', TrailKind.observation, 2));
    });

    test('model edits allocate a newer revision, even on a branch', () async {
      await rejects(node('4', '3', TrailKind.modelEdit, 2));
      await store.moveCursor(study, '1');
      await rejects(node('4', '1', TrailKind.modelEdit, 2));
      await store.append(study, node('4', '1', TrailKind.modelEdit, 3));
    });

    test(
      'a reverting edit reverts the Undo target and restores its parent model',
      () async {
        await rejects(
          node('4', '3', TrailKind.revertingEdit, 3, source: heightModel(11)),
        );
        await rejects(
          node(
            '4',
            '3',
            TrailKind.revertingEdit,
            3,
            reverts: '3',
            source: heightModel(11),
          ),
        );
        await rejects(
          node(
            '4',
            '3',
            TrailKind.revertingEdit,
            3,
            reverts: '2',
            source: heightModel(99),
          ),
        );
        await rejects(node('4', '3', TrailKind.modelEdit, 3, reverts: '2'));
        await store.append(
          study,
          node(
            '4',
            '3',
            TrailKind.revertingEdit,
            3,
            reverts: '2',
            source: heightModel(11),
          ),
        );
      },
    );
  });

  test('platform storage on desktop is a file in application data', () {
    final dir = defaultTrailDirectory();
    expect(dir.path, contains('trails'));
    expect(TrailStorage.platform(), isA<FileTrailStorage>());
  });
}
