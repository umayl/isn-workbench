import 'dart:convert';

import '../contracts/workbench.dart';
import 'fetch.dart';
import 'intake_issue.dart';
import 'manifest.dart';

final _sha = RegExp(r'^[0-9a-f]{40}$');

/// A pasted link before resolution: the ref may be a branch, a tag or a commit, and when the
/// ref itself contains `/` the split between ref and path is only known once GitHub answers.
typedef RepositoryLink = ({String owner, String repository, List<String> rest});

/// Reads `https://github.com/o/r/blob/<ref>/<path>`, `https://raw.githubusercontent.com/o/r/<ref>/<path>`
/// or a manifest entry `o/r/path@commit`. Returns `null` for anything else.
RepositoryLink? parseRepositoryLink(Uri link) {
  if (!link.hasScheme && !link.hasAuthority) {
    final pinned = parsePinned(Uri.decodeFull(link.toString()));
    if (pinned == null) return null;
    return (
      owner: pinned.owner,
      repository: pinned.repository,
      rest: [pinned.sha, ...pinned.path.split('/')],
    );
  }
  if (link.scheme != 'https' && link.scheme != 'http') return null;
  final segments = link.pathSegments.where((s) => s.isNotEmpty).toList();
  switch (link.host) {
    case 'github.com' || 'www.github.com':
      if (segments.length < 5) return null;
      if (segments[2] == 'tree') {
        throw const IntakeIssue(
          IntakeProblem.wrongKind,
          'This link is a folder. Link one file; its destination takes a file.',
        );
      }
      if (segments[2] != 'blob' && segments[2] != 'raw') return null;
      return (
        owner: segments[0],
        repository: segments[1],
        rest: segments.sublist(3),
      );
    case 'raw.githubusercontent.com':
      if (segments.length < 4) return null;
      return (
        owner: segments[0],
        repository: segments[1],
        rest: segments.sublist(2),
      );
  }
  return null;
}

/// Resolves links to a pinned commit and fetches exact file contents, caching them.
///
/// Nothing is sent anywhere except the GitHub reads needed to resolve and fetch (§75 B).
final class RepositoryResolver {
  RepositoryResolver({
    required this.fetch,
    required this.cache,
    Uri? api,
    Uri? raw,
  }) : api = api ?? Uri.parse('https://api.github.com/'),
       raw = raw ?? Uri.parse('https://raw.githubusercontent.com/');

  final Fetch fetch;
  final ImportCache cache;
  final Uri api;
  final Uri raw;

  /// Pins [link] to a commit and returns the file with its exact contents.
  Future<(PinnedRepositoryFile, String)> resolve(RepositoryLink link) async {
    final rest = link.rest;
    if (_sha.hasMatch(rest.first)) {
      final file = PinnedRepositoryFile(
        link.owner,
        link.repository,
        rest.skip(1).join('/'),
        rest.first,
      );
      return (file, await contents(file));
    }
    // A branch may contain `/`: try the shortest ref first, as GitHub's own URLs are ambiguous.
    IntakeIssue? missingFile;
    for (var split = 1; split < rest.length; split++) {
      final ref = rest.take(split).join('/');
      final sha = await _commitOf(link.owner, link.repository, ref);
      if (sha == null) continue;
      final file = PinnedRepositoryFile(
        link.owner,
        link.repository,
        rest.skip(split).join('/'),
        sha,
      );
      try {
        return (file, await contents(file));
      } on IntakeIssue catch (issue) {
        if (issue.problem != IntakeProblem.notFound) rethrow;
        missingFile = issue;
      }
    }
    if (missingFile != null) throw missingFile;
    throw IntakeIssue(
      IntakeProblem.notFound,
      'No branch, tag or commit of ${link.owner}/${link.repository} matches this link.',
    );
  }

  /// The exact contents of [file]: the cached copy, otherwise fetched and cached.
  Future<String> contents(PinnedRepositoryFile file) async {
    final key = formatPinned(file);
    if (await cache.read(key) case final cached?) return cached;
    final url = raw.resolve(
      [
        file.owner,
        file.repository,
        file.sha,
        ...file.path.split('/'),
      ].map(Uri.encodeComponent).join('/'),
    );
    final FetchResponse response;
    try {
      response = await fetch(url);
    } on FetchOffline {
      throw IntakeIssue(
        IntakeProblem.offline,
        'Offline, and $key is not cached. Offline, only exact cached revisions open.',
      );
    }
    _expectOk(response, key);
    if (response.body.contains('\u0000')) {
      throw IntakeIssue(IntakeProblem.wrongKind, '$key is not text.');
    }
    await cache.write(key, response.body);
    return response.body;
  }

  /// The newest commit touching [file]'s path on the repository's default branch, if it is not
  /// the pinned one. An update is only ever offered, never applied (§75 F).
  Future<PinnedRepositoryFile?> updateFor(PinnedRepositoryFile file) async {
    final url = api
        .resolve('repos/${file.owner}/${file.repository}/commits')
        .replace(queryParameters: {'path': file.path, 'per_page': '1'});
    final FetchResponse response;
    try {
      response = await fetch(
        url,
        headers: const {'Accept': 'application/vnd.github+json'},
      );
    } on FetchOffline {
      throw const IntakeIssue(
        IntakeProblem.offline,
        'Offline: cannot check for updates.',
      );
    }
    _expectOk(response, formatPinned(file));
    final commits = jsonDecode(response.body);
    if (commits is! List || commits.isEmpty) return null;
    final sha = (commits.first as Map)['sha'];
    if (sha is! String || !_sha.hasMatch(sha) || sha == file.sha) return null;
    return PinnedRepositoryFile(file.owner, file.repository, file.path, sha);
  }

  Future<String?> _commitOf(String owner, String repository, String ref) async {
    final url = api.resolve(
      'repos/${Uri.encodeComponent(owner)}/${Uri.encodeComponent(repository)}'
      '/commits/${Uri.encodeComponent(ref)}',
    );
    final FetchResponse response;
    try {
      response = await fetch(
        url,
        headers: const {'Accept': 'application/vnd.github.sha'},
      );
    } on FetchOffline {
      throw IntakeIssue(
        IntakeProblem.offline,
        'Offline: `$ref` of $owner/$repository cannot be pinned to a commit. '
        'Offline, only links that name an exact cached commit open.',
      );
    }
    if (response.status == 404 || response.status == 422) return null;
    _expectOk(response, '$owner/$repository@$ref');
    final sha = response.body.trim();
    return _sha.hasMatch(sha) ? sha : null;
  }

  static void _expectOk(FetchResponse response, String what) {
    switch (response.status) {
      case >= 200 && < 300:
        return;
      case 404:
        throw IntakeIssue(
          IntakeProblem.notFound,
          '$what was not found, or is private.',
        );
      case 403 || 429:
        throw const IntakeIssue(
          IntakeProblem.rateLimited,
          'GitHub is refusing requests for now (its unauthenticated rate limit). '
          'Try again later; cached revisions still open.',
        );
      default:
        throw IntakeIssue(
          IntakeProblem.unreadable,
          'GitHub answered ${response.status} for $what.',
        );
    }
  }
}
