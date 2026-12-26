/// The Settings window: a searchable sidebar of sections, each a stack of
/// collapsible panels, like Blender's Preferences. Every change applies and
/// persists at once; nothing waits for an OK button.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../preferences_scope.dart';
import '../preferences_store.dart';
import '../settings_schema.dart';
import 'controls.dart';
import 'keyboard_page.dart';
import 'settings_search.dart';
import 'system_page.dart';
import 'theme_pages.dart';

/// Opens Settings over [context] as a dialog that themes itself from
/// [store], so it follows theme edits live.
Future<void> showSettingsWindow(
  BuildContext context,
  LocalPreferencesStore store, {
  SettingsSection? section,
}) => showDialog<void>(
  context: context,
  barrierColor: const Color(0x99000000),
  builder: (_) => PreferencesScope(
    store: store,
    child: PreferencesThemeHost(
      child: Builder(
        builder: (context) => Dialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: MediaQuery.sizeOf(context).width < 700 ? 12 : 32,
            vertical: 32,
          ),
          backgroundColor: context.wb.chromeSurface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: context.wb.chromeEdge),
            borderRadius: BorderRadius.circular(context.wb.radius + 4),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080, maxHeight: 760),
            child: SettingsWindow(
              initialSection: section,
              onClose: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      ),
    ),
  ),
);

class SettingsWindow extends StatefulWidget {
  const SettingsWindow({
    super.key,
    this.initialSection,
    this.onClose,
  });

  final SettingsSection? initialSection;
  final VoidCallback? onClose;

  @override
  State<SettingsWindow> createState() => _SettingsWindowState();
}

class _SettingsWindowState extends State<SettingsWindow> {
  late SettingsSection _section =
      widget.initialSection ?? SettingsSection.interface;
  final _query = TextEditingController();
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  final _messages = ThemeMessages();

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    _messages.dispose();
    super.dispose();
  }

  String get _q => _query.text.trim();

  void _open(SettingsSection section) {
    setState(() {
      _section = section;
      _query.clear();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final hits = searchSettings(_q);
    final counts = hitsBySection(hits);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () =>
            _searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_q.isNotEmpty) {
            _query.clear();
          } else {
            widget.onClose?.call();
          }
        },
      },
      child: FocusScope(
        autofocus: true,
        child: ColoredBox(
          color: context.wb.chromeSurface,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final sidebar = _Sidebar(
                compact: constraints.maxWidth < 700,
                query: _query,
                searchFocus: _searchFocus,
                selected: _q.isEmpty ? _section : null,
                counts: _q.isEmpty ? null : counts,
                onSelect: _open,
              );
              final page = _q.isEmpty
                  ? _SectionPage(
                      key: ValueKey(_section),
                      section: _section,
                      scroll: _scroll,
                      extra: switch (_section) {
                        SettingsSection.theme => themePanels,
                        SettingsSection.type => typePanels,
                        SettingsSection.motion => motionPanels,
                        SettingsSection.keyboard => keyboardPanels,
                        SettingsSection.system => systemPanels,
                        _ => null,
                      },
                      messages: _messages,
                      onClose: widget.onClose,
                    )
                  : _Results(
                      query: _q,
                      hits: hits,
                      scroll: _scroll,
                      messages: _messages,
                      onOpen: _open,
                      onClose: widget.onClose,
                    );
              if (constraints.maxWidth < 700) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: math.min(200, constraints.maxHeight * 0.3),
                      child: sidebar,
                    ),
                    Container(
                      height: context.wb.hairline,
                      color: context.wb.chromeEdge,
                    ),
                    Expanded(child: page),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: 230, child: sidebar),
                  Container(
                    width: context.wb.hairline,
                    color: context.wb.chromeEdge,
                  ),
                  Expanded(child: page),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.compact,
    required this.query,
    required this.searchFocus,
    required this.selected,
    required this.counts,
    required this.onSelect,
  });

  final bool compact;
  final TextEditingController query;
  final FocusNode searchFocus;
  final SettingsSection? selected;
  final Map<SettingsSection, int>? counts;
  final ValueChanged<SettingsSection> onSelect;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final groups = <String, List<SettingsSection>>{};
    for (final section in SettingsSection.values) {
      (groups[section.group] ??= []).add(section);
    }
    final search = Semantics(
      textField: true,
      label: 'Search settings',
      child: TextField(
        key: const Key('settings.search'),
        controller: query,
        focusNode: searchFocus,
        style: labelStyle(context),
        cursorColor: wb.chromeText,
        decoration: InputDecoration(
          isDense: true,
          hintText: 'Search',
          hintStyle: descriptionStyle(context),
          prefixIcon: Icon(Icons.search, size: 16, color: wb.chromeLabel),
          prefixIconConstraints: const BoxConstraints(minWidth: 30),
          filled: true,
          fillColor: wb.control,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: wb.controlEdge, width: wb.hairline),
            borderRadius: BorderRadius.circular(wb.radius),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: wb.focus),
            borderRadius: BorderRadius.circular(wb.radius),
          ),
        ),
      ),
    );
    final list = ListView(
      key: const Key('settings.navigation'),
      padding: EdgeInsets.fromLTRB(10, compact ? 0 : 14, 10, 14),
      children: [
        if (!compact) search,
        for (final MapEntry(key: group, value: sections) in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
            child: Text(
              group.toUpperCase(),
              style: descriptionStyle(context)
                  .copyWith(fontSize: 10.5, letterSpacing: 0.8),
            ),
          ),
          for (final section in sections)
            _SectionTab(
              section: section,
              selected: section == selected,
              count: counts?[section],
              dimmed: counts != null && counts![section] == null,
              onTap: () => onSelect(section),
            ),
        ],
      ],
    );
    if (!compact) return list;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 0),
          child: search,
        ),
        Expanded(child: list),
      ],
    );
  }
}

