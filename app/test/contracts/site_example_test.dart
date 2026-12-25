import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/shell/site_example.dart';

const _sha = '0123456789abcdef0123456789abcdef01234567';

Uri _address([Map<String, String> overrides = const {}]) =>
    Uri.https('isn-lang.org', '/workbench/', {
      'snapshot': '/examples/snapshots/$_sha/fall.json',
      't': '17/7',
      'view': 'orbit',
      'return': '/examples/?mode=all&t=2#fall',
      ...overrides,
    });

void main() {
  test(
    'an exact linked reading restores the example URL and authored inputs',
    () {
      final link = ExampleLink.fromUri(
        _address({
          'bindings': jsonEncode({'r': '10', 'π': '3.14159'}),
        }),
      )!;
      expect(link.coordinate, '17/7');
      expect(link.returnUrl.path, '/examples/');
      expect(link.returnUrl.fragment, 'fall');
      expect(link.returnUrl.queryParameters, {'mode': 'all', 't': '17/7'});

      const source = 'drop() { [0ₜ ⇒ 3ₜ] : 3 - t, }\n\n';
      final snapshot = jsonEncode({
        'version': 1,
        'revision': _sha,
        'path': 'fall.isn',
        'title': 'Falling example',
        'source': source,
        'readingQuery': 'drop',
        'views': [
          {
            'id': 'orbit',
            'label': 'View: ◠ Orbit',
            'source': '',
            'query': 'draw',
          },
        ],
      });
      final study = SiteStudy.decode(link, snapshot);
      expect(study.initial.model.source, source);
      expect(study.initial.coordinate.key, '17/7');
      expect(study.initial.model.inputs, {'r': '10', 'π': '3.14159'});
      expect(study.initial.view.query, 'draw');
      expect(study.readingQuery, 'drop');
      expect(
        () => SiteStudy.decode(link, snapshot.replaceFirst(_sha, 'wrong')),
        throwsFormatException,
      );
    },
  );

  test('cross-origin and unpinned links cannot open a study', () {
    expect(
      ExampleLink.fromUri(Uri.https('isn-lang.org', '/workbench/')),
      isNull,
    );
    for (final override in [
      {'return': '//elsewhere.test/#fall'},
      {'snapshot': '/examples/snapshots/main/fall.json'},
      {'return': '/workbench/#fall'},
    ]) {
      expect(
        () => ExampleLink.fromUri(_address(override)),
        throwsFormatException,
      );
    }
  });
}
