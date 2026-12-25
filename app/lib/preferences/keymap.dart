/// Command bindings (§76, §77): the catalogue, chord rules, conflicts and
/// per-command overrides.
library;

enum CommandScope {
  global('Everywhere'),
  scrubber('Scrubber'),
  trail('Trail'),
  canvas('Canvas'),
  editor('Notation editor');

  const CommandScope(this.label);

  final String label;
}

/// The platform family a binding is shown and matched on (§76 E).
typedef KeymapPlatform = ({bool mac, bool web});

const desktopPlatform = (mac: false, web: false);

/// One key with modifiers. `primary` is Ctrl, or Cmd on macOS.
final class KeyChord {
  const KeyChord(
    this.key, {
    this.primary = false,
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
  });

  /// Parses `Primary+Shift+P`, `Ctrl+Space`, `F6`, `Plus`.
  static KeyChord? tryParse(String text) {
    final parts = text.split('+').map((p) => p.trim()).toList();
    if (parts.isEmpty || parts.any((p) => p.isEmpty)) return null;
    final key = parts.removeLast();
    if (!keyNames.contains(key)) return null;
    var primary = false, ctrl = false, alt = false, shift = false;
    for (final modifier in parts) {
      switch (modifier) {
        case 'Primary':
          primary = true;
        case 'Ctrl':
          ctrl = true;
        case 'Alt':
          alt = true;
        case 'Shift':
          shift = true;
        default:
          return null;
      }
    }
    return KeyChord(key, primary: primary, ctrl: ctrl, alt: alt, shift: shift);
  }

  final String key;
  final bool primary;
  final bool ctrl;
  final bool alt;
  final bool shift;

  bool get hasModifier => primary || ctrl || alt || shift;

  bool get isPrintable => printableKeys.contains(key);

  bool get isLetterOrDigit => RegExp(r'^[A-Z0-9]$').hasMatch(key);

  /// The canonical stored form.
  String get id => [
    if (primary) 'Primary',
    if (ctrl) 'Ctrl',
    if (alt) 'Alt',
    if (shift) 'Shift',
    key,
  ].join('+');

  /// Physical modifiers on [platform]: Primary is Ctrl, or ⌘ on macOS.
  ({bool control, bool meta, bool alt, bool shift}) modifiersOn(
    KeymapPlatform platform,
  ) => (
    control: ctrl || (primary && !platform.mac),
    meta: primary && platform.mac,
    alt: alt,
    shift: shift,
  );

  /// Display text, e.g. `Ctrl+Shift+P` or `⇧⌘P`.
  String label(KeymapPlatform platform) {
    final m = modifiersOn(platform);
    final name = keyLabels[key] ?? key;
    if (platform.mac) {
      return [
        if (m.control) '⌃',
        if (m.alt) '⌥',
        if (m.shift) '⇧',
        if (m.meta) '⌘',
        name,
      ].join();
    }
    return [
      if (m.control) 'Ctrl',
      if (m.alt) 'Alt',
      if (m.shift) 'Shift',
      name,
    ].join('+');
  }

