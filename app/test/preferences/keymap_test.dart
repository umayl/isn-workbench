import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/preferences/keymap.dart';
import 'package:isn_workbench/preferences/keymap_flutter.dart';

void main() {
  const desktop = (mac: false, web: false);
  const mac = (mac: true, web: false);
  const web = (mac: false, web: true);

  test('parses, labels and round-trips chords', () {
    final chord = KeyChord.tryParse('Primary+Shift+P')!;
    expect(chord.id, 'Primary+Shift+P');
    expect(chord.label(desktop), 'Ctrl+Shift+P');
    expect(chord.label(mac), '⇧⌘P');
    expect(KeyChord.tryParse('Hyper+P'), isNull);
    expect(KeyChord.tryParse('Primary+'), isNull);
  });

  test('refuses chords §76 forbids', () {
    const global = CommandScope.global;
    expect(KeyChord.tryParse('S')!.problem(global, desktop), isNotNull);
    expect(KeyChord.tryParse('Ctrl+Alt+S')!.problem(global, desktop), isNotNull);
    expect(KeyChord.tryParse('Tab')!.problem(global, desktop), isNotNull);
    expect(KeyChord.tryParse('Shift+Period')!.problem(
      CommandScope.editor, desktop), isNotNull);
    expect(KeyChord.tryParse('Primary+J')!.problem(global, desktop), isNull);
  });

  test('locked commands keep their keys', () {
    final keymap = Keymap(desktop).withBindings('cancel', [
      KeyChord.tryParse('Primary+J')!,
    ]);
    expect(keymap.bindings('cancel').single.id, 'Escape');
    expect(Keymap(desktop, {'cancel': []}).bindings('cancel'), isNotEmpty);
  });

  test('stores only overrides and round-trips effective bindings', () {
    final keymap = Keymap(desktop).withBindings('settings.open', [
      KeyChord.tryParse('Primary+Shift+Comma')!,
    ]);
    expect(keymap.overrides.keys, ['settings.open']);
    final back = Keymap.fromEffective(desktop, keymap.effective);
    expect(back.overrides, keymap.overrides);
    expect(keymap.reset('settings.open').overrides, isEmpty);
  });

  test('defaults have no conflicts on any platform', () {
    for (final platform in [desktop, mac, web]) {
      expect(Keymap(platform).conflicts(), isEmpty, reason: '$platform');
    }
  });

  test('finds a conflict and the commands sharing a chord', () {
    final save = KeyChord.tryParse('Primary+S')!;
    final keymap = Keymap(desktop).withBindings('settings.open', [save]);
    expect(keymap.conflictsFor('settings.open').single.other, 'study.save');
    expect(keymap.boundTo(save, CommandScope.canvas), contains('study.save'));
  });

  test('the browser keeps its own shortcuts', () {
    expect(Keymap(web).bindings('study.new'), isEmpty);
    expect(Keymap(web).bindings('actions.search').map((c) => c.id),
        ['Primary+K']);
    expect(Keymap(desktop).bindings('actions.search'), hasLength(2));
  });

  test('platform defaults differ where §76 says', () {
    expect(Keymap(mac).bindings('editor.replace').single.id, 'Primary+Alt+F');
    expect(Keymap(desktop).bindings('editor.replace').single.id, 'Primary+H');
  });

  test('builds activators and reads key events', () {
    final save = activatorFor(KeyChord.tryParse('Primary+S')!, mac);
    expect(save, isA<SingleActivator>());
    expect((save as SingleActivator).meta, isTrue);
    expect(activatorFor(KeyChord.tryParse('Plus')!, desktop),
        isA<CharacterActivator>());
    final chord = chordFromEvent(
      const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyK,
        logicalKey: LogicalKeyboardKey.keyK,
        timeStamp: Duration.zero,
      ),
      desktop,
      pressed: {LogicalKeyboardKey.controlLeft},
    );
    expect(chord?.id, 'Primary+K');
    expect(
      chordFromEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.shiftLeft,
          logicalKey: LogicalKeyboardKey.shiftLeft,
          timeStamp: Duration.zero,
        ),
        desktop,
      ),
      isNull,
    );
  });
}
