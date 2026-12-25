// docs/json.md through IsnCore: every request in the core's own documentation, sent the way the
// workbench sends it, must come back as the response printed under it, field for field.
import 'dart:convert';

import 'package:isn_core/isn_core.dart';
import 'package:test/test.dart';

import 'support/locations.dart';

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

  test('an unreadable request gets the line `isn json` prints', () async {
    final example = docs.split("\$ echo '")[1];
    final at = example.indexOf("' | isn json\n");
    final request = example.substring(0, at);
    final printed = const LineSplitter().convert(example.substring(at + "' | isn json\n".length)).first;
    final answer = await core.respond(request);
    expect(answer, isA<Unreadable>());
    expect((answer as Unreadable).reason, printed);
  });
}
