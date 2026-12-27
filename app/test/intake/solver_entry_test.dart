import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/editor/source_semantics.dart';
import 'package:isn_workbench/orbit_theme.dart';
import 'package:isn_workbench/preferences/theme_document.dart';
import 'package:isn_workbench/shell/source_workspace.dart';

import 'support.dart';

class _NoSemantics implements SourceSemantics {
  @override
  Future<SourceSemanticsResult?> resolve(String source) async => null;
}

void main() {
  testWidgets('source selection opens solver for its exact revision range', (
    tester,
  ) async {
    const text = 'level: step(2, 1/2)\n';
    final context = contextOf(text);
    final state = (
      displayed: context,
      draft: (
        base: 1,
        generation: 1,
        source: text,
        diagnostics: const <StudyDiagnostic>[],
      ),
      selected: context.coordinate,
      frame: null,
      trail: (cursor: 'root', nodes: const <TrailId, TrailNode>{}),
      staleMarks: const <String>{},
      preview: null,
      orbitOffer: null,
    );
    final palette = OrbitTheme(
      ThemeDocument.parse(File('assets/theme/b-dark.json').readAsStringSync()),
    );
    final focus = FocusNode();
    addTearDown(focus.dispose);
    SourceRange? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceWorkspace(
            state: state,
            palette: palette,
            focusNode: focus,
            semantics: _NoSemantics(),
            onEdit: (_) {},
            onUndo: () {},
            onSolve: (range) => chosen = range,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    final field = tester.widget<TextField>(find.byType(TextField));
    final start = text.indexOf('step(');
    field.controller!.selection = TextSelection(
      baseOffset: start,
      extentOffset: text.indexOf(')', start) + 1,
    );
    await tester.pump();
    focus.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit ▾'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Solve with selected call…'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(chosen, (
      document: 'study:1',
      start: start,
      end: text.indexOf(')', start) + 1,
    ));
  });
}
