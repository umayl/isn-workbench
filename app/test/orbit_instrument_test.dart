import 'dart:io';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/canvas/gap_slip.dart';
import 'package:isn_workbench/canvas/orbit_instrument.dart';
import 'package:isn_workbench/canvas/orbit_reading_button.dart';
import 'package:isn_workbench/canvas/scope_arc.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/history/history_panel.dart';
import 'package:isn_workbench/orbit_theme.dart';
import 'package:isn_workbench/preferences/keymap.dart';
import 'package:isn_workbench/preferences/preferences_scope.dart';
import 'package:isn_workbench/preferences/preferences_store.dart';
import 'package:isn_workbench/preferences/theme_document.dart';
import 'package:isn_workbench/shell/tool_ports.dart';

import 'study/support.dart';

const source = '''// π is before the source range
signal() { [0ₜ ⇒ 3ₜ] : 7/2, }
mask() {
  [0ₜ ⇒ 1ₜ] : signal(),
  [2ₜ ⇒ 3ₜ] : signal(),
}
''';

const view = (
  id: 'test',
  label: 'View: test',
  source: '''
floor(position) { [⇒] : { mark: dot, x: position, y: 0 }, }
plot(position) { [⇒] : { mark: dot, x: position, y: signal() }, }
guide(position) { [⇒] : { mark: dot, x: position, y: -1 }, }
''',
  query: 'plot({coordinate})',
  origin: null,
  spread: null,
  acceptedBindings: null,
);

const model = (
  study: 'test',
  id: 1,
  source: source,
  inputs: <String, String>{},
  imports: <ImportArtifact>[],
);

AxisCoordinate at(String value) =>
    (key: value, display: value, number: double.parse(value));

