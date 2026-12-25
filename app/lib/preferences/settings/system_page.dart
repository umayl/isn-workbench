/// The Save & load page: where preferences live, whether the last change
/// was saved, and whole-file export, import and reset.
library;

import 'package:flutter/material.dart';

import '../preferences_scope.dart';
import '../preferences_store.dart';
import 'controls.dart';
import 'files.dart';
import 'theme_pages.dart';

List<Widget> systemPanels(BuildContext context, ThemeMessages messages) => [
  _StoragePanel(messages: messages),
];

String _time(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

class _StoragePanel extends StatelessWidget {
  const _StoragePanel({required this.messages});

  final ThemeMessages messages;

  void _say(String title, {bool error = false}) =>
      messages.value = (title: title, issues: const [], error: error);

  Future<void> _import(LocalPreferencesStore store, String? text) async {
    if (text == null) return;
    try {
      await store.import(text);
      _say('Preferences imported');
    } on PreferencesRejected catch (rejected) {
      messages.value = (title: rejected.message, issues: rejected.issues, error: true);
    }
  }

  Future<void> _reset(BuildContext context, LocalPreferencesStore store) async {
    final wb = context.wb;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => Theme(
        data: wb.material(),
        child: AlertDialog(
          backgroundColor: wb.chromePanel,
          title: const Text('Reset every preference?'),
          content: const Text(
            'Settings, shortcuts and the theme choice return to their '
            'defaults, and custom and imported themes are removed. Export '
            'first to keep a copy.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('Reset everything'),
            ),
          ],
        ),
      ),
    );
    if (confirmed ?? false) {
      await store.resetAll();
      _say('Everything is back to the defaults');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final status = store.status;
    final wb = context.wb;
    final saved = status.problem ??
        (!status.persistent
            ? 'Not saved: this browser or device keeps nothing'
            : status.savedAt != null
            ? 'Saved at ${_time(status.savedAt!)}'
            : 'Saved; nothing changed since opening');
    return SettingsPanel(
      key: const ValueKey('system:storage'),
      title: 'Preferences file',
      subtitle: saved,
      children: [
        ValueListenableBuilder(
          valueListenable: messages,
          builder: (context, message, _) => message == null
              ? const SizedBox.shrink()
              : MessageBox(message, onDismiss: () => messages.value = null),
        ),
        SettingRow(
          label: 'Location',
          description: 'Every change is written here at once',
          control: SelectableText(
            status.location,
            style: monoStyle(context, size: 11.5),
          ),
        ),
        SettingRow(
          label: 'State',
          control: Semantics(
            liveRegion: true,
            child: Text(
              saved,
              style: labelStyle(context).copyWith(
                color: status.problem == null ? null : wb.error,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 4,
          children: [
            SettingsButton(
              'Export everything…',
              icon: Icons.ios_share,
              onPressed: () async {
                final result = await saveJsonText(
                  'isn-workbench-preferences.json',
                  store.export(),
                );
                if (result != null) _say('Preferences: $result');
              },
            ),
            SettingsButton(
              'Import file…',
              icon: Icons.file_open_outlined,
              onPressed: () async => _import(store, await openJsonText()),
            ),
            SettingsButton(
              'Paste…',
              icon: Icons.content_paste,
              onPressed: () async => _import(
                store,
                await pasteJson(
                  context,
                  'Paste preferences',
                  '{ "format": "isn-workbench-preferences", … }',
                ),
              ),
            ),
            SettingsButton(
              'Reset everything…',
              icon: Icons.restart_alt,
              onPressed: () => _reset(context, store),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, left: 10),
          child: Text(
            'An import replaces everything or changes nothing: a file that '
            'fails validation is refused whole.',
            style: descriptionStyle(context),
          ),
        ),
      ],
    );
  }
}
