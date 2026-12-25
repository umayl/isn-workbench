import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/views/image_export.dart';

SceneMark _mark(
  String id,
  Map<String, double> positions, {
  MarkKind kind = MarkKind.dot,
  String? text,
  ({double r, double g, double b})? fill,
}) => (
  id: id,
  kind: kind,
  drawn: true,
  positions: positions,
  size: null,
  fill: fill,
  text: text,
  provenance: (mark: null, channels: const {}, dependencies: null),
);

ReadFrame _frame(List<SceneMark> marks) => (
  request: (ticket: 1, context: initialStudy),
  marks: marks,
  readings: const <String, ReadingValue>{},
  diagnostics: const <StudyDiagnostic>[],
);

void main() {
  test('SVG is written from the scene, fitted, with exact text', () {
    final file = exportSceneSvg(
      _frame([
        _mark('a', {'x': 0, 'y': 0}),
        _mark('b', {'x': 10, 'y': 5}, fill: (r: 1, g: 0, b: 0.5)),
        _mark('c', {'x': 5}, kind: MarkKind.text, text: 'h < 2 & "x"'),
        (
          id: 'hidden',
          kind: MarkKind.dot,
          drawn: false,
          positions: const {'x': 1000, 'y': 1000},
          size: null,
          fill: null,
          text: null,
          provenance: (mark: null, channels: const {}, dependencies: null),
        ),
      ]),
      size: const Size(220, 120),
      inset: 10,
    );
    expect(file.name, 'falling-ball-orbit-t2.25.svg');
    expect(file.mimeType, 'image/svg+xml');
    final svg = utf8.decode(file.bytes);
    expect(svg, contains('<title>${orbitView.label} at t = 2.25</title>'));
    expect(svg, contains('<circle id="a" cx="10" cy="110" r="4"'));
    expect(
      svg,
      contains('<circle id="b" cx="210" cy="10" r="4" fill="#ff0080"/>'),
    );
    // Its y is absent, so it sits at the centre of y rather than at an invented value.
    expect(svg, contains('<text id="c" x="110" y="60"'));
    expect(svg, contains('>h &lt; 2 &amp; &quot;x&quot;</text>'));
    expect(svg, isNot(contains('hidden')));
  });

  testWidgets('PNG is the canvas as drawn, at the device scale', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: const SizedBox(
            width: 40,
            height: 30,
            child: ColoredBox(color: Color(0xFF1F44F0)),
          ),
        ),
      ),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final file = (await tester.runAsync(
      () => exportCanvasPng(boundary, initialStudy, pixelRatio: 2),
    ))!;
    expect(file.name, 'falling-ball-orbit-t2.25.png');
    expect(file.mimeType, 'image/png');
    final header = ByteData.sublistView(file.bytes);
    expect(file.bytes.sublist(1, 4), utf8.encode('PNG'));
    expect(header.getUint32(16), 80);
    expect(header.getUint32(20), 60);
  });
}
