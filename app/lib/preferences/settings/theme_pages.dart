/// The Theme, Type and Motion pages: the theme library with import and
/// export, contrast, and every token by region. Built-in and imported
/// themes are never changed; the first edit makes a custom copy.
library;

import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../contracts/workbench.dart';
import '../preferences_scope.dart';
import '../preferences_store.dart';
import '../settings_schema.dart';
import '../theme_document.dart';
import '../workbench_theme.dart';
import 'controls.dart';
import 'settings_search.dart';

const _themeType = XTypeGroup(
  label: 'ISN theme',
  extensions: ['json'],
  mimeTypes: ['application/json'],
  uniformTypeIdentifiers: ['public.json'],
);

/// The last rejection or warning list, shown above the theme library until
/// the next action.
final class ThemeMessages extends ValueNotifier<ThemeMessage?> {
  ThemeMessages() : super(null);
}

typedef ThemeMessage = ({String title, List<ThemeIssue> issues, bool error});

Future<void> _guard(ThemeMessages messages, Future<void> Function() action) async {
  try {
    messages.value = null;
    await action();
  } on PreferencesRejected catch (rejected) {
    messages.value = (
      title: rejected.message,
      issues: rejected.issues,
      error: true,
    );
  }
}

/// Validates [source] and installs and selects it. Warnings (such as a
/// contrast shortfall) are reported but don't block the theme.
Future<void> importThemeSource(
  LocalPreferencesStore store,
  ThemeMessages messages,
  String source,
) => _guard(messages, () async {
  final id = await store.installTheme(source);
  await store.selectTheme(CommunityTheme(id));
  final warnings = store.storedTheme(id)!.document.validate();
  if (warnings.isNotEmpty) {
    messages.value = (
      title: 'Imported with ${warnings.length} '
          '${warnings.length == 1 ? 'warning' : 'warnings'}',
      issues: warnings,
      error: false,
    );
  }
});

List<Widget> themePanels(BuildContext context, ThemeMessages messages) => [
  ThemeLibraryPanel(messages: messages),
  const ContrastPanel(),
  for (final region in ThemeRegion.values)
    if (region != ThemeRegion.motion)
      if (_tokens(SettingsSection.theme, region) case final specs
          when specs.isNotEmpty)
        SettingsPanel(
          key: ValueKey('region:${region.name}'),
          title: region.label,
          subtitle: region.description,
          initiallyOpen: false,
          children: [
            for (final spec in specs) TokenTile(spec, messages: messages),
          ],
        ),
];

List<Widget> typePanels(BuildContext context, ThemeMessages messages) => [
  for (final group in ['Faces', 'Theme sizes'])
    SettingsPanel(
      key: ValueKey('type:$group'),
      title: group,
      subtitle: group == 'Faces'
          ? 'Bundled faces only, so every reading renders the same everywhere'
          : 'Saved in the theme; the Sizes panel scales them',
      children: [
        for (final spec in tokensFor(SettingsSection.type))
          if (tokenGroup(spec) == group) TokenTile(spec, messages: messages),
      ],
    ),
];

List<Widget> motionPanels(BuildContext context, ThemeMessages messages) => [
  SettingsPanel(
    key: const ValueKey('motion:tokens'),
    title: 'Theme motion',
    subtitle: 'Each movement and what it becomes under reduced motion',
    initiallyOpen: false,
    children: [
      for (final spec in tokensFor(SettingsSection.motion))
        TokenTile(spec, messages: messages),
    ],
  ),
];

List<TokenSpec> _tokens(SettingsSection section, ThemeRegion region) => [
  for (final spec in tokensFor(section))
    if (spec.region == region) spec,
];

typedef _Option = ({ThemeSelection selection, ThemeDocument document, StoredTheme? stored});

class ThemeLibraryPanel extends StatelessWidget {
  const ThemeLibraryPanel({super.key, required this.messages});

  final ThemeMessages messages;

  Future<void> _importFile(LocalPreferencesStore store) async {
    final file = await openFile(acceptedTypeGroups: const [_themeType]);
    if (file == null) return;
    await importThemeSource(store, messages, await file.readAsString());
  }

  Future<void> _importPaste(BuildContext context, LocalPreferencesStore store) async {
    final text = await showDialog<String>(
      context: context,
      builder: (dialog) => _PasteDialog(theme: WorkbenchTheme.of(context)),
    );
    if (text != null && text.trim().isNotEmpty) {
      await importThemeSource(store, messages, text);
    }
  }

