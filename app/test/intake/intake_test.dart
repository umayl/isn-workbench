import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/intake/content_id.dart';
import 'package:isn_workbench/intake/fetch.dart';
import 'package:isn_workbench/intake/github.dart';
import 'package:isn_workbench/intake/intake_issue.dart';
import 'package:isn_workbench/intake/intake_sheet.dart';
import 'package:isn_workbench/intake/manifest.dart';
import 'package:isn_workbench/intake/theme_check.dart';

const _sha = '0123456789abcdef0123456789abcdef01234567';
const _other = 'fedcba9876543210fedcba9876543210fedcba98';

Matcher _issue(IntakeProblem problem) =>
    isA<IntakeIssue>().having((i) => i.problem, 'problem', problem);

void main() {
  test('content ids are SHA-256 of the exact UTF-8 text', () {
    expect(
      contentIdOf('abc'),
      'sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(
      contentIdOf(''),
      'sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    // Crosses a 64-byte block and uses multi-byte characters.
    expect(contentIdOf('a' * 56), isNot(contentIdOf('a' * 57)));
    expect(
      contentIdOf('[0ₜ ⇒ 5ₜ] : 10 - t'),
      isNot(contentIdOf('[0ₜ ⇒ 5ₜ] : 10 - t\n')),
    );
  });

  group('manifest', () {
    test('lists pinned imports in layer order and ignores comments', () {
      final manifest = parseManifest(
        manifestFileName,
        '# solvers\r\numayl/lib/solvers/euler.isn@$_sha\r\n\r\n  umayl/lib/ode.isn@$_other\n',
      );
      expect(manifest.diagnostics, isEmpty);
      expect(manifest.entries.map((e) => formatPinned(e.file)), [
        'umayl/lib/solvers/euler.isn@$_sha',
        'umayl/lib/ode.isn@$_other',
      ]);
      final second = manifest.entries[1].range;
      expect(
        '# solvers\r\numayl/lib/solvers/euler.isn@$_sha\r\n\r\n  umayl/lib/ode.isn@$_other\n'
            .substring(second.start, second.end),
        'umayl/lib/ode.isn@$_other',
      );
    });

    test('refuses moving refs, short commits, bad entries and repeats', () {
      final manifest = parseManifest(
        manifestFileName,
        'umayl/lib/a.isn@main\n'
        'umayl/lib/a.isn@0123456\n'
        'umayl/a.isn\n'
        'umayl/lib/b.isn@$_sha\n'
        'umayl/lib/b.isn@$_other\n',
      );
      expect(manifest.entries, hasLength(1));
      expect(manifest.diagnostics.map((d) => d.code), [
        'manifest-unpinned',
        'manifest-unpinned',
        'manifest-entry',
        'manifest-repeated',
      ]);
    });

    test('round-trips library imports only', () {
      final pinned = PinnedRepositoryFile('o', 'r', 'p/q.isn', _sha);
      expect(
        formatManifest([
          (source: pinned, destination: ImportDestination.library, content: ''),
          (
            source: const LocalImportFile('x.isn', 'sha256:00'),
            destination: ImportDestination.library,
            content: '',
          ),
          (
            source: PinnedRepositoryFile('o', 'r', 'view.isn', _sha),
            destination: ImportDestination.view,
            content: '',
          ),
        ]),
        'o/r/p/q.isn@$_sha\n',
      );
    });
  });

  group('GitHub links', () {
    test('parse blob, raw and manifest forms', () {
      final blob = parseRepositoryLink(
        Uri.parse('https://github.com/umayl/visn/blob/main/views/orbit.isn'),
      )!;
      expect((blob.owner, blob.repository), ('umayl', 'visn'));
      expect(blob.rest, ['main', 'views', 'orbit.isn']);
      expect(
        parseRepositoryLink(
          Uri.parse('https://raw.githubusercontent.com/o/r/$_sha/a.isn'),
        )?.rest,
        [_sha, 'a.isn'],
      );
      expect(
        parseRepositoryLink(Uri.parse('o/r/dir/a.isn@$_sha'))?.rest,
        [_sha, 'dir', 'a.isn'],
      );
      expect(parseRepositoryLink(Uri.parse('https://example.com/a.isn')), isNull);
      expect(
        () => parseRepositoryLink(
          Uri.parse('https://github.com/o/r/tree/main/views'),
        ),
        throwsA(_issue(IntakeProblem.wrongKind)),
      );
    });

    test('resolve a slashed branch to a commit and cache the exact copy', () async {
      final asked = <Uri>[];
      var online = true;
      Future<FetchResponse> fetch(Uri url, {Map<String, String> headers = const {}}) async {
        asked.add(url);
        if (!online) throw const FetchOffline('no network');
        if (url.host == 'api.github.com') {
          return url.path.endsWith('/commits/feature%2Fsolvers')
              ? (status: 200, body: _sha)
              : (status: 404, body: '');
        }
        if (url.path == '/o/r/$_sha/lib/euler.isn') {
          return (status: 200, body: 'euler() {}\n');
        }
        return (status: 404, body: '');
      }

      final resolver = RepositoryResolver(fetch: fetch, cache: MemoryImportCache());
      final (file, content) = await resolver.resolve(
        parseRepositoryLink(
          Uri.parse('https://github.com/o/r/blob/feature/solvers/lib/euler.isn'),
        )!,
      );
      expect(formatPinned(file), 'o/r/lib/euler.isn@$_sha');
      expect(content, 'euler() {}\n');

      online = false;
      final (again, cached) = await resolver.resolve(
        parseRepositoryLink(Uri.parse('o/r/lib/euler.isn@$_sha'))!,
      );
      expect(formatPinned(again), formatPinned(file));
      expect(cached, content);
      await expectLater(
        resolver.resolve(parseRepositoryLink(Uri.parse('o/r/lib/euler.isn@$_other'))!),
        throwsA(_issue(IntakeProblem.offline)),
      );
      await expectLater(
        resolver.resolve(
          parseRepositoryLink(Uri.parse('https://github.com/o/r/blob/main/a.isn'))!,
        ),
        throwsA(_issue(IntakeProblem.offline)),
      );
    });

    test('tries a longer branch when an existing shorter ref has no file', () async {
      Future<FetchResponse> fetch(
        Uri url, {
        Map<String, String> headers = const {},
      }) async {
        if (url.host == 'api.github.com') {
          if (url.path.endsWith('/commits/main')) {
            return (status: 200, body: _sha);
          }
          if (url.path.endsWith('/commits/main%2Ffeature')) {
            return (status: 200, body: _other);
          }
          return (status: 404, body: '');
        }
        return url.path == '/o/r/$_other/lib/euler.isn'
            ? (status: 200, body: 'euler: 1\n')
            : (status: 404, body: '');
      }

      final resolver = RepositoryResolver(fetch: fetch, cache: MemoryImportCache());
      final (file, content) = await resolver.resolve(parseRepositoryLink(
        Uri.parse('https://github.com/o/r/blob/main/feature/lib/euler.isn'),
      )!);
      expect(formatPinned(file), 'o/r/lib/euler.isn@$_other');
      expect(content, 'euler: 1\n');
    });

    test('report not found, rate limits and updates without applying them', () async {
      Future<FetchResponse> fetch(Uri url, {Map<String, String> headers = const {}}) async {
        if (url.path.contains('limited')) return (status: 403, body: '');
        if (url.path.endsWith('/commits')) {
          return (status: 200, body: jsonEncode([{'sha': _other}]));
        }
        return (status: 404, body: '');
      }

      final resolver = RepositoryResolver(fetch: fetch, cache: MemoryImportCache());
      await expectLater(
        resolver.resolve(parseRepositoryLink(Uri.parse('o/r/a.isn@$_sha'))!),
        throwsA(_issue(IntakeProblem.notFound)),
      );
      await expectLater(
        resolver.resolve(parseRepositoryLink(Uri.parse('o/limited/a.isn@$_sha'))!),
        throwsA(_issue(IntakeProblem.rateLimited)),
      );
      final update = await resolver.updateFor(PinnedRepositoryFile('o', 'r', 'a.isn', _sha));
      expect(update?.sha, _other);
      expect(
        await resolver.updateFor(PinnedRepositoryFile('o', 'r', 'a.isn', _other)),
        isNull,
      );
    });
  });

  test('themes are data only, keep reduced motion and are contrast-checked', () {
    final good = checkTheme('t.json', jsonEncode({
      'global': {
        'surface': {'ground': '#0F0F0E'},
        'ink': {'1': '#E8E4DC'},
      },
    }));
    expect(good.where((d) => d.severity == DiagnosticSeverity.error), isEmpty);
    expect(good.single.code, 'theme-contrast');

    final bad = checkTheme('t.json', jsonEncode({
      'global': {
        'surface': {'ground': '#777777'},
        'ink': {'1': '@ink.2', '2': '#808080'},
        'font': {'ui': 'https://fonts.example/x.woff2'},
      },
      'motion': {'reduced': {'mode': 'none'}},
    }));
    expect(bad.map((d) => d.code), containsAll([
      'theme-not-data',
      'theme-reduced-motion',
      'theme-contrast',
    ]));
    expect(
      bad.firstWhere((d) => d.code == 'theme-contrast').severity,
      DiagnosticSeverity.warning,
    );
    expect(checkTheme('t.json', 'x: 1').single.code, 'theme-not-json');
  });

  test('changedLines shows only what differs', () {
    final (removed, added) = changedLines('a\nb\nc\n', 'a\nB\nc\n');
    expect(removed, ['b']);
    expect(added, ['B']);
  });
}
