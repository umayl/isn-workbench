import 'dart:math' as math;

import 'package:flutter/material.dart';

class OrbitGlyph extends CustomPainter {
  const OrbitGlyph(this.color, this.scale);

  final Color color;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawArc(
      Rect.fromLTWH(0, 0.5 * scale, size.width, size.width),
      math.pi,
      math.pi,
      false,
      Paint()
        ..color = color
        ..strokeWidth = scale
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(OrbitGlyph old) =>
      color != old.color || scale != old.scale;
}
