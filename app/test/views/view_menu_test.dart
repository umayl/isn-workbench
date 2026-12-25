import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/views/thumbnail.dart';
import 'package:isn_workbench/views/view_menu.dart';

SceneMark _dot(String id, double x, double y) => (
  id: id,
  kind: MarkKind.dot,
  drawn: true,
  positions: {'x': x, 'y': y},
  size: null,
  fill: null,
  text: null,
  provenance: (mark: null, channels: const {}, dependencies: null),
);

void main() {
  final reads = <(String, String)>[];
  late ThumbnailReader thumbnails;

  // Made inside each test, so its reads run in the test's clock.
  void reader() {
    reads.clear();
    thumbnails = ThumbnailReader((context) async {
      reads.add((context.view.id, context.coordinate.key));
      if (context.view.id == 'lanes') throw StateError('no scene');
      final ReadFrame frame = (
        request: (ticket: 0, context: context),
        marks: [_dot(context.view.id, context.coordinate.number!, 1)],
        readings: const <String, ReadingValue>{},
        diagnostics: const <StudyDiagnostic>[],
      );
      return frame;
    });
  }

  Future<Future<Object?>> open(
    WidgetTester tester,
    List<ViewState?> previews,
  ) async {
    reader();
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
    final choice = showDrawDifferently(
      context: anchor,
      position: const Offset(10, 10),
      displayed: initialStudy,
      views: builtInViews,
      thumbnails: thumbnails,
      trace: const [(key: '1', display: '1', number: 1.0)],
      onPreview: previews.add,
    );
    await tester.pumpAndSettle();
    return choice;
  }

  testWidgets('draws each view at the displayed t, one read at a time', (
    tester,
  ) async {
    final choice = await open(tester, []);
    expect(reads, [('orbit', '2.25'), ('orbit', '1'), ('lanes', '2.25')]);
    expect(find.byType(ViewThumbnail), findsNWidgets(2));
    expect(find.text('Not drawn'), findsOneWidget);
    expect(
      find.bySemanticsLabel('${orbitView.label}, current'),
      findsOneWidget,
    );
    await tester.tap(find.text('View: Lanes'));
    await tester.pumpAndSettle();
    expect(await choice, lanesView);
  });

  testWidgets('hover previews; closing without a choice cancels it', (
    tester,
  ) async {
    final previews = <ViewState?>[];
    final choice = await open(tester, previews);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('View: Lanes')));
    await tester.pump();
    await mouse.moveTo(tester.getCenter(find.text(orbitView.label)));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await choice, isNull);
    expect(previews, [lanesView, null]);
  });

  testWidgets('keyboard focus previews and Edit this view is offered', (
    tester,
  ) async {
    final previews = <ViewState?>[];
    final choice = await open(tester, previews);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(previews, [lanesView]);
    await tester.tap(find.text('Edit this view'));
    await tester.pumpAndSettle();
    expect(await choice, ViewMenuCommand.edit);
    expect(previews, [lanesView, null]);
  });
}
