import '../contracts/workbench.dart';

/// The project manifest: the study's imports, one `owner/repo/path@commit` per line, in layer
/// order (design record §66). ISN itself has no import syntax. Blank lines and lines starting
/// with `#` are ignored. The commit is the full 40-hex SHA, so a manifest never names a moving
/// branch.
const manifestFileName = 'isn.manifest';

final _sha = RegExp(r'^[0-9a-f]{40}$');

typedef ManifestEntry = ({PinnedRepositoryFile file, SourceRange range});

typedef Manifest = ({
  String document,
  List<ManifestEntry> entries,
  List<StudyDiagnostic> diagnostics,
});

/// Parses [text], named [document]. Each problem is a diagnostic at its line; nothing is
/// guessed, so a short commit or a missing path is an error rather than resolved.
Manifest parseManifest(String document, String text) {
  final entries = <ManifestEntry>[];
  final diagnostics = <StudyDiagnostic>[];
  final seen = <String, SourceRange>{};
  var at = 0;
  for (final raw in text.split('\n')) {
    final lineStart = at;
    at += raw.length + 1;
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final start = lineStart + line.indexOf(trimmed);
    final range = (document: document, start: start, end: start + trimmed.length);
    void error(String code, String message) => diagnostics.add((
      severity: DiagnosticSeverity.error,
      code: code,
      message: message,
      range: range,
    ));
    final file = parsePinned(trimmed);
    if (file == null) {
      final commit = trimmed.contains('@')
          ? trimmed.substring(trimmed.lastIndexOf('@') + 1)
          : null;
      if (commit != null && !_sha.hasMatch(commit)) {
        error(
          'manifest-unpinned',
          '`$trimmed` must pin a full 40-character commit, not `$commit`',
        );
      } else {
        error(
          'manifest-entry',
          '`$trimmed` is not owner/repo/path@commit',
        );
      }
      continue;
    }
    final key = '${file.owner}/${file.repository}/${file.path}';
    if (seen[key] case final first?) {
      diagnostics.add((
        severity: DiagnosticSeverity.error,
        code: 'manifest-repeated',
        message:
            '`$key` is listed twice; one file is one layer '
            '(first at offset ${first.start})',
        range: range,
      ));
      continue;
    }
    seen[key] = range;
    entries.add((file: file, range: range));
  }
  return (
    document: document,
    entries: List.unmodifiable(entries),
    diagnostics: List.unmodifiable(diagnostics),
  );
}

/// `owner/repo/path@commit`, or `null` if [text] is not exactly that.
PinnedRepositoryFile? parsePinned(String text) {
  final at = text.lastIndexOf('@');
  if (at < 0) return null;
  final commit = text.substring(at + 1);
  final parts = text.substring(0, at).split('/');
  if (!_sha.hasMatch(commit) ||
      parts.length < 3 ||
      parts.any((p) => p.isEmpty || p == '.' || p == '..' || p.trim() != p)) {
    return null;
  }
  return PinnedRepositoryFile(
    parts[0],
    parts[1],
    parts.sublist(2).join('/'),
    commit,
  );
}

String formatPinned(PinnedRepositoryFile file) =>
    '${file.owner}/${file.repository}/${file.path}@${file.sha}';

/// The manifest for [imports]: their pinned library layers, in order. Local files are not listed:
/// they join the study's own source (§75 B).
String formatManifest(Iterable<ImportArtifact> imports) => [
  for (final artifact in imports)
    if (artifact.destination == ImportDestination.library &&
        artifact.source is PinnedRepositoryFile)
      '${formatPinned(artifact.source as PinnedRepositoryFile)}\n',
].join();

/// The document name of an import in diagnostics and provenance.
String documentOf(ImportSource source) => switch (source) {
  PinnedRepositoryFile() => formatPinned(source),
  LocalImportFile(:final name, :final contentId) => '$name ($contentId)',
};

bool sameSource(ImportSource a, ImportSource b) => switch ((a, b)) {
  (PinnedRepositoryFile a, PinnedRepositoryFile b) =>
    a.owner == b.owner &&
        a.repository == b.repository &&
        a.path == b.path &&
        a.sha == b.sha,
  (LocalImportFile a, LocalImportFile b) =>
    a.name == b.name && a.contentId == b.contentId,
  _ => false,
};