  /// Why this chord may not be bound in [scope], or null.
  String? problem(CommandScope scope, KeymapPlatform platform) {
    final m = modifiersOn(platform);
    if (!hasModifier && isLetterOrDigit) {
      return 'Bare letters and digits are never shortcuts; add Ctrl or ${platform.mac ? '⌘' : 'Alt'}.';
    }
    if (!platform.mac && m.control && m.alt && isPrintable) {
      return 'Ctrl+Alt with a character types text on many keyboards (AltGr).';
    }
    if (platform.mac && m.control && m.alt) {
      return 'Control+Option is reserved for VoiceOver.';
    }
    if (scope == CommandScope.editor && isPrintable && !m.control && !m.meta) {
      return 'In the editor a character key types text; add Ctrl or ⌘.';
    }
    if (scope == CommandScope.global &&
        !m.control &&
        !m.meta &&
        !m.alt &&
        (isPrintable || key == 'Space' || key == 'Enter' || key.startsWith('Arrow'))) {
      return 'An everywhere shortcut on this key would swallow typing and navigation.';
    }
    if (key == 'Tab' && !m.control && !m.meta) {
      return 'Tab moves focus and cannot be rebound.';
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is KeyChord && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => id;
}

final printableKeys = <String>{
  for (var c = 0x41; c <= 0x5A; c++) ...{String.fromCharCode(c)},
  for (var d = 0; d <= 9; d++) ...{'$d'},
  'Comma', 'Period', 'Slash', 'Semicolon', 'Quote', 'BracketLeft',
  'BracketRight', 'Backslash', 'Minus', 'Equal', 'Plus', 'Backquote',
};

final keyNames = <String>{
  ...printableKeys,
  for (var f = 1; f <= 24; f++) 'F$f',
  'Escape', 'Tab', 'Enter', 'Space', 'Backspace', 'Delete', 'Insert',
  'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'PageUp', 'PageDown',
  'Home', 'End', 'ContextMenu',
};

const keyLabels = {
  'Comma': ',', 'Period': '.', 'Slash': '/', 'Semicolon': ';', 'Quote': "'",
  'BracketLeft': '[', 'BracketRight': ']', 'Backslash': r'\', 'Minus': '−',
  'Equal': '=', 'Plus': '+', 'Backquote': '`', 'Escape': 'Esc',
  'ArrowUp': '↑', 'ArrowDown': '↓', 'ArrowLeft': '←', 'ArrowRight': '→',
  'PageUp': 'Page Up', 'PageDown': 'Page Down', 'ContextMenu': 'Menu',
  'Delete': 'Del', 'Backspace': 'Backspace',
};

/// A default binding, possibly limited to one platform family.
typedef DefaultBinding = ({String chord, bool nativeOnly, bool? mac});

final class CommandSpec {
  const CommandSpec(
    this.id,
    this.label,
    this.scope,
    this.defaults, {
    this.description = '',
    this.locked = false,
    this.lockReason,
    this.nativeOnly = false,
    this.whileTyping = false,
  });

  final String id;
  final String label;
  final CommandScope scope;
  final List<DefaultBinding> defaults;
  final String description;

  /// Cannot be unbound or changed (§76 F).
  final bool locked;
  final String? lockReason;

  /// The browser owns this action on the web (§76 A).
  final bool nativeOnly;

  /// Still fires while typing in the editor (§76 B).
  final bool whileTyping;

  bool availableOn(KeymapPlatform platform) => !(nativeOnly && platform.web);

  List<KeyChord> defaultsOn(KeymapPlatform platform) => [
    for (final binding in defaults)
      if (!(binding.nativeOnly && platform.web) &&
          (binding.mac == null || binding.mac == platform.mac))
        KeyChord.tryParse(binding.chord)!,
  ];
}

const _ariaSlider = 'Follows the WAI-ARIA slider pattern';

/// Every command with a default shortcut. Views, Export, Share, Import,
/// Solve with…, Apply and budget retry deliberately have none (§76 G).
const List<CommandSpec> commandCatalogue = [
  CommandSpec('study.save', 'Save Study', CommandScope.global,
      [(chord: 'Primary+S', nativeOnly: false, mac: null)],
      whileTyping: true),
  CommandSpec('study.open', 'Open Study…', CommandScope.global,
      [(chord: 'Primary+O', nativeOnly: false, mac: null)],
      whileTyping: true),
  CommandSpec('study.new', 'New Study', CommandScope.global,
      [(chord: 'Primary+N', nativeOnly: false, mac: null)],
      nativeOnly: true, description: 'The browser owns Ctrl+N on the web'),
  CommandSpec('study.saveCopy', 'Save a Copy…', CommandScope.global,
      [(chord: 'Primary+Shift+S', nativeOnly: false, mac: null)],
      nativeOnly: true),
  CommandSpec('settings.open', 'Settings', CommandScope.global,
      [(chord: 'Primary+Comma', nativeOnly: false, mac: null)]),
  CommandSpec('actions.search', 'Search actions', CommandScope.global, [
    (chord: 'Primary+K', nativeOnly: false, mac: null),
    (chord: 'Primary+Shift+P', nativeOnly: true, mac: null),
  ], whileTyping: true,
      description: 'Ctrl+Shift+P is kept as an alias in the native app'),
  CommandSpec('actions.forTarget', 'Actions for the focused target',
      CommandScope.global, [
    (chord: 'Shift+F10', nativeOnly: false, mac: null),
    (chord: 'ContextMenu', nativeOnly: false, mac: null),
  ], locked: true, lockReason: 'The keyboard equivalent of right-click'),
  CommandSpec('region.next', 'Next region', CommandScope.global,
      [(chord: 'F6', nativeOnly: false, mac: null)]),
  CommandSpec('region.previous', 'Previous region', CommandScope.global,
      [(chord: 'Shift+F6', nativeOnly: false, mac: null)]),
  CommandSpec('cancel', 'Cancel and return focus', CommandScope.global,
      [(chord: 'Escape', nativeOnly: false, mac: null)],
      locked: true, lockReason: 'Esc always cancels',
      description: 'In the editor, Esc then Tab leaves the editor'),
  CommandSpec('edit.undo', 'Undo', CommandScope.global,
      [(chord: 'Primary+Z', nativeOnly: false, mac: null)],
      description: 'Undo model edit appends a reverting edit; text undo '
          'stays in the editor'),
  CommandSpec('edit.redo', 'Redo', CommandScope.global, [
    (chord: 'Primary+Shift+Z', nativeOnly: false, mac: null),
    (chord: 'Primary+Y', nativeOnly: false, mac: false),
  ]),
  CommandSpec('scrubber.stepBack', 'Step coordinate back', CommandScope.scrubber, [
    (chord: 'ArrowLeft', nativeOnly: false, mac: null),
    (chord: 'ArrowDown', nativeOnly: false, mac: null),
  ], locked: true, lockReason: _ariaSlider),
  CommandSpec('scrubber.stepForward', 'Step coordinate forward',
      CommandScope.scrubber, [
    (chord: 'ArrowRight', nativeOnly: false, mac: null),
    (chord: 'ArrowUp', nativeOnly: false, mac: null),
  ], locked: true, lockReason: _ariaSlider),
  CommandSpec('scrubber.pageBack', 'Jump back a tenth', CommandScope.scrubber,
      [(chord: 'PageDown', nativeOnly: false, mac: null)],
      locked: true, lockReason: _ariaSlider),
  CommandSpec('scrubber.pageForward', 'Jump forward a tenth',
      CommandScope.scrubber,
      [(chord: 'PageUp', nativeOnly: false, mac: null)],
      locked: true, lockReason: _ariaSlider),
  CommandSpec('scrubber.first', 'First coordinate', CommandScope.scrubber,
      [(chord: 'Home', nativeOnly: false, mac: null)],
      locked: true, lockReason: _ariaSlider),
  CommandSpec('scrubber.last', 'Last coordinate', CommandScope.scrubber,
      [(chord: 'End', nativeOnly: false, mac: null)],
      locked: true, lockReason: _ariaSlider),
  CommandSpec('scrubber.play', 'Play sweep · Step coordinate',
      CommandScope.scrubber,
      [(chord: 'Space', nativeOnly: false, mac: null)],
      description: 'With reduced motion, steps one increment per press'),
  CommandSpec('trail.previous', 'Previous node', CommandScope.trail,
      [(chord: 'ArrowUp', nativeOnly: false, mac: null)]),
  CommandSpec('trail.next', 'Next node', CommandScope.trail,
      [(chord: 'ArrowDown', nativeOnly: false, mac: null)]),
  CommandSpec('trail.parent', 'Parent node', CommandScope.trail,
      [(chord: 'ArrowLeft', nativeOnly: false, mac: null)]),
  CommandSpec('trail.child', 'Child node', CommandScope.trail,
      [(chord: 'ArrowRight', nativeOnly: false, mac: null)]),
  CommandSpec('trail.return', 'Return to this node', CommandScope.trail,
      [(chord: 'Enter', nativeOnly: false, mac: null)]),
  CommandSpec('canvas.nextMark', 'Next mark', CommandScope.canvas, [
    (chord: 'ArrowRight', nativeOnly: false, mac: null),
    (chord: 'ArrowDown', nativeOnly: false, mac: null),
  ]),
  CommandSpec('canvas.previousMark', 'Previous mark', CommandScope.canvas, [
    (chord: 'ArrowLeft', nativeOnly: false, mac: null),
    (chord: 'ArrowUp', nativeOnly: false, mac: null),
  ]),
  CommandSpec('canvas.select', 'Select mark', CommandScope.canvas,
      [(chord: 'Enter', nativeOnly: false, mac: null)]),
  CommandSpec('canvas.zoomIn', 'Zoom in', CommandScope.canvas, [
    (chord: 'Plus', nativeOnly: false, mac: null),
    (chord: 'Equal', nativeOnly: false, mac: null),
  ], description: 'Moves the camera only; never a model decision'),
  CommandSpec('canvas.zoomOut', 'Zoom out', CommandScope.canvas,
      [(chord: 'Minus', nativeOnly: false, mac: null)]),
  CommandSpec('canvas.play', 'Play sweep · Step coordinate',
      CommandScope.canvas,
      [(chord: 'Space', nativeOnly: false, mac: null)],
      description: 'With reduced motion, steps one increment per press'),
  CommandSpec('editor.find', 'Find', CommandScope.editor,
      [(chord: 'Primary+F', nativeOnly: false, mac: null)]),
  CommandSpec('editor.replace', 'Replace', CommandScope.editor, [
    (chord: 'Primary+H', nativeOnly: false, mac: false),
    (chord: 'Primary+Alt+F', nativeOnly: false, mac: true),
  ]),
  CommandSpec('editor.quickFix', 'Quick fix', CommandScope.editor,
      [(chord: 'Primary+Period', nativeOnly: false, mac: null)]),
  CommandSpec('editor.suggest', 'Suggest', CommandScope.editor, [
    (chord: 'Ctrl+Space', nativeOnly: false, mac: false),
    (chord: 'Primary+I', nativeOnly: false, mac: null),
  ]),
];

final Map<String, CommandSpec> commandsById = Map.unmodifiable({
  for (final command in commandCatalogue) command.id: command,
});

typedef KeyConflict = ({String command, String other, KeyChord chord});

bool _overlap(CommandScope a, CommandScope b) =>
    a == b || a == CommandScope.global || b == CommandScope.global;

/// Effective bindings: defaults on the platform with user overrides.
final class Keymap {
  Keymap(this.platform, [Map<String, List<String>> overrides = const {}])
    : overrides = Map.unmodifiable({
        for (final entry in overrides.entries)
          if (commandsById[entry.key] case final command?
              when !command.locked)
            entry.key: List<String>.unmodifiable(entry.value),
      });

  final KeymapPlatform platform;

  /// Command id → chord ids, only for commands that differ from defaults.
  final Map<String, List<String>> overrides;

  List<KeyChord> bindings(String command) {
    final spec = commandsById[command];
    if (spec == null || !spec.availableOn(platform)) return const [];
    final custom = overrides[command];
    if (custom == null) return spec.defaultsOn(platform);
    return [
      for (final id in custom)
        if (KeyChord.tryParse(id) case final chord?
            when chord.problem(spec.scope, platform) == null)
          chord,
    ];
  }

  /// Every available command's bindings, as the contract carries them.
  Map<String, List<String>> get effective => {
    for (final command in commandCatalogue)
      if (command.availableOn(platform))
        command.id: [for (final chord in bindings(command.id)) chord.id],
  };

  bool isCustomised(String command) => overrides.containsKey(command);

  Keymap withBindings(String command, List<KeyChord> chords) {
    final spec = commandsById[command];
    if (spec == null || spec.locked) return this;
    final next = Map.of(overrides);
    final ids = [for (final chord in chords) chord.id];
    final defaults = [for (final chord in spec.defaultsOn(platform)) chord.id];
    if (_sameList(ids, defaults)) {
      next.remove(command);
    } else {
      next[command] = ids;
    }
    return Keymap(platform, next);
  }

  Keymap reset(String command) =>
      Keymap(platform, Map.of(overrides)..remove(command));

  Keymap resetAll() => Keymap(platform);

  /// Keeps only overrides that differ from [effective] defaults.
  static Keymap fromEffective(
    KeymapPlatform platform,
    Map<String, List<String>> effective,
  ) {
    var keymap = Keymap(platform);
    for (final entry in effective.entries) {
      final chords = [
        for (final id in entry.value)
          ?KeyChord.tryParse(id),
      ];
      keymap = keymap.withBindings(entry.key, chords);
    }
    return keymap;
  }

  /// Pairs of commands that a chord would trigger together.
  List<KeyConflict> conflicts() {
    final result = <KeyConflict>[];
    final available = [
      for (final command in commandCatalogue)
        if (command.availableOn(platform)) command,
    ];
    for (var i = 0; i < available.length; i++) {
      for (var j = i + 1; j < available.length; j++) {
        final a = available[i], b = available[j];
        if (!_overlap(a.scope, b.scope)) continue;
        for (final chord in bindings(a.id)) {
          if (bindings(b.id).contains(chord)) {
            result.add((command: a.id, other: b.id, chord: chord));
          }
        }
      }
    }
    return result;
  }

  List<KeyConflict> conflictsFor(String command) => [
    for (final conflict in conflicts())
      if (conflict.command == command)
        conflict
      else if (conflict.other == command)
        (command: command, other: conflict.command, chord: conflict.chord),
  ];

  /// Commands bound to [chord] that would overlap a command in [scope].
  List<String> boundTo(KeyChord chord, CommandScope scope, {String? except}) => [
    for (final command in commandCatalogue)
      if (command.id != except &&
          command.availableOn(platform) &&
          _overlap(command.scope, scope) &&
          bindings(command.id).contains(chord))
        command.id,
  ];
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

