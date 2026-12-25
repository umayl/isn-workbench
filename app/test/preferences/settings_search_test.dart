import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/preferences/preferences_store.dart';
import 'package:isn_workbench/preferences/settings/settings_search.dart';
import 'package:isn_workbench/preferences/settings_schema.dart';
import 'package:isn_workbench/preferences/theme_document.dart';

ThemeDocument builtIn(String scheme) =>
    ThemeDocument.parse(File('assets/theme/b-$scheme.json').readAsStringSync());

void main() {
  group('search', () {
    test('ranks a label match first and keeps its section', () {
      final hits = searchSettings('notation size');
      final first = hits.first as SettingHit;
      expect(first.setting, Settings.notationScale);
      expect(first.section, SettingsSection.type);
    });

    test('finds settings by keyword, tokens by kind and commands by key', () {
      expect(
        searchSettings('zoom').whereType<SettingHit>().map((h) => h.setting),
        contains(Settings.textScale),
      );
      expect(searchSettings('colour').whereType<TokenHit>(), isNotEmpty);
      expect(
        searchSettings('shortcut settings')
            .whereType<CommandHit>()
            .map((h) => h.command.id),
        contains('settings.open'),
      );
    });

    test('every word must match somewhere', () {
      expect(searchSettings('notation zzzz'), isEmpty);
      expect(searchSettings('   '), isEmpty);
    });

    test('hits count per section', () {
      final hits = searchSettings('size');
      final counts = hitsBySection(hits);
      expect(counts.values.fold<int>(0, (a, b) => a + b), hits.length);
      expect(counts[SettingsSection.type], greaterThan(0));
    });

    test('Type holds faces and size tokens, Theme keeps the rest', () {
      final type = tokensFor(SettingsSection.type);
      expect(type.any((t) => t.kind == TokenKind.font), isTrue);
      for (final spec in type) {
        expect(
          spec.kind == TokenKind.font || typeSizeTokens.contains(spec.path),
          isTrue,
          reason: spec.path,
        );
      }
      expect(
        tokensFor(SettingsSection.theme).any((t) => t.kind == TokenKind.font),
        isFalse,
      );
    });
  });

  group('layout presets', () {
    Future<LocalPreferencesStore> open() => LocalPreferencesStore.open(
      light: builtIn('light'),
      dark: builtIn('dark'),
      backend: MemoryPreferencesBackend(),
    );

    test('every preset value is a valid setting value', () {
      for (final preset in layoutPresets) {
        for (final entry in preset.values.entries) {
          final setting = Settings.byId[entry.key];
          expect(setting, isNotNull, reason: entry.key);
          expect(setting!.read(entry.value), entry.value, reason: entry.key);
        }
      }
    });

    test('defaults are the Study layout', () async {
      final store = await open();
      expect(store.layoutPreset?.id, 'study');
    });

    test('applying a preset matches it; editing makes it custom', () async {
      final store = await open();
      final review = layoutPresets.firstWhere((p) => p.id == 'review');
      await store.applyLayoutPreset(review);
      expect(store.layoutPreset?.id, 'review');
      expect(store.value(Settings.notationSide), 'bottom');
      await store.setValue(Settings.notationSpan, 0.4);
      expect(store.layoutPreset, isNull);
      await store.applyLayoutPreset(layoutPresets.first);
      expect(store.isModified(Settings.notationSide), isFalse);
    });
  });
}
