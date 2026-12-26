/// The Keyboard page: every command by scope with its shortcuts. Click a
/// shortcut's + to record a new chord; the §76 rules and conflicts are
/// checked as you press it.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../keymap.dart';
import '../keymap_flutter.dart';
import '../preferences_scope.dart';
import '../preferences_store.dart';
import '../theme_document.dart';
import 'controls.dart';
import 'files.dart';
import 'theme_pages.dart';

List<Widget> keyboardPanels(BuildContext context, ThemeMessages messages) {
  final store = PreferencesScope.of(context);
  final keymap = store.keymap;
  final conflicts = keymap.conflicts();
  return [
    _KeymapTools(messages: messages, conflicts: conflicts.length),
    for (final scope in CommandScope.values)
      if ([
        for (final command in commandCatalogue)
          if (command.scope == scope && command.availableOn(store.platform))
            command,
      ] case final commands when commands.isNotEmpty)
        SettingsPanel(
          key: ValueKey('keys:${scope.name}'),
          title: scope.label,
          subtitle: '${commands.length} commands',
          children: [
            for (final command in commands)
              CommandTile(command, messages: messages),
          ],
        ),
  ];
}

class _KeymapTools extends StatelessWidget {
  const _KeymapTools({required this.messages, required this.conflicts});

  final ThemeMessages messages;
  final int conflicts;

  void _say(String title, {List<String> notes = const [], bool error = false}) =>
      messages.value = (
        title: title,
        issues: [
          for (final note in notes)
            (level: IssueLevel.warning, path: note, message: 'dropped'),
        ],
        error: error,
      );

  Future<void> _import(LocalPreferencesStore store, String? text) async {
    if (text == null) return;
    try {
      final dropped = await store.importKeymap(text);
      _say(
        dropped.isEmpty
            ? 'Keymap imported'
            : 'Keymap imported; ${dropped.length} bindings could not be used',
        notes: dropped,
      );
    } on PreferencesRejected catch (rejected) {
      _say(rejected.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final customised = store.keymap.overrides.length;
    return SettingsPanel(
      key: const ValueKey('keys:tools'),
      title: 'Keymap',
      subtitle: [
        customised == 0 ? 'Defaults' : '$customised customised',
        if (conflicts > 0) '$conflicts conflicts',
      ].join(' · '),
      children: [
        ValueListenableBuilder(
          valueListenable: messages,
          builder: (context, message, _) => message == null
              ? const SizedBox.shrink()
              : MessageBox(message, onDismiss: () => messages.value = null),
        ),
        Wrap(
          spacing: 4,
          children: [
            SettingsButton(
              'Import keymap file…',
              icon: Icons.file_open_outlined,
              onPressed: () async => _import(store, await openJsonText()),
            ),
            SettingsButton(
              'Paste keymap…',
              icon: Icons.content_paste,
              onPressed: () async => _import(
                store,
                await pasteJson(
                  context,
                  'Paste a keymap',
                  '{ "format": "isn-workbench-keymap", … }',
                ),
              ),
            ),
            SettingsButton(
              'Export keymap…',
              icon: Icons.ios_share,
              onPressed: () async {
                final result = await saveJsonText(
                  'isn-keymap.json',
                  store.exportKeymap(),
                );
                if (result != null) _say('Keymap: $result');
              },
            ),
            SettingsButton(
              'Reset all shortcuts',
              icon: Icons.undo,
              onPressed: customised == 0
                  ? null
                  : () => store.setKeymap(store.keymap.resetAll()),
            ),
          ],
        ),
      ],
    );
  }
}

/// One command: its shortcuts as removable keycaps and a + to record.
class CommandTile extends StatefulWidget {
  const CommandTile(this.command, {super.key, required this.messages, this.highlight});

  final CommandSpec command;
  final ThemeMessages messages;
  final String? highlight;

  @override
  State<CommandTile> createState() => _CommandTileState();
}

class _CommandTileState extends State<CommandTile> {
  bool _recording = false;
  String? _problem;

  Future<void> _record(KeyChord chord) async {
    final store = PreferencesScope.of(context);
    final command = widget.command;
    final problem = chord.problem(command.scope, store.platform);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final current = store.keymap.bindings(command.id);
    setState(() {
      _recording = false;
      _problem = null;
    });
    if (current.contains(chord)) return;
    await store.setKeymap(
      store.keymap.withBindings(command.id, [...current, chord]),
    );
  }

  Future<void> _remove(KeyChord chord) {
    final store = PreferencesScope.of(context);
    final current = store.keymap.bindings(widget.command.id);
    return store.setKeymap(
      store.keymap.withBindings(
        widget.command.id,
        [for (final c in current) if (c != chord) c],
      ),
    );
  }

  /// Takes [chord] away from every other command that would fire with it.
  Future<void> _claim(KeyChord chord) async {
    final store = PreferencesScope.of(context);
    var keymap = store.keymap;
    for (final other in keymap.boundTo(
      chord,
      widget.command.scope,
      except: widget.command.id,
    )) {
      keymap = keymap.withBindings(other, [
        for (final c in keymap.bindings(other)) if (c != chord) c,
      ]);
    }
    await store.setKeymap(keymap);
  }

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final command = widget.command;
    final platform = store.platform;
    final chords = store.keymap.bindings(command.id);
    final conflicts = store.keymap.conflictsFor(command.id);
    final wb = context.wb;
    return SettingRow(
      label: command.label,
      description: _problem ??
          (command.locked ? command.lockReason : command.description),
      highlight: widget.highlight,
      modified: store.keymap.isCustomised(command.id),
      onReset: () => store.setKeymap(store.keymap.reset(command.id)),
      badges: [
        if (command.locked) const SettingBadge('fixed'),
        if (command.whileTyping) const SettingBadge('works while typing'),
        for (final conflict in conflicts)
          SettingBadge(
            '${conflict.chord.label(platform)} also '
            '${commandsById[conflict.other]?.label ?? conflict.other}',
            failing: true,
          ),
      ],
      control: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final chord in chords)
            _Keycap(
              label: chord.label(platform),
              conflicted: conflicts.any((c) => c.chord == chord),
              onRemove: command.locked ? null : () => _remove(chord),
              onClaim: conflicts.any((c) => c.chord == chord)
                  ? () => _claim(chord)
                  : null,
            ),
          if (chords.isEmpty && !_recording)
            Text('No shortcut', style: descriptionStyle(context)),
          if (_recording)
            _Recorder(
              platform: platform,
              onChord: _record,
              onCancel: () => setState(() {
                _recording = false;
                _problem = null;
              }),
            )
          else if (!command.locked)
            IconButton(
              tooltip: 'Add a shortcut for ${command.label}',
              onPressed: () => setState(() => _recording = true),
              iconSize: 15,
              color: wb.chromeLabel,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
    );
  }
}

class _Keycap extends StatelessWidget {
  const _Keycap({
    required this.label,
    required this.conflicted,
    required this.onRemove,
    required this.onClaim,
  });

