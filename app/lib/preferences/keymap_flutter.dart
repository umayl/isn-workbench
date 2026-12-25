/// The keymap in Flutter: chords to [ShortcutActivator]s, and key events
/// back to chords for capture in Settings › Keyboard.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'keymap.dart';

KeymapPlatform currentKeymapPlatform() => (
  mac: defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS,
  web: kIsWeb,
);

final _named = <String, LogicalKeyboardKey>{
  'Escape': LogicalKeyboardKey.escape,
  'Tab': LogicalKeyboardKey.tab,
  'Enter': LogicalKeyboardKey.enter,
  'Space': LogicalKeyboardKey.space,
  'Backspace': LogicalKeyboardKey.backspace,
  'Delete': LogicalKeyboardKey.delete,
  'Insert': LogicalKeyboardKey.insert,
  'ArrowUp': LogicalKeyboardKey.arrowUp,
  'ArrowDown': LogicalKeyboardKey.arrowDown,
  'ArrowLeft': LogicalKeyboardKey.arrowLeft,
  'ArrowRight': LogicalKeyboardKey.arrowRight,
  'PageUp': LogicalKeyboardKey.pageUp,
  'PageDown': LogicalKeyboardKey.pageDown,
  'Home': LogicalKeyboardKey.home,
  'End': LogicalKeyboardKey.end,
  'ContextMenu': LogicalKeyboardKey.contextMenu,
  'Comma': LogicalKeyboardKey.comma,
  'Period': LogicalKeyboardKey.period,
  'Slash': LogicalKeyboardKey.slash,
  'Semicolon': LogicalKeyboardKey.semicolon,
  'Quote': LogicalKeyboardKey.quote,
  'BracketLeft': LogicalKeyboardKey.bracketLeft,
  'BracketRight': LogicalKeyboardKey.bracketRight,
  'Backslash': LogicalKeyboardKey.backslash,
  'Minus': LogicalKeyboardKey.minus,
  'Equal': LogicalKeyboardKey.equal,
  'Backquote': LogicalKeyboardKey.backquote,
  for (var f = 1; f <= 24; f++) 'F$f': _function(f),
};

LogicalKeyboardKey _function(int n) =>
    LogicalKeyboardKey.findKeyByKeyId(LogicalKeyboardKey.f1.keyId + n - 1)!;

LogicalKeyboardKey? logicalKeyFor(String name) {
  if (_named[name] case final key?) return key;
  if (RegExp(r'^[A-Z]$').hasMatch(name)) {
    return LogicalKeyboardKey.findKeyByKeyId(name.toLowerCase().codeUnitAt(0));
  }
  if (RegExp(r'^[0-9]$').hasMatch(name)) {
    return LogicalKeyboardKey.findKeyByKeyId(name.codeUnitAt(0));
  }
  return null;
}

/// `Plus` is a character, not a key: it is Shift+= on most layouts.
ShortcutActivator activatorFor(KeyChord chord, KeymapPlatform platform) {
  final m = chord.modifiersOn(platform);
  if (chord.key == 'Plus') {
    return CharacterActivator(
      '+',
      control: m.control,
      meta: m.meta,
      alt: m.alt,
    );
  }
  return SingleActivator(
    logicalKeyFor(chord.key)!,
    control: m.control,
    meta: m.meta,
    alt: m.alt,
    shift: m.shift,
  );
}

/// Shortcuts for every bound command that has an intent.
Map<ShortcutActivator, Intent> shortcutsFor(
  Keymap keymap,
  Map<String, Intent> intents, {
  CommandScope? scope,
}) => {
  for (final command in commandCatalogue)
    if ((scope == null || command.scope == scope) &&
        intents[command.id] != null)
      for (final chord in keymap.bindings(command.id))
        activatorFor(chord, keymap.platform): intents[command.id]!,
};

final _modifierKeys = {
  LogicalKeyboardKey.shift,
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.control,
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.alt,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.meta,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
  LogicalKeyboardKey.capsLock,
  LogicalKeyboardKey.fn,
};

/// The chord a key-down makes, or null for a lone modifier or an
/// unsupported key.
KeyChord? chordFromEvent(
  KeyEvent event,
  KeymapPlatform platform, {
  Set<LogicalKeyboardKey>? pressed,
}) {
  if (event is! KeyDownEvent) return null;
  final key = event.logicalKey;
  if (_modifierKeys.contains(key)) return null;
  final keys = pressed ?? HardwareKeyboard.instance.logicalKeysPressed;
  bool any(Set<LogicalKeyboardKey> set) => keys.any(set.contains);
  final control = any({
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.control,
  });
  final meta = any({
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.meta,
  });
  final alt = any({
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.alt,
  });
  final shift = any({
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.shift,
  });
  String? name;
  if (key == LogicalKeyboardKey.add ||
      key == LogicalKeyboardKey.numpadAdd ||
      event.character == '+') {
    name = 'Plus';
  } else if (key == LogicalKeyboardKey.numpadSubtract) {
    name = 'Minus';
  } else {
    for (final entry in _named.entries) {
      if (entry.value == key) name = entry.key;
    }
    final id = key.keyId;
    if (id >= 0x61 && id <= 0x7a) name = String.fromCharCode(id - 0x20);
    if (id >= 0x30 && id <= 0x39) name = String.fromCharCode(id);
  }
  if (name == null) return null;
  return KeyChord(
    name,
    primary: platform.mac ? meta : control,
    ctrl: platform.mac && control,
    alt: alt,
    shift: shift && name != 'Plus',
  );
}
