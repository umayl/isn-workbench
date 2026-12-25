import 'dart:convert';
import 'dart:io';

import 'content_id.dart';
import 'fetch.dart';

Future<FetchResponse> fetchPlatform(
  Uri url, {
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient()..userAgent = 'isn-workbench';
  try {
    final request = await client.getUrl(url);
    headers.forEach(request.headers.set);
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    return (status: response.statusCode, body: body);
  } on SocketException catch (error) {
    throw FetchOffline(error.message);
  } on HandshakeException catch (error) {
    throw FetchOffline(error.message);
  } on HttpException catch (error) {
    throw FetchOffline(error.message);
  } finally {
    client.close();
  }
}

ImportCache platformCache(String? directory) {
  if (directory == null) {
    throw ArgumentError.notNull('directory');
  }
  return _DirectoryCache(Directory(directory));
}

final class _DirectoryCache implements ImportCache {
  _DirectoryCache(this.root);

  final Directory root;

  File _file(String key) =>
      File('${root.path}${Platform.pathSeparator}${contentIdOf(key).substring(7)}');

  @override
  Future<String?> read(String key) async {
    final file = _file(key);
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    final newline = text.indexOf('\n');
    // The first line repeats the key, so a hash collision could never return another file.
    if (newline < 0 || text.substring(0, newline) != key) return null;
    return text.substring(newline + 1);
  }

  @override
  Future<void> write(String key, String content) async {
    await root.create(recursive: true);
    await _file(key).writeAsString('$key\n$content', flush: true);
  }
}
