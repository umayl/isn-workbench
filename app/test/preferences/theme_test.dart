import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/preferences/shared_tokens.dart';
import 'package:isn_workbench/preferences/theme_document.dart';

ThemeDocument builtIn(String scheme) =>
    ThemeDocument.parse(File('assets/theme/b-$scheme.json').readAsStringSync());

void main() {
  final light = builtIn('light');
  final dark = builtIn('dark');

  group('built-in themes', () {
    for (final theme in [light, dark]) {
      test('${theme.scheme} validates with no issue', () {
        expect(theme.validate(), isEmpty);
      });

      test('${theme.scheme} meets WCAG AA for every checked token', () {
        final checks = theme.contrast();
        expect(checks.where((c) => c.use == ColourUse.text), isNotEmpty);
        for (final check in checks) {
          expect(
            check.passes,
            isTrue,
            reason: '${check.token} on ${check.background}: ${check.ratio}',
          );
          if (check.use == ColourUse.text) {
            expect(check.ratio, greaterThanOrEqualTo(4.5));
          }
        }
      });

      test('${theme.scheme} keeps a reduced substitute for every motion', () {
        for (final name in motionNames) {
          final motion = theme.motion(name);
          final reduced = motion.durationFor(reduce: true);
          expect(reduced, lessThanOrEqualTo(maxReducedDuration), reason: name);
          expect(motion.durationFor(reduce: false), greaterThan(0));
        }
      });
    }

    test('share the art direction values with the site (§78)', () {
      expect(light.colour('global.meaning.current').hex, '#1F44F0');
      expect(dark.colour('global.meaning.current').hex, '#7B93FF');
      expect(light.colour('global.meaning.gap').hex, '#B8350D');
      expect(light.colour('global.meaning.error').hex, '#B8350D');
    });
  });

  group('validation', () {
    test('rejects text below AA', () {
      final bad = dark.withValue('regions.chrome.description', '#2A2A2A');
      expect(
        bad.validate().map((i) => i.path),
        contains('regions.chrome.description'),
      );
    });

    test('rejects links and unbundled fonts: themes are data only', () {
      final remote = dark
          .withValue('global.name', 'see https://example.com')
          .withValue('global.font.ui', 'Comic Sans');
      final paths = remote.validate().map((i) => i.path).toSet();
      expect(paths, containsAll(['global.name', 'global.font.ui']));
    });

    test('cannot drop reduced motion', () {
      final json = dark.toJson();
      (json['motion'] as Map).remove('reduced');
      final issues = ThemeDocument.fromJson(json).validate();
      expect(issues.map((i) => i.path), contains('motion.reduced'));
    });

    test('resolves aliases with alpha', () {
      final hover = dark.colour('regions.chrome.hover');
      expect(hover.a, closeTo(0.05, 0.001));
      expect(hover.r, dark.colour('global.ink.1').r);
    });
  });

  group('site export', () {
    final site = siteThemeJson(light, dark);

    test('has the shape the site tokens.mjs reads', () {
      final themes = site['themes'] as Map;
      for (final scheme in ['light', 'dark']) {
        final theme = themes[scheme] as Map;
        final roles = site['site'] as Map;
        for (final path in roles.values) {
          Object? node = theme;
          for (final key in (path as String).split('.')) {
            node = (node as Map)[key];
          }
          expect(node, isNotNull, reason: '$scheme $path');
        }
      }
      final motion = site['motion'] as Map;
      for (final name in ['valueMorph', 'menuUnfold', 'hitPulse']) {
        final m = motion[name] as Map;
        expect(m['duration'], isA<int>());
        expect(m['curve'], isA<String>());
        expect((m['reduced'] as Map)['duration'], isA<int>());
      }
      expect(jsonDecode(jsonEncode(site)), site);
    });

    test('marks each token shared or site-only', () {
      final share = site['share'] as Map;
      expect(share['surface.ground'], 'shared');
      expect(share['font.ui'], 'site');
      for (final role in siteRoles) {
        expect(themeSchemaByPath[role.token]?.sharing, role.sharing,
            reason: role.token);
      }
    });

    test('contract tokens carry only shared motion', () {
      final tokens = sharedSchemeTokens(dark);
      expect(tokens.surface['ground'], '#0F0F0E');
      expect(tokens.motion.keys.toSet(), {...sharedMotion, 'reduced'});
    });

    test('CSS block replaces itself idempotently', () {
      final block = siteCssBlock(light, dark);
      expect(block, startsWith(cssBegin));
      expect(block.trimRight(), endsWith(cssEnd));
      expect(block, contains('prefers-reduced-motion: reduce'));
      expect(block, isNot(contains('prefers-color-scheme')));
      expect(block, contains('site-only:'));
      const page = 'body { margin: 0; }\n';
      final once = replaceCssBlock(page, block);
      expect(replaceCssBlock(once, block), once);
      expect(once, startsWith(page.trim()));
    });
  });
}
