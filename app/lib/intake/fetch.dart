import 'fetch_none.dart'
    if (dart.library.js_interop) 'fetch_web.dart'
    if (dart.library.io) 'fetch_io.dart';

typedef FetchResponse = ({int status, String body});

/// The network could not be reached at all, as opposed to an HTTP status.
final class FetchOffline implements Exception {
  const FetchOffline(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// One GET. Throws [FetchOffline] when no response arrives.
typedef Fetch = Future<FetchResponse> Function(
  Uri url, {
  Map<String, String> headers,
});

/// The platform's GET: dart:io on the desktop, the browser's fetch on the web.
Fetch get platformFetch => fetchPlatform;

/// Exact copies of pinned files, keyed by `owner/repo/path@commit`. A pinned revision never
/// changes, so a hit is the file, and offline intake opens only what is here.
abstract interface class ImportCache {
  Future<String?> read(String key);
  Future<void> write(String key, String content);
}

final class MemoryImportCache implements ImportCache {
  final _entries = <String, String>{};

  @override
  Future<String?> read(String key) async => _entries[key];

  @override
  Future<void> write(String key, String content) async =>
      _entries[key] = content;
}

/// The platform's persistent cache: a directory on the desktop, local storage on the web.
/// On desktop, defaults to the user's workbench directory; ignored on the web.
ImportCache platformImportCache({String? directory}) =>
    platformCache(directory);