void main() {
  late OrbitTheme palette;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    palette = await OrbitTheme.load(Brightness.dark);
  });

  testWidgets('long exact readings remain accessible without a pill', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(453, 292);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final semantics = tester.ensureSemantics();
    const fraction = '3004041937984268273/9223372036854775808';
    ReadFrame frameFor(String display, String key) => (
      request: (
        ticket: 1,
        context: (model: model, view: view, coordinate: at('2.25')),
      ),
      marks: <SceneMark>[],
      readings: <String, ReadingValue>{
        'height': (
          kind: ReadingKind.value,
          display: display,
          exact: true,
          key: key,
          from: (document: 'test:1', start: 0, end: 1),
        ),
      },
      diagnostics: <StudyDiagnostic>[],
    );
    var inspections = 0;
    Future<void> show(ReadFrame frame) => tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: OrbitReadingButton(
                palette: palette,
                frame: frame,
                desktop: true,
                onInspect: () => inspections++,
              ),
            ),
          ),
        ),
      ),
    );
    await show(frameFor(fraction, fraction));
    expect(
      find.textContaining('≈ 0.32569888', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('exact value on inspection  ·  from line 1'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('exact value $fraction')),
      findsOneWidget,
    );
    final button = tester.widget<TextButton>(find.byType(TextButton));
    expect(
      button.style!.overlayColor!.resolve({WidgetState.hovered}),
      Colors.transparent,
    );
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    expect(inspections, 1);
    expect(find.text(fraction), findsOneWidget);
    expect(find.text('Copy value'), findsOneWidget);
    await tester.ensureVisible(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await show(frameFor('10000000000000000000', '10000000000000000000'));
    expect(find.textContaining('1e+19', findRichText: true), findsOneWidget);
    expect(find.textContaining('≈ 1e+19', findRichText: true), findsNothing);
    await show(frameFor('1/10000000000000000000', '1/10000000000000000000'));
    expect(find.textContaining('1e-19', findRichText: true), findsOneWidget);
    expect(find.textContaining('≈ 1e-19', findRichText: true), findsNothing);
    semantics.dispose();
  });

  test('scope endpoints do not guess symbolic or malformed expressions', () {
    final bounded = literalScopeBounds('[1/2ₜ ⇒ 3ₜ]')!;
    expect((bounded.start, bounded.end, bounded.point), (0.5, 3.0, false));
    final open = literalScopeBounds('[2ₜ ⇒]')!;
    expect((open.start, open.end), (2.0, null));
    final point = literalScopeBounds('[3ₜ]')!;
    expect((point.start, point.end, point.point), (3.0, 3.0, true));
    expect(literalScopeBounds('[xₜ ⇒ 3ₜ]'), isNull);
    expect(literalScopeBounds('[1/0ₜ ⇒ 3ₜ]'), isNull);
    expect(literalScopeBounds('[3ₜ ⇒ 1ₜ]'), isNull);
  });

  test(
    'real readings and guide gaps retain their own source and coordinates',
    () async {
      final engine = await ShellBridgeEngine.open(
        nativeBridge(),
        readingQuery: 'signal',
        alsoRead: ['mask'],
      );
      addTearDown(engine.close);
      final context = (model: model, view: view, coordinate: at('1.5'));
      final frame = await engine.read((ticket: 1, context: context));
      final reading = frame.readings['signal']!;
      expect(reading.key, '7/2');
      expect(
        model.source.substring(reading.from!.start, reading.from!.end),
        '[0ₜ ⇒ 3ₜ] : 7/2',
      );
      expect(frame.readings['mask']!.kind, ReadingKind.gap);
      final trace = await engine.trace(
        context,
        ['floor({coordinate})', 'plot({coordinate})', 'guide({coordinate})'],
        [at('0.5'), at('1.5'), at('2.5')],
        guideReading: 'mask',
        scopeReading: 'signal',
      );
      expect(trace.gaps, {1});
      expect(trace.paths[2].every((mark) => mark != null), isTrue);
      expect(trace.scopes, hasLength(1));
      expect(
        (
          trace.scopes.single.line,
          trace.scopes.single.start,
          trace.scopes.single.end,
        ),
        (2, 0.0, 3.0),
      );
      expect(trace.scopes.single.wins, [true, true, true]);
      final unknown = await engine.trace(
        context,
        ['floor({coordinate})', 'plot({coordinate})', 'guide({coordinate})'],
        [at('1.5')],
        guideReading: 'not_a_stream',
        scopeReading: 'signal',
      );
      expect(unknown.gaps, isEmpty);
      expect(unknown.hiddenGuide, {0});
      expect(unknown.paths[2].single, isNotNull);
      expect(unknown.scopes.single.wins, [true]);
    },
  );

  test(
    'floor continuation comes from the actual view beyond playback',
    () async {
      final engine = await ShellBridgeEngine.open(nativeBridge());
      addTearDown(engine.close);
      final trace = await engine.trace(
        initialStudy,
        ['orbit_floor_view(orbit_radius, {coordinate})'],
        [at('-0.5'), at('0'), at('3'), at('3.5')],
      );
      final floor = trace.paths.single;
      expect(floor, hasLength(4));
      expect(floor.every((point) => point != null), isTrue);
      expect(floor.first!.positions['x'], closeTo(-12, .001));
      expect(floor.last!.positions['x'], closeTo(12, .001));
      expect(floor.first!.positions['y'], closeTo(0, .001));
      expect(floor.last!.positions['y'], closeTo(0, .001));
    },
  );

  test(
    'scope lanes follow changed source and sampled winning entries',
    () async {
      const changed = '''signal() {
  [0ₜ ⇒ 1ₜ] : 1,
  [1ₜ ⇒ 3ₜ] : 2,
  [3ₜ] : 3,
}
mask() { [⇒] : signal(), }
''';
      const revised = (
        study: 'test',
        id: 2,
        source: changed,
        inputs: <String, String>{},
        imports: <ImportArtifact>[],
      );
      final engine = await ShellBridgeEngine.open(
        nativeBridge(),
        readingQuery: 'signal',
      );
      addTearDown(engine.close);
      final context = (model: revised, view: view, coordinate: at('1.5'));
      final trace = await engine.trace(
        context,
        ['floor({coordinate})', 'plot({coordinate})', 'guide({coordinate})'],
        [at('0.5'), at('1.5'), at('3')],
        scopeReading: 'signal',
      );
      expect(trace.scopes.map((scope) => scope.line), [2, 3, 4]);
      expect(trace.scopes.map((scope) => scope.wins), [
        [true, false, false],
        [false, true, false],
        [false, false, true],
      ]);
      expect(trace.scopes.last.point, isTrue);
    },
  );

  testWidgets('reading detail and guide describe real frame data', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final preferences = (await tester.runAsync(
      () => LocalPreferencesStore.open(
        light: ThemeDocument.parse(
          File('assets/theme/b-light.json').readAsStringSync(),
        ),
        dark: ThemeDocument.parse(
          File('assets/theme/b-dark.json').readAsStringSync(),
        ),
        backend: MemoryPreferencesBackend(),
      ),
    ))!;
    await tester.runAsync(
      () => preferences.setKeymap(
        Keymap(desktopPlatform, {
          'canvas.zoomIn': ['F7'],
          'canvas.zoomOut': ['F8'],
        }),
      ),
    );
    final mark = (
      id: 'plot',
      kind: MarkKind.dot,
      drawn: true,
      positions: <String, double>{'x': 1, 'y': 3.5},
      size: null,
      fill: null,
      text: null,
      provenance: (
        mark: null,
        channels: <String, SourceRange>{},
        dependencies: null,
      ),
    );
    SceneMark point(double x, double y) => (
      id: 'point',
      kind: MarkKind.dot,
      drawn: true,
      positions: {'x': x, 'y': y},
      size: null,
      fill: null,
      text: null,
      provenance: (
        mark: null,
        channels: <String, SourceRange>{},
        dependencies: null,
      ),
    );
    final start = source.indexOf('[0ₜ');
    final frame = (
      request: (
        ticket: 1,
        context: (model: model, view: view, coordinate: at('1')),
      ),
      marks: <SceneMark>[mark],
      readings: <String, ReadingValue>{
        'signal': (
          kind: ReadingKind.value,
          display: '3.5',
          exact: true,
          key: '7/2',
          from: (document: 'test:1', start: start, end: start + 1),
        ),
        'mask': (
          kind: ReadingKind.gap,
          display: '',
          exact: null,
          key: null,
          from: null,
        ),
      },
      diagnostics: <StudyDiagnostic>[],
    );
    var inspections = 0;
    var gapInspections = 0;
    var openedSource = 0;
    var playbacks = 0;
    (String, ReadFrame)? replayed;
    final readingFocus = FocusNode();
    addTearDown(readingFocus.dispose);
    final canvasFocus = FocusNode();
    addTearDown(canvasFocus.dispose);
    final scrubs = <(double, ScrubPhase)>[];
    final adjustments = <CoordinateAdjustment>[];
    await tester.pumpWidget(
      PreferencesScope(
        store: preferences,
        child: MaterialApp(
          home: Scaffold(
            body: OrbitInstrument(
              palette: palette,
              frame: frame,
              paths: [
                [point(0, 0), point(2, 0)],
                [point(0, 3.5), point(2, 3.5)],
                [point(0, -1), point(2, -1)],
              ],
              gaps: const {},
              traceCoordinates: [at('0'), at('2')],
              guideReading: 'mask',
              scopes: const [
                (
                  stream: 'signal',
                  line: 2,
                  start: 0.0,
                  end: 2.0,
                  startClosed: true,
                  endClosed: true,
                  point: false,
                  wins: [true, true],
                ),
              ],
              staleMarks: const {},
              onInspect: () => inspections++,
              onInspectGuide: (stream) {
                expect(stream, 'mask');
                gapInspections++;
              },
              onOpenSource: () => openedSource++,
              onReadAcrossEdits: (stream, shown) => replayed = (stream, shown),
              readingFocusNode: readingFocus,
              onViews: (_, _) {},
              onPlayback: () => playbacks++,
              focusNode: canvasFocus,
              onScrub: (coordinate, phase) => scrubs.add((coordinate, phase)),
              onAdjust: adjustments.add,
              coordinateLabel: '1 s',
              increasedCoordinateLabel: '1.01 s',
              decreasedCoordinateLabel: '0.99 s',
            ),
          ),
        ),
      ),
    );
    expect(find.text('= 7/2  ·  exact  ·  from line 2'), findsOneWidget);
    expect(find.text('mask  no value'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('supported authored scopes, lines 2')),
      findsOneWidget,
    );
    final scrubber = find.bySemanticsLabel('Scrub t, in seconds');
    expect(tester.getSemantics(scrubber).value, '1 s');
    expect(
      tester
          .getSemantics(scrubber)
          .getSemanticsData()
          .hasAction(SemanticsAction.increase),
      isTrue,
    );
    final drag = await tester.startGesture(const Offset(340, 436));
    await drag.moveTo(const Offset(450, 436));
    await tester.pump();
    await drag.up();
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(scrubs.first.$2, ScrubPhase.start);
    expect(scrubs.last.$2, ScrubPhase.end);
    expect(scrubs.first.$1, 1.0);
    expect(scrubs.last.$1, closeTo(1.95, 0.06));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(adjustments, contains(CoordinateAdjustment.increase));
    final adjustable = tester.getSemantics(scrubber);
    adjustable.owner!.performAction(adjustable.id, SemanticsAction.decrease);
    expect(adjustments.last, CoordinateAdjustment.decrease);
    await tester.pump();
    final cancelled = await tester.startGesture(const Offset(340, 436));
    await cancelled.moveTo(const Offset(450, 436));
    await tester.pump();
    expect(scrubs.last.$2, ScrubPhase.move);
    await cancelled.cancel();
    expect(scrubs.last, (1.0, ScrubPhase.end));

    final label = find.text('mask  no value');
    final initial = tester.getTopLeft(label);
    final countBeforeZoom = scrubs.length;
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(100, 100),
        scrollDelta: Offset(0, -120),
      ),
    );
    await tester.pump();
    expect(tester.getTopLeft(label), isNot(initial));
    expect(scrubs, hasLength(countBeforeZoom));
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(100, 100),
        scrollDelta: Offset(0, 120),
      ),
    );
    await tester.pump();
    expect((tester.getTopLeft(label) - initial).distance, lessThan(0.01));
    canvasFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pump();
    expect(tester.getTopLeft(label), initial);
    await tester.sendKeyEvent(LogicalKeyboardKey.f7);
    await tester.pump();
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('VISN canvas'))).value,
      'Zoom 125 percent',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pump();
    expect((tester.getTopLeft(label) - initial).distance, lessThan(0.01));
    final canvasSemantics = tester.getSemantics(
      find.bySemanticsLabel(RegExp('VISN canvas')),
    );
    final zoomAction = CustomSemanticsAction.getIdentifier(
      const CustomSemanticsAction(label: 'Zoom in'),
    );
    expect(
      canvasSemantics.getSemanticsData().customSemanticsActionIds,
      contains(zoomAction),
    );
    canvasSemantics.owner!.performAction(
      canvasSemantics.id,
      SemanticsAction.customAction,
      zoomAction,
    );
    await tester.pump();
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('VISN canvas'))).value,
      'Zoom 125 percent',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pump();
    expect(find.byTooltip('Zoom in'), findsNothing);
    expect(find.byTooltip('Zoom out'), findsNothing);
    await tester.tap(find.byType(TextButton).first);
    expect(inspections, 1);
    await tester.tap(find.text('mask  no value'));
    await tester.pump();
    expect(gapInspections, 1);
    expect(find.text('mask has no value here'), findsOneWidget);
    expect(find.text('Coordinate 1'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('mask has no value here'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(find.text('mask has no value here'), findsOneWidget);
    expect(playbacks, 0);
    await tester.tap(find.text('Show source'));
    await tester.pump();
    expect(openedSource, 1);
    expect(gapInspections, 2);
    await tester.tap(find.byType(TextButton).first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text(readAcrossEditsLabel));
    await tester.pumpAndSettle();
    expect(replayed, ('signal', frame));
    replayed = null;
    readingFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.text(readAcrossEditsLabel));
    await tester.pumpAndSettle();
    expect(replayed, ('signal', frame));
    final gapButton = find.ancestor(
      of: find.text('mask  no value'),
      matching: find.byType(TextButton),
    );
    expect(tester.getSize(gapButton).shortestSide, greaterThanOrEqualTo(44));
    await tester.tap(gapButton);
    await tester.pump();
    expect(find.text('mask has no value here'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(400, 100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pump();
    expect(find.text('signal  3.5', findRichText: true), findsOneWidget);
    expect(find.text('= 7/2  ·  exact  ·  from line 2'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    final orbitView = (
      id: 'orbit',
      label: view.label,
      source: view.source,
      query: view.query,
      origin: view.origin,
      spread: view.spread,
      acceptedBindings: view.acceptedBindings,
    );
    final endFrame = (
      request: (
        ticket: 2,
        context: (model: model, view: orbitView, coordinate: at('2')),
      ),
      marks: <SceneMark>[point(100, 0)],
      readings: frame.readings,
      diagnostics: <StudyDiagnostic>[],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OrbitInstrument(
            palette: palette,
            frame: endFrame,
            paths: [
              [point(0, 0), point(100, 0)],
              [point(0, 2), point(100, 0)],
              [point(-10, -4), point(90, -4)],
            ],
            gaps: const {},
            traceCoordinates: [at('0'), at('2')],
            guideReading: 'mask',
            staleMarks: const {},
            onInspect: () {},
            onViews: (_, _) {},
            onPlayback: () {},
            onScrub: (_, _) {},
          ),
        ),
      ),
    );
    expect(find.text('mask has no value here'), findsNothing);
    final noteBounds = tester.getRect(find.byType(TextButton).first);
    expect(noteBounds.left, lessThan(800));
    expect(noteBounds.right, lessThanOrEqualTo(1000));
    final gapBounds = tester.getRect(find.text('mask  no value'));
    await tester.tap(find.text('mask  no value'));
    await tester.pump();
    expect(
      tester.getRect(find.byType(GapSlip)).top,
      greaterThan(gapBounds.bottom),
    );

    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: SizedBox(
                height: 1000,
                child: OrbitInstrument(
                  palette: palette,
                  frame: frame,
                  paths: [
                    [point(0, 0), point(2, 0)],
                    [point(0, 3.5), point(2, 3.5)],
                    [point(0, -1), point(2, -1)],
                  ],
                  gaps: const {},
                  traceCoordinates: [at('0'), at('2')],
                  guideReading: 'mask',
                  staleMarks: const {},
                  onInspect: () {},
                  onViews: (_, _) {},
                  onPlayback: () {},
                  onScrub: (coordinate, phase) =>
                      scrubs.add((coordinate, phase)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(400, 200),
        scrollDelta: Offset(0, 120),
      ),
    );
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    final reducedDrag = await tester.startGesture(const Offset(300, 180));
    await reducedDrag.moveTo(const Offset(400, 180));
    await tester.pump();
    await reducedDrag.up();
    expect(scrubs.last.$2, ScrubPhase.end);
    expect(tester.binding.transientCallbackCount, 0);

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });
}