  final String label;
  final bool conflicted;
  final VoidCallback? onRemove;
  final VoidCallback? onClaim;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    return Container(
      padding: const EdgeInsets.only(left: 7),
      decoration: BoxDecoration(
        color: wb.control,
        border: Border.all(
          color: conflicted ? wb.error : wb.controlEdge,
          width: wb.hairline,
        ),
        borderRadius: BorderRadius.circular(wb.radius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(label, style: monoStyle(context, size: 12))),
          if (onClaim != null)
            IconButton(
              tooltip: 'Use $label only here',
              onPressed: onClaim,
              iconSize: 13,
              visualDensity: VisualDensity.compact,
              color: wb.error,
              icon: const Icon(Icons.priority_high),
            ),
          if (onRemove != null)
            IconButton(
              tooltip: 'Remove $label',
              onPressed: onRemove,
              iconSize: 13,
              visualDensity: VisualDensity.compact,
              color: wb.chromeLabel,
              icon: const Icon(Icons.close),
            )
          else
            const SizedBox(width: 7),
        ],
      ),
    );
  }
}

/// Listens for the next chord. Esc cancels, so Esc itself is not recordable.
class _Recorder extends StatefulWidget {
  const _Recorder({
    required this.platform,
    required this.onChord,
    required this.onCancel,
  });

  final KeymapPlatform platform;
  final ValueChanged<KeyChord> onChord;
  final VoidCallback onCancel;

  @override
  State<_Recorder> createState() => _RecorderState();
}

class _RecorderState extends State<_Recorder> {
  final _focus = FocusNode(debugLabel: 'shortcut recorder');

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeymapPlatform get platform => widget.platform;
  ValueChanged<KeyChord> get onChord => widget.onChord;
  VoidCallback get onCancel => widget.onCancel;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    return Focus(
      focusNode: _focus,
      onFocusChange: (focused) {
        if (!focused) onCancel();
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          onCancel();
          return KeyEventResult.handled;
        }
        if (chordFromEvent(event, platform) case final chord?) {
          onChord(chord);
        }
        return KeyEventResult.handled;
      },
      child: Semantics(
        liveRegion: true,
        label: 'Recording a shortcut. Press the keys, or Escape to cancel.',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            border: Border.all(color: wb.focus),
            borderRadius: BorderRadius.circular(wb.radius),
          ),
          child: Text('Press keys… (Esc cancels)', style: labelStyle(context)),
        ),
      ),
    );
  }
}
