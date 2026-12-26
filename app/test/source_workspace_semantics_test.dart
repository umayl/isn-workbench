import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/editor/editor_theme.dart';
import 'package:isn_workbench/editor/source_controller.dart';
import 'package:isn_workbench/editor/source_semantics.dart';
import 'package:isn_workbench/orbit_theme.dart';
import 'package:isn_workbench/preferences/theme_document.dart';
import 'package:isn_workbench/shell/source_workspace.dart';

import 'study/support.dart';

final class _Pending implements SourceSemantics {
  final sources = <String>[];
  final responses = <Completer<SourceSemanticsResult?>>[];

  @override
  Future<SourceSemanticsResult?> resolve(String source) {
    sources.add(source);
    final response = Completer<SourceSemanticsResult?>();
    responses.add(response);
    return response.future;
  }

  void complete(int index, String source) => responses[index].complete((
    source: source,
    spans: [(start: 0, end: 1, kind: 'anchor', modifiers: <String>[])],
  ));
}

void main() {
  testWidgets('source uses the core kinds and existing notation roles', (
    tester,
  ) async {
    const source =
        'sqrt(x_t) { [=>]: x }\n'
        'use() { [=>]: sqrt(1) + sqrt + undefined + wind }\n'
        's() { [0_t => 10_t]: inf · 2, [0_t => 10_t]: undefined }\n';
    final result = await tester.runAsync(() async {
      final core = await IsnCore.open(module: nativeBridge());
      try {
        return await CoreTokenSemantics(core).resolve(source);
      } finally {
        await core.close();
      }
    });
    expect(result, isNotNull);
    final tokens = result!.spans;
    SemanticSpan token(String spelling, String kind, {bool? declaration}) =>
        tokens.firstWhere(
          (span) =>
              source.substring(span.start, span.end) == spelling &&
              span.kind == kind &&
              (declaration == null ||
                  span.modifiers.contains('declaration') == declaration),
        );
    final call = token('sqrt', 'stream', declaration: false);
    final callAndReference = tokens.where(
      (span) =>
          source.substring(span.start, span.end) == 'sqrt' &&
          span.kind == 'stream' &&
          !span.modifiers.contains('declaration'),
    );
    expect(callAndReference, hasLength(2));
    final number = token('0', 'number');
    final punctuation = token('[', 'operator');
    final keyword = token('inf', 'keyword');
    final undefined = token('undefined', 'undefined');
    final dot = token('·', 'operator');
    final free = token('wind', 'freeName');
    expect(number.modifiers, contains('neverWins'));
    expect(punctuation.modifiers, contains('neverWins'));
    expect(keyword.modifiers, contains('neverWins'));

    final document =
        ThemeDocument.parse(File('assets/theme/b-dark.json').readAsStringSync())
            .withValue('global.line.hair', '@line.cursor')
            .withValue('regions.notation.ink', '#112233')
            .withValue('regions.notation.name', '#223344')
            .withValue('regions.notation.key', '#334455')
            .withValue('regions.notation.number', '#445566')
            .withValue('regions.notation.punct', '#556677')
            .withValue('regions.notation.lit', '#667788');
    final palette = OrbitTheme(document);
    final provider = _Pending();
    final focus = FocusNode();
    addTearDown(focus.dispose);
    const model = (
      study: 'test',
      id: 1,
      source: source,
      inputs: <String, String>{},
      imports: <ImportArtifact>[],
    );
    const view = (
      id: 'test',
      label: 'test',
      source: '',
      query: '',
      spread: null,
      origin: null,
      acceptedBindings: null,
    );
    const coordinate = (key: '0', display: '0', number: 0.0);
    const state = (
      displayed: (model: model, view: view, coordinate: coordinate),
      draft: (
        base: 1,
        generation: 1,
        source: source,
        diagnostics: <StudyDiagnostic>[],
      ),
      selected: coordinate,
      frame: null,
      trail: (cursor: 'root', nodes: <TrailId, TrailNode>{}),
      staleMarks: <String>{},
      preview: null,
      orbitOffer: null,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceWorkspace(
            state: state,
            palette: palette,
            focusNode: focus,
            semantics: provider,
            semanticsPause: Duration.zero,
            onEdit: (_) {},
            onUndo: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(provider.sources, [source]);
    provider.responses.single.complete(result);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    final rendered = field.controller!.buildTextSpan(
      context: tester.element(find.byType(TextField)),
      style: field.style,
      withComposing: false,
    );
    expect(rendered.toPlainText(), source);
    TextStyle? styleAt(TextSpan output, int position) {
      var offset = 0;
      for (final child in output.children!.cast<TextSpan>()) {
        final end = offset + child.toPlainText().length;
        if (position >= offset && position < end) return child.style;
        offset = end;
      }
      fail('No rendered span at $position');
    }

    Color role(String name) =>
        palette.workbench.colour('regions.notation.$name');
    TextStyle? workspaceStyle(SemanticSpan span) =>
        styleAt(rendered, span.start);
    expect(workspaceStyle(call)?.color, role('name'));
    expect(workspaceStyle(callAndReference.last)?.color, role('name'));
    expect(
      workspaceStyle(token('sqrt', 'stream', declaration: true))
          ?.fontVariations,
      EditorTheme.heavy,
    );
    expect(workspaceStyle(number)?.color, role('number'));
    expect(workspaceStyle(punctuation)?.color, role('punct'));
    expect(workspaceStyle(keyword)?.color, role('lit'));
    expect(workspaceStyle(undefined)?.color, role('lit'));
    expect(workspaceStyle(free)?.color, role('ink'));
    expect(workspaceStyle(dot)?.color, role('ink'));
    expect(workspaceStyle(dot)?.fontVariations, EditorTheme.heavy);
    expect(styleAt(rendered, source.indexOf('sqrt(1)') + 5)?.color, isNull);

    final controller = SourceController(
      text: source,
      theme: EditorTheme.fromTokens(
        document.withValue('global.line.hair', 1.0).toJson(),
      ),
    )..semantics = result;
    addTearDown(controller.dispose);
    final standalone = controller.buildTextSpan(
      context: tester.element(find.byType(TextField)),
      withComposing: false,
    );
    expect(standalone.toPlainText(), source);
    for (final span in [
      call,
      callAndReference.last,
      number,
      punctuation,
      keyword,
      undefined,
      free,
      dot,
    ]) {
      expect(
        styleAt(standalone, span.start)?.color,
        workspaceStyle(span)?.color,
      );
    }
    expect(styleAt(standalone, dot.start)?.fontVariations, EditorTheme.heavy);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scheme in ['dark', 'light']) {
    testWidgets('$scheme source rejects stale tokens and retains diagnostics', (
      tester,
    ) async {
      final document = ThemeDocument.parse(
        File('assets/theme/b-$scheme.json').readAsStringSync(),
      ).withValue('global.line.hair', '@line.cursor');
      final palette = OrbitTheme(document);
      final provider = _Pending();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      const model = (
        study: 'test',
        id: 1,
        source: 'x',
        inputs: <String, String>{},
        imports: <ImportArtifact>[],
      );
      const view = (
        id: 'test',
        label: 'test',
        source: '',
        query: '',
        spread: null,
        origin: null,
        acceptedBindings: null,
      );
      const coordinate = (key: '0', display: '0', number: 0.0);
      const state = (
        displayed: (model: model, view: view, coordinate: coordinate),
        draft: (
          base: 1,
          generation: 1,
          source: 'x',
          diagnostics: <StudyDiagnostic>[
            (
              fixes: <DiagnosticFix>[],
              severity: DiagnosticSeverity.error,
              code: 'test',
              message: 'problem',
              range: (document: 'draft', start: 0, end: 1),
            ),
          ],
        ),
        selected: coordinate,
        frame: null,
        trail: (cursor: 'root', nodes: <TrailId, TrailNode>{}),
        staleMarks: <String>{},
        preview: null,
        orbitOffer: null,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SourceWorkspace(
              state: state,
              palette: palette,
              focusNode: focus,
              semantics: provider,
              semanticsPause: Duration.zero,
              onEdit: (_) {},
              onUndo: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(provider.sources, ['x']);
      final field = tester.widget<TextField>(find.byType(TextField));
      final controller = field.controller!;
      await tester.enterText(find.byType(TextField), 'y');
      await tester.pump(const Duration(milliseconds: 1));
      expect(provider.sources, ['x', 'y']);
      provider.complete(0, 'x');
      await tester.pump();
      TextSpan run() =>
          controller
                  .buildTextSpan(
                    context: tester.element(find.byType(TextField)),
                    style: field.style,
                    withComposing: false,
                  )
                  .children!
                  .first
              as TextSpan;
      expect(run().style?.color, isNull);
      provider.complete(1, 'y');
      await tester.pump();
      expect(
        run().style?.color,
        palette.workbench.colour('regions.notation.name'),
      );
      expect(run().style?.decorationStyle, TextDecorationStyle.wavy);
      expect(controller.text, 'y');
      expect(controller.selection.extentOffset, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
