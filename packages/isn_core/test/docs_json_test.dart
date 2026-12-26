// docs/json.md through IsnCore: every request in the core's own documentation, sent the way the
// workbench sends it, must come back as the response printed under it, field for field.
import 'dart:convert';

import 'package:isn_core/isn_core.dart';
import 'package:test/test.dart';

import 'support/locations.dart';

/// The requests in docs/json.md, by line, that the browser cannot read yet. Each recurses deeper
/// than the browser's stack, which the core reads on: the Unfinished example's chain is 1001 calls
/// deep. The explicit-coordinate depth probe measures the limit for the current host.
/// Until the core reads such chains off the engine's stack, each must fail there as a trap, so the
/// test says when one starts passing and can leave this set.
bool tooDeepForTheBrowser(Map<String, Object?> request) =>
    request['query'] == 's(0_t)' && request['budget'] == 1000;

/// The body of every ```json fence, with the line it starts on, as isn's tests/json.rs finds them.
List<(int, String)> jsonFences(String text) {
  final fences = <(int, String)>[];
  final lines = const LineSplitter().convert(text);
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trimRight() != '```json') continue;
    final start = i + 2;
    final body = <String>[];
    while (++i < lines.length && lines[i].trimRight() != '```') {
      body.add(lines[i]);
    }
    fences.add((start, body.join('\n')));
  }
  return fences;
}

void main() {
  late IsnCore core;
  late String docs;

  setUpAll(() async {
    core = await IsnCore.open(module: bridge);
    docs = await fixture('json.md');
  });
  tearDownAll(() => core.close());

  test('every response in docs/json.md comes back through IsnCore', () async {
    final fences = jsonFences(docs).iterator;
    var pairs = 0;
    while (fences.moveNext()) {
      final (line, body) = fences.current;
      final request = jsonDecode(body);
      if (request is! Map<String, Object?> || !request.containsKey('source')) continue;
      expect(fences.moveNext(), isTrue, reason: 'json.md:$line: no response after the request');
      final (wanted, response) = fences.current;
      final answer = await core.respond(body);
      if (onTheWeb && tooDeepForTheBrowser(request)) {
        expect(answer, isA<Failed>(), reason: 'json.md:$line now reads in the browser');
        continue;
      }
      expect(answer, isA<Responded>(), reason: 'json.md:$line: $answer');
      expect(
        jsonDecode((answer as Responded).json),
        equals(jsonDecode(response)),
        reason: 'json.md:$wanted: the response differs',
      );
      pairs++;
    }
    expect(pairs, greaterThan(0), reason: 'json.md has no request');
  });

  test('an unreadable request reports all current request fields', () async {
    final example = docs.split("\$ echo '")[1];
    final at = example.indexOf("' | isn json\n");
    final request = example.substring(0, at);
    final answer = await core.respond(request);
    expect(answer, isA<Unreadable>());
    // The pinned docs omit the editor fields added to the request.
    expect(
      (answer as Unreadable).reason,
      'invalid request: unknown field `budjet`, expected one of `source`, `query`, `at`, `budget`, `outline`, `semantic_tokens`, `hover`, `definition`, `execution`, `upflow` at line 1 column 23',
    );
  });

  test('VISN reads live positions through the same bridge', () async {
    const source =
        'model: 2\nview(position) { [=>] : { mark: dot, x: model * position, y: position }, }\n';
    for (final at in [1, 2]) {
      final result = await core.scene(
        jsonEncode({'source': source, 'at': '$at', 'query': 'view($at)'}),
      );
      expect(result, isA<Responded>());
      expect(
        jsonDecode((result as Responded).json),
        {
          'visn_scene': 0,
          'diagnostics': [],
          'marks': [containsPair('x', containsPair('value', containsPair('key', '${2 * at}')))],
        }.entries.fold<Matcher>(anything, (m, e) => allOf(m, containsPair(e.key, e.value))),
      );
    }
  });
}
