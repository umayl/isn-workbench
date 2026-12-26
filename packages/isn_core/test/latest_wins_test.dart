// The latest request wins: a request made after another drops it, and a dropped request's answer
// is never delivered, before or after the newer one's.
import 'dart:async';
import 'dart:convert';

import 'package:isn_core/isn_core.dart';
import 'package:test/test.dart';

import 'support/locations.dart';

/// README III.D.2's `count`, read at [at]: it reads `at + 1`, so every answer names its request.
String count(int at) => jsonEncode({
  'source': 'count(xₜ) {\n    [xₜ] : 1,\n    [xₜ + 1ₜ ⇒] : count(xₜ + 1ₜ) + 1,\n}\n',
  'query': 'count(0ₜ)',
  'at': '$at',
});

/// The reading's display, from an answer that must be a response.
String display(Answer answer) {
  expect(answer, isA<Responded>());
  return (jsonDecode((answer as Responded).json) as Map<String, Object?>)['display'] as String;
}

void main() {
  late IsnCore core;

  setUp(() async => core = await IsnCore.open(module: bridge));
  tearDown(() => core.close());

  test(
    'of requests made together only the newest is answered, after the others are dropped',
    () async {
      final order = <int>[];
      Future<Answer> made(int at) => core.respond(count(at)).then((answer) {
        order.add(at);
        return answer;
      });
      final answers = await Future.wait([made(1), made(2), made(3)]);
      expect(answers[0], isA<Dropped>());
      expect(answers[1], isA<Dropped>());
      expect(display(answers[2]), '4');
      expect(order, [1, 2, 3]);
    },
  );

  test('a request being read is dropped by a newer one, whose own answer follows', () async {
    // The first request goes to the core at once, so it is still being read when the second is
    // made, and the core's response to it arrives first.
    final first = core.respond(count(slowRead));
    final second = core.respond(count(2));
    expect(await first, isA<Dropped>());
    expect(display(await second), '3');
  });

  test('requests made one after another are each answered with their own reading', () async {
    for (final at in [1, 2, 3]) {
      expect(display(await core.respond(count(at))), '${at + 1}');
    }
  });

  test('after drops, the next request is answered with its own reading', () async {
    unawaited(core.respond(count(1)));
    unawaited(core.respond(count(2)));
    await core.respond(count(3));
    expect(display(await core.respond(count(5))), '6');
  });

  test('closing drops the request not answered yet, and no request is taken after', () async {
    final pending = core.respond(count(1));
    await core.close();
    expect(await pending, isA<Dropped>());
    expect(() => core.respond(count(2)), throwsStateError);
  });

  test('the calling isolate keeps turning while the core reads', () async {
    // Each turn of the event loop schedules the next one until the answer arrives. A read on the
    // calling isolate would hold the loop for its whole length, and no turn would come between.
    var turns = 0;
    var reading = true;
    void turn() {
      if (!reading) return;
      turns++;
      Timer.run(turn);
    }

    final answer = core.respond(count(slowRead));
    Timer.run(turn);
    final reached = display(await answer);
    reading = false;
    expect(reached, '${slowRead + 1}');
    expect(turns, greaterThan(0));
  });

  test('cores opened together are each a line of their own', () async {
    final cores = await IsnCore.openAll(3, module: bridge);
    try {
      final answers = await Future.wait([
        for (final (i, line) in cores.indexed) line.respond(count(i)),
      ]);
      expect(answers.map(display), ['1', '2', '3']);
    } finally {
      await Future.wait(cores.map((line) => line.close()));
    }
  });

  test('when a core cannot be opened, none is left open', () async {
    await expectLater(
      IsnCore.openAll(2, module: '${bridge}_missing'),
      throwsA(isA<IsnCoreUnavailable>()),
    );
  });
}

/// Where `count` is read when a read must take a while: a chain of 301 reads takes several turns
/// of the event loop, yet stays within the shallowest browser stack the depth probe found, about
/// 350 calls in a worker without JSPI. A chosen size, not a derived one.
const slowRead = 300;
