import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/preferences/keymap.dart';
import 'package:isn_workbench/views/playback.dart';

const AxisExtent _extent = (
  start: (key: '0', display: '0', number: 0.0),
  end: (key: '3', display: '3', number: 3.0),
  startClosed: true,
  endClosed: true,
  units: 's',
  evidence: (document: 'ball:1', start: 0, end: 1),
);

void main() {
  test('writes hundredths as exact decimals', () {
    expect([225, 250, 300, 5, -30, 0].map((n) => hundredths(n).key), [
      '2.25',
      '2.5',
      '3',
      '0.05',
      '-0.3',
      '0',
    ]);
  });

  group('playing', () {
    late List<ScrubTo> sent;
    late PlaybackController controller;

    Future<void> pump(
      WidgetTester tester, {
      bool reduceMotion = false,
      Widget Function(PlaybackController)? build,
    }) async {
      sent = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _Host(
              key: UniqueKey(),
              build: build,
              reduceMotion: reduceMotion,
              onScrub: sent.add,
              created: (made) => controller = made,
            ),
          ),
        ),
      );
    }

    testWidgets('moves t at the chosen rate and stops at the exact end', (
      tester,
    ) async {
      await pump(tester);
      controller.sync((key: '2.25', display: '2.25', number: 2.25));
      expect(sent, isEmpty);
      await tester.tap(find.text('Play'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(sent.last.coordinate.key, '2.75');
      expect(sent.last.phase, ScrubPhase.move);
      await tester.pump(const Duration(milliseconds: 500));
      expect(sent.last.coordinate.key, '3');
      expect(sent.last.phase, ScrubPhase.end);
      expect(controller.playing, isFalse);
      expect(find.text('Play'), findsOneWidget);
    });

    testWidgets('pausing announces t and stops moving it', (tester) async {
      await pump(tester);
      controller.rate = 2;
      await tester.tap(find.text('Play'));
      await tester.pump();
      expect(sent, isEmpty);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Pause'));
      await tester.pump();
      expect(sent.last.coordinate.key, '0.5');
      expect(sent.last.phase, ScrubPhase.end);
      await tester.pump(const Duration(seconds: 1));
      expect(sent.last.coordinate.key, '0.5');
    });

    testWidgets('a scrub takes over without an extra announcement', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Play'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      sent.clear();
      await tester.tap(find.byType(Slider));
      await tester.pump();
      expect(controller.playing, isFalse);
      expect(sent.first.phase, ScrubPhase.start);
      expect(sent.last.phase, ScrubPhase.end);
      expect(sent.last.coordinate.key, '1.5');
      expect(controller.at.key, '1.5');
    });

    testWidgets('Space on the focused scrubber plays and pauses', (
      tester,
    ) async {
      await pump(tester);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      }
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<Slider>(),
        isNotNull,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.playing, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.playing, isFalse);
    });

    testWidgets('the canvas uses the keymap; text fields keep Space', (
      tester,
    ) async {
      final keymap = Keymap(desktopPlatform)
          .withBindings('canvas.play', [KeyChord.tryParse('Alt+K')!]);
      final canvas = FocusNode();
      addTearDown(canvas.dispose);
      await pump(
        tester,
        build: (controller) => Column(
          children: [
            const TextField(),
            PlaybackShortcuts(
              controller: controller,
              scope: CommandScope.canvas,
              reduceMotion: false,
              stepWidth: 0.5,
              keymap: keymap,
              child: Focus(
                focusNode: canvas,
                child: const SizedBox(height: 40),
              ),
            ),
          ],
        ),
      );
      canvas.requestFocus();
      await tester.pump();
      expect(canvas.hasPrimaryFocus, isTrue);
      expect(keymap.bindings('canvas.play').map((c) => c.id), ['Alt+K']);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.playing, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
      expect(controller.playing, isTrue);
      controller.pause();

      await pump(
        tester,
        build: (controller) => PlaybackShortcuts(
          controller: controller,
          scope: CommandScope.canvas,
          reduceMotion: false,
          stepWidth: 0.5,
          child: const TextField(),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(controller.playing, isFalse);
    });

    testWidgets('reduced motion steps the coordinate instead', (tester) async {
      await pump(tester, reduceMotion: true);
      controller.sync((key: '2.75', display: '2.75', number: 2.75));
      await tester.tap(find.text('Step coordinate'));
      await tester.pump();
      expect(sent.single.coordinate.key, '3');
      expect(sent.single.phase, ScrubPhase.keyboard);
      await tester.pump();
      expect(
        tester.widget<TextButton>(find.byType(TextButton)).onPressed,
        isNull,
      );
    });
  });
}

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    this.build,
    required this.reduceMotion,
    required this.onScrub,
    required this.created,
  });

  final Widget Function(PlaybackController)? build;
  final bool reduceMotion;
  final void Function(ScrubTo) onScrub;
  final void Function(PlaybackController) created;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with SingleTickerProviderStateMixin {
  late final controller = PlaybackController(
    vsync: this,
    extent: _extent,
    at: _extent.start,
    rate: 1,
    onScrub: widget.onScrub,
  );

  @override
  void initState() {
    super.initState();
    widget.created(controller);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.build?.call(controller) ??
      PlaybackBar(
        controller: controller,
        reduceMotion: widget.reduceMotion,
        stepWidth: 0.5,
      );
}
