import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/preferences/preferences_scope.dart';
import 'package:isn_workbench/preferences/preferences_store.dart';
import 'package:isn_workbench/preferences/settings/settings_window.dart';
import 'package:isn_workbench/preferences/settings_schema.dart';
import 'package:isn_workbench/preferences/theme_document.dart';

Future<LocalPreferencesStore> _openStore() => LocalPreferencesStore.open(
  light: ThemeDocument.parse(
    File('assets/theme/b-light.json').readAsStringSync(),
  ),
  dark: ThemeDocument.parse(
    File('assets/theme/b-dark.json').readAsStringSync(),
  ),
  backend: MemoryPreferencesBackend(),
);

void main() {
  for (final (size, textScale) in [
    (const Size(320, 568), 1.0),
    (const Size(320, 844), 1.0),
    (const Size(390, 844), 1.0),
    (const Size(1440, 900), 1.0),
    (const Size(320, 844), 1.5),
    (const Size(320, 844), 2.0),
  ]) {
    testWidgets('Settings fits and scrolls at $size, text scale $textScale', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.binding.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(
        tester.binding.platformDispatcher.clearTextScaleFactorTestValue,
      );
      final store = (await tester.runAsync(_openStore))!;
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: PreferencesScope(
            store: store,
            child: PreferencesThemeHost(
              child: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showSettingsWindow(context, store),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings.search')), findsOneWidget);
      expect(find.byTooltip('Close settings (Esc)'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('settings.content'))).width,
        greaterThanOrEqualTo(200),
      );
      final compact = find.text('Compact');
      await tester.ensureVisible(compact);
      await tester.pumpAndSettle();
      await tester.tap(compact);
      await tester.pumpAndSettle();
      expect(store.value(Settings.density), 'compact');
      final navigation = find.byKey(const Key('settings.navigation'));
      final navScroll = find
          .descendant(of: navigation, matching: find.byType(Scrollable))
          .first;
      for (final section in SettingsSection.values) {
        final tab = find.descendant(
          of: navigation,
          matching: find.text(section.label),
        );
        await tester.scrollUntilVisible(tab, 120, scrollable: navScroll);
        await tester.ensureVisible(tab);
        await tester.pumpAndSettle();
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(find.text(section.description), findsOneWidget);
        if (section == SettingsSection.theme &&
            size == const Size(320, 844) &&
            textScale == 1) {
          final duplicate = find.byTooltip('Duplicate to edit').first;
          await tester.ensureVisible(duplicate);
          await tester.tap(duplicate);
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pumpAndSettle();
          expect(store.themes, isNotEmpty);
        }
        final content = find.byKey(const Key('settings.content'));
        final scroll = tester.state<ScrollableState>(
          find.descendant(of: content, matching: find.byType(Scrollable)).first,
        );
        await tester.drag(content, const Offset(0, -250));
        await tester.pumpAndSettle();
        if (scroll.position.maxScrollExtent > 0) {
          expect(scroll.position.pixels, greaterThan(0));
        }
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.enterText(find.byKey(const Key('settings.search')), 'grid');
      await tester.pumpAndSettle();
      expect(find.text('Results'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Results'), findsNothing);
    });
  }
}
