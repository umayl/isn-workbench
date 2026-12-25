import 'dart:convert';
import 'dart:typed_data';

import '../contracts/workbench.dart';

/// A program saved as `.isn`: the revision's source exactly as typed.
typedef ProgramFile = ({String name, String mimeType, Uint8List bytes});

/// The program at the trail's current step, byte for byte as the user wrote
/// it: UTF-8 with no byte order mark added, line endings, tabs and either
/// spelling (`=>` or `⇒`, `_t` or `ₜ`) untouched.
ProgramFile exportProgram(ModelRevision revision) => (
  name: '${_fileStem(revision.study)}.isn',
  mimeType: 'text/plain; charset=utf-8',
  bytes: utf8.encode(revision.source),
);

String _fileStem(String study) {
  final stem = study
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '-')
      .replaceAll(RegExp(r'^[.\s]+|[.\s]+$'), '');
  return stem.isEmpty ? 'program' : stem;
}