  Future<void> _export(BuildContext context, ThemeDocument document) async {
    final text = document.encode();
    final fileName = '${document.name.replaceAll(RegExp(r'[^\w-]+'), '-')}.json';
    if (!kIsWeb) {
      final location = await getSaveLocation(
        acceptedTypeGroups: const [_themeType],
        suggestedName: fileName,
      );
      if (location == null) return;
      await XFile.fromData(
        utf8.encode(text),
        mimeType: 'application/json',
        name: fileName,
      ).saveTo(location.path);
      messages.value = (title: 'Exported to ${location.path}', issues: const [], error: false);
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    messages.value = (title: 'Copied “${document.name}” to the clipboard', issues: const [], error: false);
  }

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final options = <_Option>[
      for (final scheme in BuiltInScheme.values.reversed)
        (selection: BuiltInTheme(scheme), document: store.builtIn(scheme), stored: null),
      for (final stored in store.themes)
        (selection: CommunityTheme(stored.id), document: stored.document, stored: stored),
    ];
    final current = store.themeSelection;
    bool isCurrent(ThemeSelection s) => switch ((s, current)) {
      (BuiltInTheme(scheme: final a), BuiltInTheme(scheme: final b)) => a == b,
      (CommunityTheme(contentId: final a), CommunityTheme(contentId: final b)) => a == b,
      _ => false,
    };
    return SettingsPanel(
      key: const ValueKey('theme:library'),
      title: 'Themes',
      subtitle: store.theme.name,
      children: [
        ValueListenableBuilder(
          valueListenable: messages,
          builder: (context, message, _) => message == null
              ? const SizedBox.shrink()
              : _MessageBox(message, onDismiss: () => messages.value = null),
        ),
        for (final option in options)
          _ThemeOption(
            option: option,
            selected: isCurrent(option.selection),
            onSelect: () => _guard(messages, () => store.selectTheme(option.selection)),
            onDuplicate: () => _guard(messages, () async {
              final id = await store.putTheme(store.duplicate(option.document));
              await store.selectTheme(CommunityTheme(id));
            }),
            onExport: () => _export(context, option.document),
            onRemove: option.stored == null
                ? null
                : () => _guard(messages, () => store.removeTheme(option.stored!.id)),
          ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 4,
          children: [
            SettingsButton(
              'Import theme file…',
              icon: Icons.file_open_outlined,
              onPressed: () => _importFile(store),
            ),
            SettingsButton(
              'Paste theme…',
              icon: Icons.content_paste,
              onPressed: () => _importPaste(context, store),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, left: 10),
          child: Text(
            'Imported and custom themes change only this workbench; the site '
            'always uses the built-in tokens.',
            style: descriptionStyle(context),
          ),
        ),
      ],
    );
  }
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption({
    required this.option,
    required this.selected,
    required this.onSelect,
    required this.onDuplicate,
    required this.onExport,
    required this.onRemove,
  });

  final _Option option;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onDuplicate;
  final VoidCallback onExport;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final document = option.document;
    final kind = switch (option.stored?.origin) {
      null => 'built-in',
      ThemeOrigin.custom => 'custom',
      ThemeOrigin.imported => 'imported',
    };
    final failing = document.contrast().where((c) => !c.passes).length;
    Widget swatch(String path) => Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: toColor(document.tryColour(path) ?? const Rgba(255, 0, 255)),
        border: Border.all(color: context.wb.chromeEdge, width: context.wb.hairline),
      ),
    );
    return Hoverable(
      selected: selected,
      onTap: onSelect,
      semanticLabel: '${document.name}, $kind${selected ? ', in use' : ''}',
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          for (final path in [
            'global.surface.ground',
            'global.ink.1',
            'global.meaning.current',
            'global.meaning.error',
          ]) ...[swatch(path), const SizedBox(width: 2)],
          const SizedBox(width: 10),
          Expanded(
            child: Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  document.name,
                  style: labelStyle(context).copyWith(
                    fontWeight: selected ? FontWeight.w600 : null,
                  ),
                ),
                SettingBadge(kind),
                SettingBadge(document.scheme),
                if (failing > 0)
                  SettingBadge(
                    '$failing below AA',
                    failing: true,
                    tooltip: 'See Contrast for each pair',
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Duplicate to edit',
            onPressed: onDuplicate,
            iconSize: 15,
            color: context.wb.chromeLabel,
            icon: const Icon(Icons.copy_outlined),
          ),
          IconButton(
            tooltip: kIsWeb ? 'Copy as JSON' : 'Export…',
            onPressed: onExport,
            iconSize: 15,
            color: context.wb.chromeLabel,
            icon: const Icon(Icons.ios_share),
          ),
          if (onRemove != null)
            IconButton(
              tooltip: 'Remove',
              onPressed: onRemove,
              iconSize: 15,
              color: context.wb.chromeLabel,
              icon: const Icon(Icons.delete_outline),
            )
          else
            const SizedBox(width: 40),
        ],
      ),
    );
  }
}

