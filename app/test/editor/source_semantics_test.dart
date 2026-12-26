import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/editor/source_semantics.dart';

import '../study/support.dart';

Map<String, Object> token(
  String kind,
  int line,
  int start,
  int end, {
  List<String> modifiers = const [],
}) => {
  'kind': kind,
  'modifiers': modifiers,
  'span': {
    'start': {'line': line, 'character': start},
    'end': {'line': line, 'character': end},
  },
};

void main() {
  test(
    'requests tokens and translates UTF-16 positions and line endings',
    () async {
      const source = '😀x\r\nz\ry\n';
      final provider = CoreTokenSemantics.withResponder((request) async {
        expect(jsonDecode(request), {
          'source': source,
          'semantic_tokens': true,
        });
        return Responded(
          jsonEncode({
            'isn_json': 0,
            'semantic_tokens': [
              token('freeName', 0, 2, 3, modifiers: ['neverWins']),
              token('anchor', 1, 0, 1),
              token('valueInput', 2, 0, 1),
            ],
          }),
        );
      });
      final result = (await provider.resolve(source))!;
      expect(result.source, source);
      expect(result.spans.map((s) => source.substring(s.start, s.end)), [
        'x',
        'z',
        'y',
      ]);
      expect(result.spans.first.modifiers, ['neverWins']);
      expect(() => result.spans.clear(), throwsUnsupportedError);
    },
  );

  test('rejects invalid positions, overlap, and missing token arrays', () {
    const source = '😀a\r\nx';
    for (final invalid in [
      [token('stream', 0, 1, 2)],
      [token('stream', 0, 0, 4)],
      [token('stream', 3, 0, 1)],
      [token('stream', 0, 0, 2), token('anchor', 0, 0, 2)],
      [token('stream', 1, 0, 0)],
    ]) {
      expect(() => semanticTokenSpans(source, invalid), throwsFormatException);
    }
    expect(() => semanticTokenSpans(source, null), throwsFormatException);
  });

  test(
    'distinguishes dropped work from transport and protocol failures',
    () async {
      Future<SourceSemanticsResult?> resolve(Answer answer) =>
          CoreTokenSemantics.withResponder((_) async => answer).resolve('x: 1');
      expect(await resolve(const Dropped()), isNull);
      await expectLater(
        resolve(const Unreadable('bad request')),
        throwsStateError,
      );
      await expectLater(resolve(const Failed('trapped')), throwsStateError);
      await expectLater(
        resolve(const Responded('{"isn_json": 1}')),
        throwsFormatException,
      );
      await expectLater(
        resolve(const Responded('{"isn_json": 0}')),
        throwsFormatException,
      );
    },
  );

  test('pinned bridge returns semantic resolution, including recovered text', () async {
    final core = await IsnCore.open(module: nativeBridge());
    addTearDown(core.close);
    final semantics = CoreTokenSemantics(core);
    const source = '// 😀\r\nf(a_t) { [=>]: a + x }\r\n';
    final result = (await semantics.resolve(source))!;
    expect(
      result.spans.map(
        (s) =>
            '${source.substring(s.start, s.end)}:${s.kind}:${s.modifiers.join(",")}',
      ),
      containsAll([
        'f:stream:declaration',
        'a:anchor:declaration',
        'a:anchor:',
        'x:freeName:',
      ]),
    );
    final invalid = (await semantics.resolve('f(a_t) { [=>]: a + '))!;
    expect(invalid.spans, isNotEmpty);
  });
}
