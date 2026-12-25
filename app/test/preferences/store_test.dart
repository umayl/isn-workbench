import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/preferences/keymap.dart';
import 'package:isn_workbench/preferences/preferences_storage_io.dart';
import 'package:isn_workbench/preferences/preferences_store.dart';
import 'package:isn_workbench/preferences/settings_schema.dart';
import 'package:isn_workbench/preferences/theme_document.dart';

ThemeDocument builtIn(String scheme) =>
    ThemeDocument.parse(File('assets/theme/b-$scheme.json').readAsStringSync());

void main() {
  final light = builtIn('light');
  final dark = builtIn('dark');

  Future<LocalPreferencesStore> open(PreferencesBackend backend) =>
      LocalPreferencesStore.open(light: light, dark: dark, backend: backend);

  test('opens with defaults and never writes on open', () async {
    final backend = MemoryPreferencesBackend();
    final store = await open(backend);
    expect((store.current.theme as BuiltInTheme).scheme, BuiltInScheme.dark);
    expect(store.current.reduceMotion, isFalse);
    expect(store.value(Settings.defaultView), 'orbit');
    expect(backend.writes, 0);
  });

  test('persists settings, theme and keymap across reopening', () async {
    final backend = MemoryPreferencesBackend();
    final store = await open(backend);
    await store.setValue(Settings.textScale, 1.25);
    await store.selectTheme(const BuiltInTheme(BuiltInScheme.light));
    await store.setKeymap(store.keymap.withBindings('settings.open', [
      KeyChord.tryParse('Primary+Shift+Comma')!,
    ]));
    final again = await open(backend);
    expect(again.value(Settings.textScale), 1.25);
    expect((again.current.theme as BuiltInTheme).scheme, BuiltInScheme.light);
    expect(again.current.commandBindings['settings.open'],
        ['Primary+Shift+Comma']);
    expect(again.isModified(Settings.textScale), isTrue);
  });

  test('a default value is not stored', () async {
    final backend = MemoryPreferencesBackend();
    final store = await open(backend);
    await store.setValue(Settings.showGrid, false);
    await store.setValue(Settings.showGrid, true);
    expect(store.isModified(Settings.showGrid), isFalse);
    expect(jsonDecode(backend.contents!)['values'], isEmpty);
  });

  test('implements the contract store', () async {
    final store = await open(MemoryPreferencesBackend());
    final seen = <WorkbenchPreferences>[];
    store.changes.listen(seen.add);
    final WorkbenchPreferences next = (
      theme: const BuiltInTheme(BuiltInScheme.light),
      reduceMotion: true,
      commandBindings: {
        ...store.current.commandBindings,
        'region.next': ['F7'],
      },
    );
    await store.save(next);
    await Future<void>.delayed(Duration.zero);
    expect(store.current.reduceMotion, isTrue);
    expect(store.current.commandBindings['region.next'], ['F7']);
    expect(store.keymap.overrides.keys, ['region.next']);
    expect(seen, hasLength(1));
  });

  test('keeps an unreadable file aside before replacing it', () async {
    final backend = MemoryPreferencesBackend('{not json');
    final store = await open(backend);
    expect(store.status.problem, isNotNull);
    expect(backend.writes, 0);
    await store.setValue(Settings.showAxes, false);
    expect(backend.keptAside, '{not json');
    expect(jsonDecode(backend.contents!)['values'], {'canvas.axes': false});
  });

  test('ignores invalid stored values and keeps unknown ones', () async {
    final backend = MemoryPreferencesBackend(jsonEncode({
      'format': preferencesFormat,
      'version': 1,
      'values': {'interface.textScale': 99, 'future.setting': 'x'},
    }));
    final store = await open(backend);
    expect(store.value(Settings.textScale), 1);
    await store.setValue(Settings.showAxes, false);
    expect(jsonDecode(backend.contents!)['values']['future.setting'], 'x');
  });

  test('installs a valid custom theme and rejects a failing one', () async {
    final store = await open(MemoryPreferencesBackend());
    final copy = store.duplicate(dark);
    expect(copy.name, '${dark.name} copy');
    final id = await store.putTheme(copy.withValue('global.ink.1', '#FFFFFF'));
    await store.selectTheme(CommunityTheme(id));
    expect(store.theme.colour('global.ink.1').hex, '#FFFFFF');

    await expectLater(
      store.installTheme(jsonEncode({
        'format': 'isn-theme',
        'scheme': 'dark',
        'global': {
          'name': 'Low contrast',
          'ink': {'1': '#1A1A1A'},
        },
      })),
      throwsA(isA<PreferencesRejected>()),
    );

    await store.removeTheme(id);
    expect(store.current.theme, isA<BuiltInTheme>());
  });

  test('editing a built-in theme makes one custom copy and keeps editing it',
      () async {
    final store = await open(MemoryPreferencesBackend());
    await store.editTheme('global.ink.1', '#FFFFFF');
    final id = (store.current.theme as CommunityTheme).contentId;
    expect(store.storedTheme(id)!.origin, ThemeOrigin.custom);
    expect(store.builtIn(BuiltInScheme.dark).colour('global.ink.1'),
        dark.colour('global.ink.1'));
    await store.editTheme('global.ink.1', '#F0F0F0');
    expect(store.themes, hasLength(1));
    expect(store.theme.colour('global.ink.1').hex, '#F0F0F0');
    await expectLater(store.editTheme('global.ink.1', '#1A1A1A'),
        throwsA(isA<PreferencesRejected>()));
    expect(store.theme.colour('global.ink.1').hex, '#F0F0F0');
  });

  test('installs a partial theme completed from its built-in', () async {
    final store = await open(MemoryPreferencesBackend());
    final id = await store.installTheme(jsonEncode({
      'format': 'isn-theme',
      'scheme': 'light',
      'global': {'name': 'Paper'},
    }));
    expect(id, startsWith('imported:'));
    expect(store.storedTheme(id)!.document.colour('global.ink.1'),
        light.colour('global.ink.1'));
  });

  test('exports and imports everything; a bad import changes nothing',
      () async {
    final first = await open(MemoryPreferencesBackend());
    await first.setValue(Settings.staleStyle, 'hollow');
    final file = first.export();

    final second = await open(MemoryPreferencesBackend());
    await second.import(file);
    expect(second.value(Settings.staleStyle), 'hollow');

    await expectLater(second.import('{"format":"other"}'),
        throwsA(isA<PreferencesRejected>()));
    expect(second.value(Settings.staleStyle), 'hollow');

    await second.resetAll();
    expect(second.value(Settings.staleStyle), 'dashed');
  });

  test('imports a keymap and reports what it dropped', () async {
    final store = await open(MemoryPreferencesBackend());
    final dropped = await store.importKeymap(jsonEncode({
      'format': 'isn-workbench-keymap',
      'version': 1,
      'bindings': {
        'region.next': ['F8'],
        'cancel': ['F9'],
        'edit.undo': ['Z'],
        'nope': ['F2'],
      },
    }));
    expect(store.keymap.bindings('region.next').single.id, 'F8');
    expect(dropped, containsAll(['cancel', 'edit.undo: Z', 'nope']));
  });

  test('writes the file atomically on desktop', () async {
    final dir = await Directory.systemTemp.createTemp('isn-prefs');
    addTearDown(() => dir.delete(recursive: true));
    final backend =
        FilePreferencesBackend(File('${dir.path}/nested/preferences.json'));
    final store = await open(backend);
    expect(await backend.file.exists(), isFalse);
    await store.setValue(Settings.wrap, true);
    final reopened = await open(backend);
    expect(reopened.value(Settings.wrap), isTrue);
    expect(File('${backend.file.path}.tmp').existsSync(), isFalse);
  });

  test('every setting reads back its own default', () {
    for (final setting in Settings.all) {
      expect(setting.read(setting.toJson(setting.defaultValue)),
          setting.defaultValue, reason: setting.id);
      expect(setting.matches(setting.label.toUpperCase()), isTrue);
    }
    expect(Settings.byId, hasLength(Settings.all.length));
  });
}
