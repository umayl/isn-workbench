import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/preferences/preferences_scope.dart';
import 'package:isn_workbench/preferences/preferences_store.dart';
import 'package:isn_workbench/preferences/settings/settings_window.dart';
import 'package:isn_workbench/preferences/settings/theme_pages.dart';
import 'package:isn_workbench/preferences/settings_schema.dart';
import 'package:isn_workbench/preferences/theme_document.dart';

ThemeDocument builtIn(String scheme) =>
    ThemeDocument.parse(File('assets/theme/b-$scheme.json').readAsStringSync());

Future<LocalPreferencesStore> openStore() => LocalPreferencesStore.open(
  light: builtIn('light'),
  dark: builtIn('dark'),
  backend: MemoryPreferencesBackend(),
);

Future<void> pumpSettings(
  WidgetTester tester,
  LocalPreferencesStore store, {
  SettingsSection? section,
}) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PreferencesScope(
      store: store,
      child: MaterialApp(
        home: PreferencesThemeHost(
          child: Scaffold(body: SettingsWindow(initialSection: section)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sidebar opens each section', (tester) async {
    final store = await tester.runAsync(openStore);
    await pumpSettings(tester, store!);
    await tester.tap(find.text('Layout').first);
    await tester.pumpAndSettle();
    expect(find.text(SettingsSection.layout.description), findsOneWidget);
    expect(find.text('Presets'), findsOneWidget);
  });

  testWidgets('choosing a layout preset updates the store', (tester) async {
    final store = await tester.runAsync(openStore);
    await pumpSettings(tester, store!, section: SettingsSection.layout);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(store.layoutPreset?.id, 'review');
    expect(store.value(Settings.trailSide), 'left');
  });

  testWidgets('search shows matches across sections and edits in place', (
    tester,
  ) async {
    final store = await tester.runAsync(openStore);
    await pumpSettings(tester, store!);
    await tester.enterText(find.byKey(const Key('settings.search')), 'grid');
    await tester.pumpAndSettle();
    expect(find.text('Results'), findsOneWidget);
    expect(find.textContaining('for “grid”'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('settings.search')), 'qqqq');
    await tester.pumpAndSettle();
    expect(find.text('Nothing matches'), findsOneWidget);
  });

  testWidgets('a modified row resets to its default', (tester) async {
    final store = await tester.runAsync(openStore);
    await tester.runAsync(() => store!.setValue(Settings.textScale, 1.5));
    await pumpSettings(tester, store!, section: SettingsSection.type);
    await tester.tap(find.byTooltip('Reset to default'));
    await tester.pumpAndSettle();
    expect(store.isModified(Settings.textScale), isFalse);
  });

  testWidgets('theme page lists themes and reports a rejected import', (
    tester,
  ) async {
    final store = await tester.runAsync(openStore);
    await pumpSettings(tester, store!, section: SettingsSection.theme);
    expect(find.text('Themes'), findsOneWidget);
    expect(find.text('Contrast'), findsOneWidget);
    final messages = ThemeMessages();
    await tester.runAsync(
      () => importThemeSource(store, messages, '{"format": "nope"}'),
    );
    expect(messages.value?.error, isTrue);
    expect(store.themes, isEmpty);
    await tester.runAsync(
      () => importThemeSource(
        store,
        messages,
        '{"format": "isn-theme", "scheme": "light", "global": {"name": "Paper"}}',
      ),
    );
    await tester.pumpAndSettle();
    expect(messages.value, isNull);
    expect(store.theme.name, 'Paper');
    expect(find.text('Paper'), findsWidgets);
  });

  testWidgets('editing a colour token in Theme makes a custom copy', (
    tester,
  ) async {
    final store = await tester.runAsync(openStore);
    await pumpSettings(tester, store!);
    await tester.enterText(find.byKey(const Key('settings.search')), 'global.meaning.current');
    await tester.pumpAndSettle();
    final field = find
        .descendant(of: find.byType(TokenTile), matching: find.byType(TextField))
        .first;
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(
      find.descendant(of: field, matching: find.byType(EditableText)),
      '#8099FF',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(store.themes, hasLength(1));
    expect(store.themes.single.origin, ThemeOrigin.custom);
  });

  testWidgets('records a shortcut and refuses a bare letter', (tester) async {
    final store = await tester.runAsync(openStore);
    await pumpSettings(tester, store!);
    await tester.enterText(find.byKey(const Key('settings.search')), 'search actions');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add a shortcut for Search actions'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();
    expect(find.textContaining('Bare letters'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(
      store.keymap.bindings('actions.search').map((c) => c.id),
      contains('Primary+Shift+J'),
    );
    expect(store.keymap.isCustomised('actions.search'), isTrue);
  });

  testWidgets('Save & load shows where preferences live and resets all', (
    tester,
  ) async {
    final store = await tester.runAsync(openStore);
    await tester.runAsync(() => store!.setValue(Settings.showGrid, false));
    await pumpSettings(tester, store!, section: SettingsSection.system);
    expect(find.text(store.status.location), findsOneWidget);
    expect(find.textContaining('Not saved'), findsWidgets);
    await tester.tap(find.text('Reset everything…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset everything'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(store.isModified(Settings.showGrid), isFalse);
  });}
