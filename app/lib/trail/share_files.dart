import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

const _isnFiles = XTypeGroup(
  label: 'ISN',
  extensions: ['isn'],
  mimeTypes: ['text/plain'],
);

/// Returns null on cancel. Browser saves are downloads, not clipboard copies.
Future<String?> saveIsnFile(String name, String text) async {
  final file = XFile.fromData(
    utf8.encode(text),
    mimeType: 'text/plain',
    name: name,
  );
  if (kIsWeb) {
    await file.saveTo(name);
    return 'Downloaded $name';
  }
  final location = await getSaveLocation(
    acceptedTypeGroups: const [_isnFiles],
    suggestedName: name,
  );
  if (location == null) return null;
  await file.saveTo(location.path);
  return 'Saved to ${location.path}';
}

Future<({String name, String text})?> openIsnFile() async {
  final file = await openFile(acceptedTypeGroups: const [_isnFiles]);
  return file == null
      ? null
      : (name: file.name, text: await file.readAsString());
}
