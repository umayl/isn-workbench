/// One search across every setting, theme token and command. Results keep
/// the section and sub-panel they live in, so Settings can show where each
/// one is and jump there.
library;

import '../keymap.dart';
import '../settings_schema.dart';
import '../theme_schema.dart';

sealed class SettingsHit {
  const SettingsHit();

  SettingsSection get section;
  String get group;
  String get label;
}

final class SettingHit extends SettingsHit {
  const SettingHit(this.setting);

  final SettingDef<Object> setting;

  @override
  SettingsSection get section => setting.section;
  @override
  String get group => setting.group;
  @override
  String get label => setting.label;
}

final class TokenHit extends SettingsHit {
  const TokenHit(this.spec);

  final TokenSpec spec;

  @override
  SettingsSection get section => tokenSection(spec);
  @override
  String get group => tokenGroup(spec);
  @override
  String get label => spec.label;
}

final class CommandHit extends SettingsHit {
  const CommandHit(this.command);

  final CommandSpec command;

  @override
  SettingsSection get section => SettingsSection.keyboard;
  @override
  String get group => command.scope.label;
  @override
  String get label => command.label;
}

/// Size tokens that belong with faces on the Type page.
const typeSizeTokens = {
  'regions.notation.size',
  'regions.notation.lineHeight',
  'regions.coordinate.size',
  'regions.coordinate.weight',
};

SettingsSection tokenSection(TokenSpec spec) => switch (spec.kind) {
  TokenKind.font => SettingsSection.type,
  TokenKind.motion => SettingsSection.motion,
  _ when typeSizeTokens.contains(spec.path) => SettingsSection.type,
  _ => SettingsSection.theme,
};

String tokenGroup(TokenSpec spec) => switch (tokenSection(spec)) {
  SettingsSection.type => spec.kind == TokenKind.font ? 'Faces' : 'Theme sizes',
  SettingsSection.motion => 'Theme motion',
  _ => spec.region.label,
};

/// Tokens the Theme, Type and Motion pages show, in schema order.
List<TokenSpec> tokensFor(SettingsSection section) => [
  for (final spec in themeSchema)
    if (tokenSection(spec) == section) spec,
];

List<SettingDef<Object>> settingsFor(SettingsSection section) => [
  for (final setting in Settings.all)
    if (setting.section == section) setting,
];

List<String> _words(String query) => query
    .toLowerCase()
    .split(RegExp(r'\s+'))
    .where((word) => word.isNotEmpty)
    .toList();

int? _score(List<String> words, String label, List<String> rest) {
  final lower = label.toLowerCase();
  final haystack = [lower, ...rest.map((text) => text.toLowerCase())];
  if (!words.every((word) => haystack.any((text) => text.contains(word)))) {
    return null;
  }
  final phrase = words.join(' ');
  if (lower.startsWith(phrase)) return 0;
  if (lower.contains(phrase)) return 1;
  if (words.every(lower.contains)) return 2;
  return 3;
}

/// Every match for [query], best first; empty for a blank query.
List<SettingsHit> searchSettings(
  String query, {
  KeymapPlatform platform = desktopPlatform,
}) {
  final words = _words(query);
  if (words.isEmpty) return const [];
  final scored = <(int, int, SettingsHit)>[];
  var order = 0;
  void add(int? score, SettingsHit hit) {
    if (score != null) scored.add((score, order++, hit));
  }

  for (final setting in Settings.all) {
    add(
      _score(words, setting.label, [
        setting.description,
        setting.group,
        setting.section.label,
        ...setting.keywords,
        if (setting is ChoiceSetting) ...setting.choices.map((c) => c.label),
      ]),
      SettingHit(setting),
    );
  }
  for (final spec in themeSchema) {
    final hit = TokenHit(spec);
    add(
      _score(words, spec.label, [
        spec.description,
        spec.path,
        spec.region.label,
        hit.group,
        hit.section.label,
        if (spec.kind == TokenKind.colour) 'colour color',
        if (spec.kind == TokenKind.font) 'font typeface family',
        if (spec.kind == TokenKind.motion) 'animation duration curve easing',
        if (spec.sharing == Sharing.shared) 'shared site',
      ]),
      hit,
    );
  }
  for (final command in commandCatalogue) {
    add(
      _score(words, command.label, [
        command.description,
        command.scope.label,
        'shortcut keyboard key binding',
        for (final binding in command.defaults)
          if (KeyChord.tryParse(binding.chord) case final chord?)
            chord.label(platform),
      ]),
      CommandHit(command),
    );
  }
  scored.sort((a, b) {
    final byScore = a.$1.compareTo(b.$1);
    return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
  });
  return [for (final (_, _, hit) in scored) hit];
}

/// Number of matches per section, for the sidebar.
Map<SettingsSection, int> hitsBySection(List<SettingsHit> hits) {
  final counts = <SettingsSection, int>{};
  for (final hit in hits) {
    counts[hit.section] = (counts[hit.section] ?? 0) + 1;
  }
  return counts;
}
