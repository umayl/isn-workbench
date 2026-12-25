/// "Export as" an image of the canvas at t: PNG of what the canvas draws, at the device's pixel
/// scale, and SVG written from the scene's marks.
library;

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../contracts/workbench.dart';

/// One exported file.
typedef ImageFile = ({String name, String mimeType, Uint8List bytes});

/// `<study>-<view>-t<key>`, safe as a file name on every platform.
String imageStem(TrailContext context) {
  final raw =
      '${context.model.study}-${context.view.id}-t${context.coordinate.key}';
  final stem = raw
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\s]'), '-')
      .replaceAll(RegExp(r'^[.\-]+|[.\-]+$'), '');
  return stem.isEmpty ? 'canvas' : stem;
}

/// The canvas as drawn, from the [RepaintBoundary] around it, at [pixelRatio] (the device's, by
/// default `MediaQuery.devicePixelRatioOf`). The camera's zoom is included: this is what is seen.
Future<ImageFile> exportCanvasPng(
  RenderRepaintBoundary boundary,
  TrailContext context, {
  required double pixelRatio,
}) async {
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return (
      name: '${imageStem(context)}.png',
      mimeType: 'image/png',
      bytes: data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
}

/// The scene of [frame] as SVG, fitted to [size] at one scale on both axes, without the camera.
/// Positions are the scene's own; an absent position is drawn at the centre of its axis, and a
/// mark with no fill uses [ink]. Text marks keep their text exactly.
ImageFile exportSceneSvg(
  ReadFrame frame, {
  Size size = const Size(800, 600),
  String ink = '#E6E8EF',
  String? background,
  double inset = 24,
  double dot = 4,
}) {
  final marks = [
    for (final mark in frame.marks)
      if (mark.drawn) mark,
  ];
  double? low(String a, String b) => _extreme(marks, a, b, (x, y) => x < y);
  double? high(String a, String b) => _extreme(marks, a, b, (x, y) => x > y);
  final x0 = low('x', 'x2'), x1 = high('x', 'x2');
  final y0 = low('y', 'y2'), y1 = high('y', 'y2');
  final scales = [
    if (x0 != null && x1! > x0) (size.width - 2 * inset) / (x1 - x0),
    if (y0 != null && y1! > y0) (size.height - 2 * inset) / (y1 - y0),
  ];
  final scale = scales.isEmpty ? 1.0 : scales.reduce((a, b) => a < b ? a : b);
  final cx = x0 == null ? 0.0 : (x0 + x1!) / 2;
  final cy = y0 == null ? 0.0 : (y0 + y1!) / 2;
  String px(double? x) =>
      _number(size.width / 2 + (x == null ? 0 : (x - cx) * scale));
  String py(double? y) =>
      _number(size.height / 2 - (y == null ? 0 : (y - cy) * scale));

  final out = StringBuffer()
    ..writeln(
      '<svg xmlns="http://www.w3.org/2000/svg" '
      'width="${_number(size.width)}" height="${_number(size.height)}" '
      'viewBox="0 0 ${_number(size.width)} ${_number(size.height)}">',
    );
  final context = frame.request.context;
  out.writeln(
    '  <title>${_escape('${context.view.label} at t = ${context.coordinate.display}')}</title>',
  );
  if (background != null) {
    out.writeln('  <rect width="100%" height="100%" fill="$background"/>');
  }
  for (final mark in marks) {
    final colour = switch (mark.fill) {
      (:final r, :final g, :final b) => _hex(r, g, b),
      null => ink,
    };
    final x = mark.positions['x'], y = mark.positions['y'];
    final id = 'id="${_escape(mark.id)}"';
    switch (mark.kind) {
      case MarkKind.line:
        out.writeln(
          '  <line $id x1="${px(x)}" y1="${py(y)}" '
          'x2="${px(mark.positions['x2'])}" y2="${py(mark.positions['y2'])}" '
          'stroke="$colour" stroke-width="1.5"/>',
        );
      case MarkKind.text:
        out.writeln(
          '  <text $id x="${px(x)}" y="${py(y)}" fill="$colour" '
          'font-family="Victor Mono, monospace" font-size="13" '
          'style="font-variant-ligatures: none">${_escape(mark.text ?? '')}</text>',
        );
      case MarkKind.dot || null:
        out.writeln(
          '  <circle $id cx="${px(x)}" cy="${py(y)}" '
          'r="${_number(mark.size ?? dot)}" fill="$colour"/>',
        );
    }
  }
  out.writeln('</svg>');
  return (
    name: '${imageStem(context)}.svg',
    mimeType: 'image/svg+xml',
    bytes: utf8.encode(out.toString()),
  );
}

double? _extreme(
  List<SceneMark> marks,
  String a,
  String b,
  bool Function(double, double) better,
) {
  double? best;
  for (final mark in marks) {
    for (final axis in [a, b]) {
      final value = mark.positions[axis];
      if (value == null || !value.isFinite) continue;
      if (best == null || better(value, best)) best = value;
    }
  }
  return best;
}

String _number(double value) {
  final fixed = value.toStringAsFixed(2);
  return fixed.contains('.')
      ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
      : fixed;
}

String _hex(double r, double g, double b) {
  String channel(double value) =>
      (value.clamp(0, 1) * 255).round().toRadixString(16).padLeft(2, '0');
  return '#${channel(r)}${channel(g)}${channel(b)}';
}

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