class _MessageBox extends StatelessWidget {
  const _MessageBox(this.message, {required this.onDismiss});

  final ThemeMessage message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final colour = message.error ? wb.error : wb.chromeDescription;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: colour, width: 2)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(message.title, style: labelStyle(context).copyWith(color: colour)),
                  for (final issue in message.issues.take(12))
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${issue.level.name}  ',
                              style: TextStyle(
                                color: issue.level == IssueLevel.error
                                    ? wb.error
                                    : wb.chromeLabel,
                              ),
                            ),
                            TextSpan(text: '${issue.path}  ', style: monoStyle(context, size: 11)),
                            TextSpan(text: issue.message),
                          ],
                        ),
                        style: descriptionStyle(context),
                      ),
                    ),
                  if (message.issues.length > 12)
                    Text('and ${message.issues.length - 12} more', style: descriptionStyle(context)),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Dismiss',
              onPressed: onDismiss,
              iconSize: 14,
              color: wb.chromeLabel,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}

class _PasteDialog extends StatefulWidget {
  const _PasteDialog({required this.theme});

  final WorkbenchTheme theme;

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wb = widget.theme;
    return Theme(
      data: wb.material(),
      child: AlertDialog(
        backgroundColor: wb.chromePanel,
        title: const Text('Paste a theme'),
        content: SizedBox(
          width: 520,
          child: TextField(
            controller: _text,
            autofocus: true,
            maxLines: 14,
            style: TextStyle(
              fontFamily: wb.font('global.font.notation'),
              fontSize: 12,
              color: wb.chromeText,
            ),
            decoration: const InputDecoration(
              hintText: '{ "format": "isn-theme", … }',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_text.text),
            child: const Text('Check and import'),
          ),
        ],
      ),
    );
  }
}

