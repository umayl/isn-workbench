import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/trail/share_link.dart';
import 'package:isn_workbench/trail/share_import.dart';
import 'package:isn_workbench/trail/trail_codec.dart';
import 'package:isn_workbench/trail/storage/trail_storage.dart';
import 'package:isn_workbench/trail/trail_store.dart';

import 'fakes.dart';

const study = 'shared';
final base = Uri.parse('https://isn-lang.org/workbench/?snapshot=old#old');

TrailNode node(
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
  const pinned = (
    source: PinnedRepositoryFile(
      'owner',
      'repo',
      'lib/math.isn',
      '0123456789012345678901234567890123456789',
    ),
    destination: ImportDestination.library,
    content: 'g: 9.81\r\n',
  );
  const local = (
    source: LocalImportFile('data.isn', 'local-id'),
    destination: ImportDestination.data,
    content: 'point: 3\n',
  );
  final initial = initialContext(study);
  TrailContext revision(int id, String source) => (
    model: (
      study: study,
      id: id,
      source: source,
      inputs: const {'mass': '1/3'},
      imports: const [pinned, local],
    ),
    view: lanes,
    coordinate: two,
  );
  final second = revision(2, 'g: 10\n');
  final third = revision(3, 'g: 11\n');
  final graph = (
    cursor: '3',
    nodes: <TrailId, TrailNode>{
      '1': node('1', null, TrailKind.initial, initial),
      '2': node('2', '1', TrailKind.modelEdit, second),
      '3': node('3', '1', TrailKind.modelEdit, third),
    },
  );
  final active = (
    model: third.model,
    view: third.view,
    coordinate: (key: '1/3', display: '⅓', number: 1 / 3),
  );

  test('full link survives a cold decode with branches, exact state and pinned imports', () {
    final link = createShareLink(
      base: base,
      study: study,
      graph: graph,
      active: active,
      scope: ShareScope.trail,
      readingQuery: 'height',
      alsoRead: const ['seen'],
      queries: const {'height': 'height({coordinate})'},
    );
    expect(link.query, isEmpty);
    expect(link.toString(), isNot(contains('mass')));
    final reopened = readShareLink(Uri.parse(link.toString()))!;
    expect(reopened.scope, ShareScope.trail);
    expect(reopened.readingQuery, 'height');
    expect(reopened.alsoRead, ['seen']);
    expect(reopened.queries, {'height': 'height({coordinate})'});
    expect(encodeTrail(study, reopened.graph), encodeTrail(study, graph));
    expect(reopened.graph.nodes['2']!.parent, '1');
    expect(reopened.graph.nodes['3']!.parent, '1');
    expect(reopened.active.coordinate, active.coordinate);
    expect(reopened.active.model.inputs, {'mass': '1/3'});
    expect(reopened.active.model.imports.map((a) => a.content), [
      pinned.content,
      local.content,
    ]);
    final remote =
        reopened.active.model.imports.first.source as PinnedRepositoryFile;
    expect(
      (remote.owner, remote.repository, remote.path, remote.sha),
      (
        'owner',
        'repo',
        'lib/math.isn',
        '0123456789012345678901234567890123456789',
      ),
    );
    final localFile =
        reopened.active.model.imports.last.source as LocalImportFile;
    expect((localFile.name, localFile.contentId), ('data.isn', 'local-id'));
  });

  test(
    'moment link contains only the displayed moment, not fabricated decisions',
    () {
      final link = createShareLink(
        base: base,
        study: study,
        graph: graph,
        active: active,
        scope: ShareScope.moment,
        readingQuery: 'height',
      );

      final reopened = readShareLink(link)!;
      expect(reopened.graph.nodes.length, 1);
      expect(reopened.graph.nodes.values.single.kind, TrailKind.initial);
      expect(reopened.active.coordinate.key, '1/3');
      expect(reopened.active.model.imports.map((a) => a.content), [
        pinned.content,
        local.content,
      ]);
    },
  );

  test(
    'opening installs a separate study atomically and can be reopened',
    () async {
      final link = createShareLink(
        base: base,
        study: study,
        graph: graph,
        active: active,
        scope: ShareScope.trail,
        readingQuery: 'height',
      );

      final shared = rehomeSharedTrail(readShareLink(link)!, 'new-study');
      final storage = MemoryTrailStorage();
      final store = PersistentTrailStore(storage);
      await store.installNew(shared.study, shared.graph);
      final reopened = await PersistentTrailStore(storage).restore('new-study');
      expect(
        encodeTrail('new-study', reopened!),
        encodeTrail('new-study', shared.graph),
      );
      expect(reopened.nodes['2']!.context.model.study, 'new-study');
      expect(shared.active.coordinate.key, '1/3');
      await expectLater(
        store.installNew(shared.study, shared.graph),
        throwsA(isA<Exception>()),
      );
      expect(await store.restore(study), isNull);
    },
  );

  test('rehoming leaves pinned provenance documents untouched', () {
    final context = initialContext('github');
    final provenance = <SourceRange>[
      (document: 'github:1', start: 0, end: 1),
      (document: 'github:1:input:mass', start: 0, end: 1),
      (document: 'github:owner/repo/math.isn@abc', start: 2, end: 3),
    ];
    final root = node('1', null, TrailKind.initial, context);
    final shared = (
      scope: ShareScope.trail,
      study: 'github',
      graph: (
        cursor: '1',
        nodes: {
          '1': (
            id: root.id,
            parent: root.parent,
            kind: root.kind,
            context: root.context,
            reverts: root.reverts,
            label: root.label,
            touched: provenance,
          ),
        },
      ),
      active: context,
      readingQuery: 'height',
      alsoRead: const <String>[],
      queries: const <String, String>{},
    );
    final copied = rehomeSharedTrail(shared, 'new');
    expect(copied.graph.nodes['1']!.touched.map((r) => r.document), [
      'new:1',
      'new:1:input:mass',
      'github:owner/repo/math.isn@abc',
    ]);
  });

  test('malformed, corrupt, unsupported and unrelated links are distinct', () {
    expect(readShareLink(base), isNull);
    expect(
      () => readShareLink(base.replace(fragment: 'isn-share=%%%')),
      throwsA(isA<ShareLinkException>()),
    );
    expect(
      () => readShareLink(base.replace(fragment: 'isn-share=abcd')),
      throwsA(isA<ShareLinkException>()),
    );
    final payload = utf8.encode(jsonEncode({'version': 999}));
    final fragment = base64Url
        .encode(const ZLibEncoder().encodeBytes(payload))
        .replaceAll('=', '');
    expect(
      () => readShareLink(base.replace(fragment: 'isn-share=$fragment')),
      throwsA(
        isA<ShareLinkException>().having(
          (e) => e.message,
          'message',
          contains('version 999'),
        ),
      ),
    );
  });

  test('invalid graphs and mismatched displayed revisions are rejected', () {
    final invalid = (
      cursor: '3',
      nodes: <TrailId, TrailNode>{
        '1': graph.nodes['1']!,
        '3': node('3', 'missing', TrailKind.modelEdit, third),
      },
    );
    expect(
      () => createShareLink(
        base: base,
        study: study,
        graph: invalid,
        active: active,
        scope: ShareScope.trail,
        readingQuery: 'height',
      ),
      throwsA(isA<ShareLinkException>()),
    );
    expect(
      () => createShareLink(
        base: base,
        study: study,
        graph: graph,
        active: second,
        scope: ShareScope.trail,
        readingQuery: 'height',
      ),
      throwsA(isA<ShareLinkException>()),
    );
  });

  test('long links direct the user to a file instead', () {
    final buffer = StringBuffer();
    var x = 1234567;
    for (var i = 0; i < 18000; i++) {
      x = (1103515245 * x + 12345) & 0x7fffffff;
      buffer.writeCharCode(33 + (x % 90));
    }
    final context = revision(3, buffer.toString());
    final big = (
      cursor: '1',
      nodes: {'1': node('1', null, TrailKind.initial, context)},
    );
    expect(
      () => createShareLink(
        base: base,
        study: study,
        graph: big,
        active: context,
        scope: ShareScope.moment,
        readingQuery: 'height',
      ),
      throwsA(
        isA<ShareLinkException>().having(
          (e) => e.message,
          'message',
          contains('file'),
        ),
      ),
    );
  });

  test('unrecognized payload fields and oversized decompression are rejected', () {
    final shared = (
      scope: ShareScope.trail,
      study: study,
      graph: graph,
      active: active,
      readingQuery: 'height',
      alsoRead: const <String>[],
      queries: const <String, String>{},
    );
    final payload =
        jsonDecode(encodeSharedPayload(shared)) as Map<String, dynamic>;
    payload['draft'] = 'unrecognized data';
    String fragment(List<int> bytes) =>
        'isn-share=${base64Url.encode(const ZLibEncoder().encodeBytes(bytes)).replaceAll('=', '')}';
    expect(
      () => readShareLink(
        base.replace(fragment: fragment(utf8.encode(jsonEncode(payload)))),
      ),
      throwsA(
        isA<ShareLinkException>().having(
          (e) => e.message,
          'message',
          contains('unsupported'),
        ),
      ),
    );
    expect(
      () => readShareLink(
        base.replace(fragment: fragment(List<int>.filled(5 * 1024 * 1024, 65))),
      ),
      throwsA(isA<ShareLinkException>()),
    );
  });
}
