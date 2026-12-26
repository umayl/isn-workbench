// How deep the README's recursive examples read in the browser before its stack runs out, and how
// long a sum the core reads there before the module's own stack, in its memory, runs out.
//
// Not a check: it prints, for each example, the deepest read that still answers and the first that
// fails, with what it failed with. On the desktop the reader grows its own stack, so the recursions
// have no such edge there. A long sum has one, but there it ends the process, so a test cannot find
// it. Run it with `dart test -p chrome -t probe --run-skipped`.
@TestOn('browser')
@Tags(['probe'])
library;

import 'dart:convert';

import 'package:isn_core/isn_core.dart';
import 'package:test/test.dart';

import 'support/locations.dart';

/// A recursive example, read [n] steps deep, and the kind of reading it gives when it answers.
typedef Example = ({Map<String, Object> Function(int n) request, String kind});

final examples = <String, Example>{
  'III.D.2 count, read at n': (
    request: (n) => {
      'source': 'count(xₜ) {\n    [xₜ] : 1,\n    [xₜ + 1ₜ ⇒] : count(xₜ + 1ₜ) + 1,\n}\n',
      'query': 'count(0ₜ)',
      'at': '$n',
    },
    kind: 'value',
  ),
  'III.B x(1ₜ), read at n + 1/2': (
    request: (n) => {
      'source': 'x(aₜ) {\n    [aₜ ⇒ aₜ + 1ₜ] : 1,\n    [aₜ + 1ₜ ⇒] : x(aₜ + 1ₜ)/2 + 1,\n}\n',
      'query': 'x(1ₜ)',
      'at': '${2 * n + 1}/2',
    },
    kind: 'value',
  ),
  'III.C light(0ₜ), read at 60·n': (
    request: (n) => {
      'source':
          'light(xₜ) {\n    [xₜ ⇒ xₜ + 30ₜ] : green,\n    [xₜ + 30ₜ ⇒ xₜ + 35ₜ] : yellow,\n'
          '    [xₜ + 35ₜ ⇒ xₜ + 60ₜ] : red,\n    [xₜ + 60ₜ ⇒] : light(xₜ + 60ₜ),\n}\n',
      'query': 'light(0ₜ)',
      'at': '${60 * n}',
    },
    kind: 'value',
  ),
  'III.D.4 ping with its base, read at -n, no budget': (
    request: (n) => {
      'source':
          'ping(aₜ) {\n    [⇒] : pong(aₜ - 1ₜ),\n    [aₜ + 10ₜ ⇒] : done,\n}\n\n'
          'pong(aₜ) {\n    [⇒] : ping(aₜ - 1ₜ),\n}\n',
      'query': 'ping(0ₜ)',
      'at': '-$n',
    },
    kind: 'value',
  ),
  'III.D.5 drop, read at 3 - 1/2^n': (
    request: (n) {
      final whole = BigInt.two.pow(n);
      return {
        'source':
            'g: 9.8\n\ndrop(position) {\n    [0ₜ ⇒ 1ₜ] : 4.9 - g·position²/2,\n    [1ₜ ⇒] : bounce(1ₜ, 4.9, position),\n'
            '    [3ₜ ⇒] : 0,\n}\n\nbounce(xₜ, v, position) {\n    [xₜ ⇒ xₜ + (2·v/g)ₜ] : v·(position - x) - g·(position - x)²/2,\n'
            '    [xₜ + (2·v/g)ₜ ⇒] : bounce(xₜ + (2·v/g)ₜ, v/2, position),\n}\n',
        'query': 'drop((${BigInt.from(3) * whole - BigInt.one}/$whole))',
        'at': '${BigInt.from(3) * whole - BigInt.one}/$whole',
      };
    },
    kind: 'value',
  ),
  'docs/json.md Unfinished, with budget n': (
    request: (n) => {
      'source': 's(aₜ) {\n    [aₜ + 1ₜ ⇒] : s(aₜ - 1ₜ),\n    [aₜ + 2ₜ] : 1,\n}\n',
      'query': 's(0_t)',
      'at': '3',
      'budget': n,
    },
    kind: 'unfinished',
  ),
  'a sum of n terms, 0 + 1 + … + (n - 1)': (
    request: (n) => {'source': '', 'query': List.generate(n, (k) => '$k').join(' + '), 'at': '0'},
    kind: 'value',
  ),
};

void main() {
  late IsnCore core;

  setUpAll(() async => core = await IsnCore.open(module: bridge));
  tearDownAll(() => core.close());

  for (final MapEntry(key: name, value: example) in examples.entries) {
    test(name, () async {
      String? failure;
      Future<bool> answers(int n) async {
        final answer = await core.respond(jsonEncode(example.request(n)));
        if (answer case Responded(:final json)) {
          final reading = (jsonDecode(json) as Map<String, Object?>)['reading'] as Map?;
          if (reading?['kind'] == example.kind) return true;
          failure = json;
        } else {
          failure = '$answer';
        }
        return false;
      }

      // Double n until a read fails, then halve the gap between the last that answered and it.
      var answered = 0;
      var failed = 1;
      while (await answers(failed)) {
        answered = failed;
        if (failed >= 2048) {
          print('$name: at least $answered answers; probe limit reached');
          return;
        }
        failed *= 2;
      }
      while (failed - answered > 1) {
        final middle = answered + (failed - answered) ~/ 2;
        if (await answers(middle)) {
          answered = middle;
        } else {
          failed = middle;
        }
      }
      await answers(failed);
      print('$name: $answered answers; $failed fails with $failure');
    });
  }
}
