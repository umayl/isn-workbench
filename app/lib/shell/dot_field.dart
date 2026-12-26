import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

class DotField extends StatelessWidget {
  const DotField({super.key, required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(painter: _DotFieldPainter(color, radius)),
    ),
  );
}

class _DotFieldPainter extends CustomPainter {
  const _DotFieldPainter(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (radius <= 0) return;
    final scale = math
        .min(size.width / 1600, size.height / 1000)
        .clamp(0.65, 1.5);
    final step = 28 * scale;
    final columns = math.max(0, ((size.width - 2 * step) / step).floor() + 1);
    final rows = math.max(0, ((size.height - 2 * step) / step).floor() + 1);
    final points = Float32List(columns * rows * 2);
    var i = 0;
    for (var x = 0; x < columns; x++) {
      for (var y = 0; y < rows; y++) {
        points[i++] = (x + 1) * step;
        points[i++] = (y + 1) * step;
      }
    }
    canvas.drawRawPoints(
      PointMode.points,
      points,
      Paint()
        ..color = color
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2 * radius * scale,
    );
  }

  @override
  bool shouldRepaint(_DotFieldPainter old) =>
      color != old.color || radius != old.radius;
}
