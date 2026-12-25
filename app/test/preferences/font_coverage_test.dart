import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Code points mapped by a TrueType font's Unicode cmap (format 4 or 12).
Set<int> mappedCodePoints(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var cmap = -1;
  for (var i = 0; i < data.getUint16(4); i++) {
    final record = 12 + i * 16;
    if (String.fromCharCodes(bytes, record, record + 4) == 'cmap') {
      cmap = data.getUint32(record + 8);
    }
  }
  final codes = <int>{};
  for (var i = 0; i < data.getUint16(cmap + 2); i++) {
    final table = cmap + data.getUint32(cmap + 4 + i * 8 + 4);
    switch (data.getUint16(table)) {
      case 4:
        final segments = data.getUint16(table + 6) ~/ 2;
        for (var s = 0; s < segments; s++) {
          final end = data.getUint16(table + 14 + s * 2);
          final start = data.getUint16(table + 16 + segments * 2 + s * 2);
          for (var c = start; c <= end && c != 0xFFFF; c++) {
            codes.add(c);
          }
        }
      case 12:
        for (var g = 0; g < data.getUint32(table + 12); g++) {
          final group = table + 16 + g * 12;
          for (var c = data.getUint32(group); c <= data.getUint32(group + 4); c++) {
            codes.add(c);
          }
        }
    }
  }
  return codes;
}

void main() {
  // On the web a missing glyph is fetched from fonts.gstatic.com, which the CSP blocks, so
  // each bundled font must draw every character the app writes (tool/subset_fonts.py).
  final used = <int>{0x2303, 0x2318, 0x2325, 0x21E7};
  for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
    if (file.path.endsWith('.dart')) {
      used.addAll(file.readAsStringSync().runes.where((c) => c > 0x7E));
    }
  }

  for (final font in Directory('assets/fonts').listSync().whereType<File>()) {
    if (!font.path.endsWith('.ttf')) continue;
    test('${font.uri.pathSegments.last} draws every character the app uses', () {
      final missing = used.difference(mappedCodePoints(font.readAsBytesSync()));
      expect(
        String.fromCharCodes(missing.toList()..sort()),
        isEmpty,
        reason: 'run python tool/subset_fonts.py',
      );
    });
  }
}
