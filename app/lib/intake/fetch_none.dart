import 'fetch.dart';

Future<FetchResponse> fetchPlatform(
  Uri url, {
  Map<String, String> headers = const {},
}) => throw const FetchOffline('This platform has no network access.');

ImportCache platformCache(String? directory) => MemoryImportCache();
