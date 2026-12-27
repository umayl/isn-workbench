import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/intake/fetch.dart';
import 'package:isn_workbench/intake/github.dart';
import 'package:isn_workbench/intake/intake_issue.dart';

void main() {
  test('desktop cache survives resolver recreation and only opens exact revisions offline', () async {
    final directory = Directory('build/intake-cache-test');
    await directory.create(recursive: true);
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    const sha = '0123456789abcdef0123456789abcdef01234567';
    const other = 'fedcba9876543210fedcba9876543210fedcba98';
    final online = RepositoryResolver(
      fetch: (url, {headers = const {}}) async => (status: 200, body: 'x: 2\n'),
      cache: platformImportCache(directory: directory.path),
    );
    await online.resolve(parseRepositoryLink(Uri.parse('o/r/x.isn@$sha'))!);

    final offline = RepositoryResolver(
      fetch: (url, {headers = const {}}) async =>
          throw const FetchOffline('offline'),
      cache: platformImportCache(directory: directory.path),
    );
    final (file, source) = await offline.resolve(
      parseRepositoryLink(Uri.parse('o/r/x.isn@$sha'))!,
    );
    expect(file.sha, sha);
    expect(source, 'x: 2\n');
    await expectLater(
      offline.resolve(parseRepositoryLink(Uri.parse('o/r/x.isn@$other'))!),
      throwsA(
        isA<IntakeIssue>().having(
          (issue) => issue.problem,
          'problem',
          IntakeProblem.offline,
        ),
      ),
    );
  });
}
