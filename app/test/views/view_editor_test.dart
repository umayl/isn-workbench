import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/study.dart';
import 'package:isn_workbench/views/registry.dart';
import 'package:isn_workbench/views/view_editor.dart';

import '../study/support.dart';

const _model = (
  study: 'ball',
  id: 1,
  source: 'height(position) {\n    [0ₜ ⇒ 5ₜ] : 10 - position,\n}\n',
  inputs: <String, String>{},
  imports: <ImportArtifact>[],
);

final _lanes = look(visnBuiltIns.first, _model, 'height', positionInput: true);

TrailContext get _displayed => (
  model: _model,
  view: _lanes,
  coordinate: (key: '2', display: '2', number: 2.0),
);

void main() {
  test('an edit is a new view named by its text, keeping the query', () {
    final edited = editedView(_lanes, '${_lanes.source}// mine\n');
    expect(edited.id, startsWith('edit:lanes:height#'));
    expect(edited.label, 'View: Lanes (edited)');
    expect(edited.query, _lanes.query);
    expect(editedView(_lanes, edited.source).id, edited.id);
    final again = editedView(edited, '${edited.source}// more\n');
    expect(again.id, isNot(edited.id));
    expect(again.id, startsWith('edit:lanes:height#'));
    expect(again.label, edited.label);
    expect(viewOrigin(_lanes), 'A copy of VISN views/lanes.isn @ 7885663');
    expect(viewOrigin(edited), 'Written in this study');
  });

  test('the core draws the edited text', () async {
    final engine = await IsnStudyEngine.open(
      module: nativeBridge(),
      queries: const {'height': 'height({coordinate})'},
    );
    addTearDown(engine.close);
    final edited = editedView(
      _lanes,
      _lanes.source
          .replaceFirst('gap: 1', 'gap: 1\nlift: 5')
          .replaceFirst('y: f(at) - row·gap,', 'y: f(at) - row·gap + lift,'),
    );
    final frame = await engine.read((
      ticket: 1,
      context: (model: _model, view: edited, coordinate: _displayed.coordinate),
    ));
    expect(frame.marks.single.positions['y'], 13);
    expect(
      frame.marks.single.provenance.channels['y']?.document,
      'ball:view:${edited.id}',
    );
  });

  group('the editor', () {
    late List<ViewState> drawn;

    Future<Future<ViewState?>> open(WidgetTester tester) async {
      drawn = [];
      late BuildContext anchor;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              anchor = context;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      final result = showViewEditor(
        context: anchor,
        displayed: _displayed,
        read: (context) async {
          drawn.add(context.view);
          final broken = context.view.source.contains('oops');
          final ReadFrame frame = (
            request: (ticket: 0, context: context),
            marks: const <SceneMark>[],
            readings: const <String, ReadingValue>{},
            diagnostics: [
              if (broken)
                (
                  fixes: const <DiagnosticFix>[],
                  severity: DiagnosticSeverity.error,
                  code: 'parse',
                  message: 'Expected an expression.',
                  range: null,
                ),
            ],
          );
          return frame;
        },
      );
      await tester.pumpAndSettle();
      return result;
    }

    Finder use() => find.widgetWithText(TextButton, 'Use this view');

    testWidgets('shows the source and where it comes from', (tester) async {
      final result = await open(tester);
      expect(find.text(_lanes.source), findsOneWidget);
      expect(find.textContaining('views/lanes.isn @ 7885663'), findsOneWidget);
      expect(drawn, [_lanes]);
      expect(tester.widget<TextButton>(use()).onPressed, isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await result, isNull);
    });

    testWidgets('draws each edit after the pause; errors block use', (
      tester,
    ) async {
      final result = await open(tester);
      await tester.enterText(find.byType(TextField), '${_lanes.source}oops');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(drawn.last.source, endsWith('oops'));
      expect(find.text('Expected an expression.'), findsOneWidget);
      expect(tester.widget<TextButton>(use()).onPressed, isNull);

      final fixed = '${_lanes.source}// mine\n';
      await tester.enterText(find.byType(TextField), fixed);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(use());
      await tester.pumpAndSettle();
      expect(await result, editedView(_lanes, fixed));
    });
  });
}
