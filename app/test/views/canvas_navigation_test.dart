import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/views/canvas_navigation.dart';
import 'package:isn_workbench/views/playback.dart';

void main() {
  test('zooming keeps the point under the focus still', () {
    final camera = CanvasCamera()..pan(const Offset(30, -10));
    const focal = Offset(120, 80);
    final under = camera.toCanvas(focal);
    camera.zoomAbout(focal, 2.5);
    expect(camera.scale, 2.5);
    expect(camera.toCanvas(focal).dx, closeTo(under.dx, 1e-9));
    expect(camera.toCanvas(focal).dy, closeTo(under.dy, 1e-9));
    camera.zoomAbout(focal, 1000);
    expect(camera.scale, CanvasCamera.maxScale);
    camera.fit();
    expect(camera.fitted, isTrue);
  });

  group('the navigator', () {
    late CanvasCamera camera;
    late FocusNode focus;
    late int plays;
    late int taps;

    Future<void> pump(WidgetTester tester) async {
      camera = CanvasCamera();
      focus = FocusNode();
      addTearDown(focus.dispose);
      plays = 0;
      taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: 300,
              child: Actions(
                actions: {
                  PlayIntent: CallbackAction<PlayIntent>(
                    onInvoke: (_) => plays++,
                  ),
                },
                child: CanvasNavigator(
                  camera: camera,
                  focusNode: focus,
                  child: GestureDetector(
                    onTap: () => taps++,
                    child: const ColoredBox(color: Colors.black),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
    }

    testWidgets('Ctrl+wheel zooms about the pointer; a plain wheel does not', (
      tester,
    ) async {
      await pump(tester);
      const at = Offset(100, 60);
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -120)));
      await tester.pump();
      expect(camera.fitted, isTrue);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -120)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(camera.scale, greaterThan(1));
      expect(camera.toCanvas(at).dx, closeTo(at.dx, 1e-9));
      expect(camera.toCanvas(at).dy, closeTo(at.dy, 1e-9));
    });

    testWidgets('pinch zooms about the fingers', (tester) async {
      await pump(tester);
      final a = await tester.startGesture(const Offset(150, 100));
      final b = await tester.startGesture(const Offset(250, 100));
      await b.moveTo(const Offset(350, 100));
      await tester.pump();
      expect(camera.scale, closeTo(2, 1e-9));
      await a.up();
      await b.up();
    });

    testWidgets('+, − and 0 zoom about the centre and fit', (tester) async {
      await pump(tester);
      final centre = camera.toCanvas(const Offset(200, 150));
      await tester.sendKeyEvent(LogicalKeyboardKey.equal);
      await tester.pump();
      expect(camera.scale, 1.25);
      expect(camera.toCanvas(const Offset(200, 150)), centre);
      await tester.sendKeyEvent(LogicalKeyboardKey.minus);
      await tester.sendKeyEvent(LogicalKeyboardKey.minus);
      await tester.pump();
      expect(camera.scale, closeTo(0.8, 1e-9));
      await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
      await tester.pump();
      expect(camera.fitted, isTrue);
    });

    testWidgets('a middle-button drag pans', (tester) async {
      await pump(tester);
      final drag = await tester.startGesture(
        const Offset(100, 100),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await drag.moveBy(const Offset(30, -12));
      await drag.up();
      expect(camera.offset, const Offset(30, -12));
      expect(camera.scale, 1);
    });

    testWidgets('Space tapped plays; Space held with a drag pans instead', (
      tester,
    ) async {
      await pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(plays, 1);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.pump();
      final drag = await tester.startGesture(
        const Offset(100, 100),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(-20, 8));
      await drag.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(camera.offset, const Offset(-20, 8));
      expect(plays, 1);
      expect(taps, 0);
    });
  });
}
