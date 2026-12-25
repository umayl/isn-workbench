import 'dart:ui' show FontVariation;

import 'package:flutter/widgets.dart';

/// Preserve the source and its monospace advances, including in selections.
TextSpan notationSpan(String source) {
  final parts = source.split('·');
  if (parts.length == 1) return TextSpan(text: source);
  return TextSpan(
    children: [
      for (var i = 0; i < parts.length; i++) ...[
        if (i != 0)
          const TextSpan(
            text: '·',
            style: TextStyle(fontVariations: [FontVariation('wght', 700)]),
          ),
        if (parts[i].isNotEmpty) TextSpan(text: parts[i]),
      ],
    ],
  );
}
