import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/orbit_theme.dart';
import 'package:isn_workbench/trail/share_menu.dart';

void main() {
  testWidgets(
    'share menu exposes draft and import limits without hiding link choices',
    (tester) async {
      final palette = await OrbitTheme.load(Brightness.dark);
      ShareAction? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await showTrailShareMenu(
                    context: context,
                    position: const Offset(10, 10),
                    palette: palette,
                    hasDraft: true,
                    hasImports: true,
                    canSystemShare: false,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.text('Links and trails omit the draft. Save program keeps it.'),
        findsOneWidget,
      );
      expect(find.text('Link to this moment'), findsOneWidget);
      expect(find.text('Link with full trail'), findsOneWidget);
      expect(find.text('Includes pinned imports.'), findsOneWidget);
      await tester.tap(find.text('Link with full trail'));
      await tester.pumpAndSettle();
      expect(selected, ShareAction.trailLink);
    },
  );
}