/// Every WCAG pair the theme declares, failing ones first.
class ContrastPanel extends StatelessWidget {
  const ContrastPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final checks = PreferencesScope.of(context).theme.contrast()
      ..sort((a, b) => (a.ratio / a.minimum).compareTo(b.ratio / b.minimum));
    final failing = checks.where((c) => !c.passes).length;
    return SettingsPanel(
      key: const ValueKey('theme:contrast'),
      title: 'Contrast',
      subtitle: failing == 0
          ? 'All ${checks.length} pairs meet WCAG AA'
          : '$failing of ${checks.length} pairs below WCAG AA',
      initiallyOpen: failing > 0,
      children: [
        for (final check in checks)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Container(
                  width: 54,
                  height: 20,
                  alignment: Alignment.center,
                  color: toColor(check.backdrop),
                  child: Text(
                    'Ag',
                    style: TextStyle(color: toColor(check.foreground), fontSize: 12),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${themeSchemaByPath[check.token]?.label ?? check.token} on '
                    '${themeSchemaByPath[check.background]?.label ?? check.background}',
                    style: labelStyle(context),
                  ),
                ),
                SettingBadge(
                  '${check.ratio.toStringAsFixed(1)}:1 / ${check.minimum}',
                  failing: !check.passes,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One theme token with the editor its kind needs.
class TokenTile extends StatelessWidget {
  const TokenTile(this.spec, {super.key, required this.messages, this.highlight});

  final TokenSpec spec;
  final ThemeMessages messages;
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final document = store.theme;
    final base = store.builtIn(
      document.isDark ? BuiltInScheme.dark : BuiltInScheme.light,
    );
    final value = document.raw(spec.path);
    void edit(Object? next) =>
        _guard(messages, () => store.editTheme(spec.path, next));
    final badges = <Widget>[
      if (spec.sharing == Sharing.shared)
        const SettingBadge('shared', tooltip: 'The site uses the built-in value'),
      if (spec.sharing == Sharing.siteOnly)
        const SettingBadge('site only', tooltip: 'Exported for the site; not drawn here'),
      if (ThemeDocument.aliasTarget(value) case final target?)
        SettingBadge('→ ${themeSchemaByPath[target]?.label ?? target}'),
      for (final check in document.contrast())
        if (check.token == spec.path && !check.passes)
          SettingBadge(
            '${check.ratio.toStringAsFixed(1)}:1',
            failing: true,
            tooltip: 'Below ${check.minimum}:1 on ${check.background}',
          ),
    ];
    final Widget control = switch (spec.kind) {
      TokenKind.colour => _ColourField(
        label: spec.label,
        colour: document.tryColour(spec.path),
        onChanged: edit,
      ),
      TokenKind.number => NumberControl(
        label: spec.label,
        value: document.number(spec.path),
        min: spec.min ?? 0,
        max: spec.max ?? 100,
        step: ((spec.max ?? 100) - (spec.min ?? 0)) <= 4 ? 0.05 : 1,
        decimals: ((spec.max ?? 100) - (spec.min ?? 0)) <= 4 ? 2 : 0,
        unit: spec.unit ?? '',
        onChanged: edit,
      ),
      TokenKind.font => ChoiceControl(
        label: spec.label,
        choices: [for (final font in bundledFonts) (value: font, label: font)],
        value: document.font(spec.path),
        onChanged: edit,
      ),
      TokenKind.motion => _MotionField(
        name: spec.path.substring('motion.'.length),
        value: value,
        onChanged: (key, next) => _guard(
          messages,
          () => store.editTheme('${spec.path}.$key', next),
        ),
      ),
    };
    final modified = !_same(value, base.raw(spec.path));
    return SettingRow(
      label: spec.label,
      description: spec.description,
      highlight: highlight,
      badges: badges,
      control: control,
      modified: modified,
      onReset: () => edit(base.raw(spec.path)),
    );
  }
}

bool _same(Object? a, Object? b) => switch ((a, b)) {
  (final Map<dynamic, dynamic> x, final Map<dynamic, dynamic> y) =>
    x.length == y.length && x.keys.every((k) => _same(x[k], y[k])),
  (final List<dynamic> x, final List<dynamic> y) =>
    x.length == y.length &&
        [for (var i = 0; i < x.length; i++) i].every((i) => _same(x[i], y[i])),
  (final num x, final num y) => x == y,
  _ => a == b,
};

class _ColourField extends StatefulWidget {
  const _ColourField({
    required this.label,
    required this.colour,
    required this.onChanged,
  });

  final String label;
  final Rgba? colour;
  final ValueChanged<String> onChanged;

  @override
  State<_ColourField> createState() => _ColourFieldState();
}

class _ColourFieldState extends State<_ColourField> {
  late final _text = TextEditingController(text: widget.colour?.hex ?? '');
  final _focus = FocusNode();
  bool _invalid = false;

  @override
  void didUpdateWidget(_ColourField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && widget.colour != old.colour) {
      _text.text = widget.colour?.hex ?? '';
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final parsed = Rgba.tryParse(_text.text.trim());
    setState(() => _invalid = parsed == null);
    if (parsed != null && parsed != widget.colour) widget.onChanged(parsed.hex);
  }

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: widget.colour == null ? null : toColor(widget.colour!),
            border: Border.all(color: wb.controlEdge, width: wb.hairline),
            borderRadius: BorderRadius.circular(wb.radius),
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 120,
          height: 26,
          child: Semantics(
            label: '${widget.label} colour',
            textField: true,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              style: monoStyle(context, size: 12),
              cursorColor: wb.chromeText,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: wb.control,
                contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                errorText: null,
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(
                    color: _invalid ? wb.error : wb.controlEdge,
                    width: wb.hairline,
                  ),
                  borderRadius: BorderRadius.circular(wb.radius),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: _invalid ? wb.error : wb.focus),
                  borderRadius: BorderRadius.circular(wb.radius),
                ),
              ),
              onSubmitted: (_) => _commit(),
              onTapOutside: (_) {
                if (_focus.hasFocus) {
                  _commit();
                  _focus.unfocus();
                }
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _MotionField extends StatelessWidget {
  const _MotionField({
    required this.name,
    required this.value,
    required this.onChanged,
  });

  final String name;
  final Object? value;
  final void Function(String key, Object? value) onChanged;

  @override
  Widget build(BuildContext context) {
    final map = value is Map ? value as Map : const {};
    final reduced = map['reduced'] is Map ? map['reduced'] as Map : const {};
    final mode = '${reduced['mode'] ?? 'crossfade'}';
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (map['duration'] case final num duration)
          NumberControl(
            label: '$name duration',
            value: duration.toDouble(),
            min: 0,
            max: 2000,
            step: 10,
            unit: 'ms',
            width: 130,
            onChanged: (v) => onChanged('duration', v.round()),
          )
        else if (map['stiffness'] case final num stiffness)
          NumberControl(
            label: '$name stiffness',
            value: stiffness.toDouble(),
            min: 20,
            max: 600,
            step: 5,
            width: 130,
            onChanged: (v) => onChanged('stiffness', v),
          ),
        ChoiceControl(
          label: '$name under reduced motion',
          choices: const [
            (value: 'instant', label: 'Instant'),
            (value: 'crossfade', label: 'Fade'),
          ],
          value: mode,
          onChanged: (v) => onChanged(
            'reduced',
            v == 'instant'
                ? {'mode': 'instant'}
                : {'mode': 'crossfade', 'duration': reduced['duration'] ?? 160},
          ),
        ),
      ],
    );
  }
}
