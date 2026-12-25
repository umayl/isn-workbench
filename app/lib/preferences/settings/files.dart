/// Opening and saving the small JSON files Settings exchanges: themes,
/// keymaps and whole preference files. On the web, saving copies to the
/// clipboard instead.
library;

import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const jsonFiles = XTypeGroup(
  label: 'JSON',
  extensions: ['json'],
  mimeTypes: ['application/json'],
  uniformTypeIdentifiers: ['public.json'],
);

String fileNameFor(String name) =>
    '${name.trim().replaceAll(RegExp(r'[^\w-]+'), '-')}.json';

/// Saves [text] and returns what happened, or null if the person cancelled.
Future<String?> saveJsonText(String suggestedName, String text) async {
  if (kIsWeb) {
    await Clipboard.setData(ClipboardData(text: text));
    return 'Copied to the clipboard';
  }
  final location = await getSaveLocation(
    acceptedTypeGroups: const [jsonFiles],
    suggestedName: suggestedName,
  );
  if (location == null) return null;
  await XFile.fromData(
    utf8.encode(text),
    mimeType: 'application/json',
    name: suggestedName,
  ).saveTo(location.path);
  return 'Saved to ${location.path}';
}

/// The chosen file's text, or null if the person cancelled.
Future<String?> openJsonText() async {
  final file = await openFile(acceptedTypeGroups: const [jsonFiles]);
  return file?.readAsString();
}
