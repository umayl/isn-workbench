import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/orbit_theme.dart';
import 'package:isn_workbench/shell/source_workspace.dart';

void main() {
  testWidgets('wide source stays readable and scrolls without wrapping', (
    tester,
  ) async {
    final palette = await OrbitTheme.load(Brightness.dark);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final source = 'first\n${'x' * 100}\nlast';
    final state = (
      displayed: initialStudy,
      draft: (
        base: 1,
        generation: 0,
        source: source,
        diagnostics: <StudyDiagnostic>[],
      ),
      selected: initialStudy.coordinate,
      frame: null,
      trail: (cursor: 'initial', nodes: <String, TrailNode>{}),
      staleMarks: <String>{},
      preview: null,
      orbitOffer: null,
    );
    Widget subject(bool unwrapped) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 300,
          height: 200,
          child: SourceWorkspace(
            state: state,
            palette: palette,
            focusNode: focus,
            onEdit: (_) {},
            onUndo: () {},
            unwrapped: unwrapped,
          ),
        ),
      ),
    );
    await tester.pumpWidget(subject(true));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.style!.fontSize, palette.notationSize);
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    double lineBottom(int offset) => editable
        .getEndpointsForSelection(TextSelection.collapsed(offset: offset))
        .first
        .point
        .dy;
    final second = source.indexOf('\n') + 1;
    final third = source.lastIndexOf('\n') + 1;
    expect(
      lineBottom(third) - lineBottom(second),
      closeTo(editable.preferredLineHeight, .1),
    );
    final horizontal = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    final scrollRect = tester.getRect(find.byType(SingleChildScrollView));
    await tester.tapAt(scrollRect.topLeft + const Offset(30, 30));
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: source,
        selection: TextSelection.collapsed(offset: third - 2),
      ),
    );
    await tester.pumpAndSettle();
    expect(horizontal.controller!.offset, greaterThan(0));
    horizontal.controller!.jumpTo(0);
    await tester.pump();
    await tester.dragFrom(
      Offset(scrollRect.left + 100, scrollRect.bottom - 5),
      const Offset(-100, 0),
    );
    await tester.pumpAndSettle();
    expect(horizontal.controller!.offset, greaterThan(0));
    horizontal.controller!.jumpTo(0);
    await tester.pump();
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: scrollRect.center,
        scrollDelta: const Offset(100, 0),
      ),
    );
    await tester.pumpAndSettle();
    expect(horizontal.controller!.offset, greaterThan(0));

    await tester.pumpWidget(subject(false));
    final compactEditable = tester
        .state<EditableTextState>(find.byType(EditableText))
        .renderEditable;
    double compactBottom(int offset) => compactEditable
        .getEndpointsForSelection(TextSelection.collapsed(offset: offset))
        .first
        .point
        .dy;
    expect(
      compactBottom(third) - compactBottom(second),
      greaterThan(compactEditable.preferredLineHeight * 1.5),
    );
  });
}