class _SectionTab extends StatelessWidget {
  const _SectionTab({
    required this.section,
    required this.selected,
    required this.count,
    required this.dimmed,
    required this.onTap,
  });

  final SettingsSection section;
  final bool selected;
  final int? count;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: context.minTarget * 0.75),
      child: Hoverable(
        selected: selected,
        onTap: onTap,
        semanticLabel: count == null
            ? section.label
            : '${section.label}, $count matches',
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                section.label,
                style: labelStyle(context).copyWith(
                  color: dimmed ? wb.chromeDescription : null,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
            ),
            if (count case final n?)
              Text('$n', style: monoStyle(context, size: 11)),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, this.subtitle, this.onClose});

  final String title;
  final String? subtitle;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 18, 12, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(title, style: headingStyle(context)),
              ),
              if (subtitle case final s?)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(s, style: descriptionStyle(context)),
                ),
            ],
          ),
        ),
        if (onClose != null)
          IconButton(
            tooltip: 'Close settings (Esc)',
            onPressed: onClose,
            color: context.wb.chromeLabel,
            icon: const Icon(Icons.close, size: 18),
          ),
      ],
    ),
  );
}

/// Settings grouped by their sub-panel, in registry order.
List<Widget> settingPanels(
  List<SettingDef<Object>> settings, {
  String? highlight,
}) {
  final groups = <String, List<SettingDef<Object>>>{};
  for (final setting in settings) {
    (groups[setting.group] ??= []).add(setting);
  }
  return [
    for (final MapEntry(key: group, value: items) in groups.entries)
      SettingsPanel(
        key: ValueKey('panel:$group'),
        title: group,
        children: [
          for (final setting in items)
            SettingTile(setting, highlight: highlight),
        ],
      ),
  ];
}

class _SectionPage extends StatelessWidget {
  const _SectionPage({
    super.key,
    required this.section,
    required this.scroll,
    required this.extra,
    required this.messages,
    required this.onClose,
  });

  final SettingsSection section;
  final ScrollController scroll;
  final List<Widget> Function(BuildContext, ThemeMessages)? extra;
  final ThemeMessages messages;
  final VoidCallback? onClose;

  bool get _extraFirst =>
      section == SettingsSection.theme || section == SettingsSection.system;

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final settings = settingsFor(section);
    final modified = settings.where(store.isModified).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          title: section.label,
          subtitle: section.description,
          onClose: onClose,
        ),
        Expanded(
          child: ListView(
            key: const Key('settings.content'),
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            children: [
              if (section == SettingsSection.layout) const LayoutPresets(),
              if (_extraFirst)
                ...?extra?.call(context, messages),
              ...settingPanels(settings),
              if (!_extraFirst)
                ...?extra?.call(context, messages),
              if (modified.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: SettingsButton(
                    'Reset ${section.label} to defaults',
                    icon: Icons.undo,
                    onPressed: () async {
                      for (final setting in modified) {
                        await store.resetValue(setting);
                      }
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Layout presets as a row of choices; editing any Layout value afterwards
/// shows the layout as custom.
class LayoutPresets extends StatelessWidget {
  const LayoutPresets({super.key});

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final current = store.layoutPreset;
    return SettingsPanel(
      title: 'Presets',
      subtitle: current == null ? 'Custom layout' : current.label,
      children: [
        SettingRow(
          label: 'Layout',
          description: current?.description ??
              'Your own arrangement; pick a preset to start over',
          control: ChoiceControl(
            label: 'Layout preset',
            choices: [
              for (final preset in layoutPresets)
                (value: preset.id, label: preset.label),
            ],
            value: current?.id ?? '',
            onChanged: (id) => store.applyLayoutPreset(
              layoutPresets.firstWhere((preset) => preset.id == id),
            ),
          ),
        ),
      ],
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({
    required this.query,
    required this.hits,
    required this.scroll,
    required this.messages,
    required this.onOpen,
    required this.onClose,
  });

  final String query;
  final List<SettingsHit> hits;
  final ScrollController scroll;
  final ThemeMessages messages;
  final ValueChanged<SettingsSection> onOpen;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final bySection = <SettingsSection, List<SettingsHit>>{};
    for (final hit in hits) {
      (bySection[hit.section] ??= []).add(hit);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          title: hits.isEmpty ? 'Nothing matches' : 'Results',
          subtitle: hits.isEmpty
              ? 'Try another word: settings, theme tokens and commands are all searched'
              : '${hits.length} for “$query”',
          onClose: onClose,
        ),
        Expanded(
          child: Semantics(
            liveRegion: true,
            label: '${hits.length} results',
            child: ListView(
              key: const Key('settings.content'),
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              children: [
                for (final MapEntry(key: section, value: items)
                    in bySection.entries)
                  SettingsPanel(
                    key: ValueKey('results:${section.name}'),
                    title: section.label,
                    trailing: SettingsButton(
                      'Open',
                      onPressed: () => onOpen(section),
                    ),
                    children: [
                      for (final hit in items)
                        switch (hit) {
                          SettingHit(:final setting) =>
                            SettingTile(setting, highlight: query),
                          TokenHit(:final spec) => TokenTile(
                            spec,
                            messages: messages,
                            highlight: query,
                          ),
                          CommandHit(:final command) => CommandTile(
                            command,
                            messages: messages,
                            highlight: query,
                          ),
                        },
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
