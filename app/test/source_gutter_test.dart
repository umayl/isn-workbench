import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:isn_workbench/shell/source_gutter.dart';

void main() {
  const style = TextStyle(fontSize: 10, height: 1.5);

  testWidgets('logical line starts handle blank lines and Unicode', (
    tester,
  ) async {
    expect(sourceLineOffsets('a\n😀\n\n'), [0, 2, 5, 6]);
  });

  testWidgets('gutter follows edits and vertical scrolling', (tester) async {
    final text = TextEditingController(text: 'one\ntwo\nthree\nfour\nfive');
    final scroll = ScrollController();
    addTearDown(text.dispose);
    addTearDown(scroll.dispose);
    final boundary = GlobalKey();
    final editor = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 120,
              height: 55,
              child: Row(
                children: [
                  RepaintBoundary(
                    key: boundary,
                    child: SizedBox(
                      width: 30,
                      height: 55,
                      child: SourceGutter(
                        controller: text,
                        scroll: scroll,
                        editorKey: editor,
                        sourceStyle: style,
                        numberStyle: style.copyWith(color: Colors.black),
                      ),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      key: editor,
                      controller: text,
                      scrollController: scroll,
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      style: style,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 4),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    Future<List<int>> pixels() async => (await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;

    final before = await pixels();
    scroll.jumpTo(7);
    await tester.pump();
    expect(await pixels(), isNot(equals(before)));
    final scrolled = await pixels();
    text.text = 'a very long line that wraps several times\ntwo';
    await tester.pump();
    expect(await pixels(), isNot(equals(scrolled)));

    text.text = 'abcdefghijklmn\ntwo';
    await tester.pump();
    scroll.jumpTo(0);
    await tester.pump();
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    final gutter = boundary.currentContext!.findRenderObject()! as RenderBox;
    double bottom(int offset) => gutter
        .globalToLocal(
          editable.localToGlobal(
            editable
                .getEndpointsForSelection(
                  TextSelection.collapsed(offset: offset),
                )
                .first
                .point,
          ),
        )
        .dy;
    final first = bottom(0);
    final second = bottom(text.text.indexOf('\n') + 1);
    expect(second - first, greaterThan(editable.preferredLineHeight * 1.5));
    final image = await pixels();
    bool painted(double y) {
      final row = y.floor().clamp(0, 54);
      return List.generate(
        30,
        (x) => image[(row * 30 + x) * 4 + 3],
      ).any((alpha) => alpha > 0);
    }

    expect(painted(first - editable.preferredLineHeight / 2), isTrue);
    expect(painted(first + editable.preferredLineHeight / 2), isFalse);
    expect(painted(second - editable.preferredLineHeight / 2), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
