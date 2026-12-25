/// The workbench's preferences: theme, motion, every setting in
/// [Settings], the keymap and the user's own themes. Opening never writes;
/// only a change does (§78).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../contracts/workbench.dart';
import 'keymap.dart';
import 'preferences_storage.dart';
import 'settings_schema.dart';
import 'theme_document.dart';

export 'preferences_storage.dart' show PreferencesBackend, MemoryPreferencesBackend;

const preferencesFormat = 'isn-workbench-preferences';
const preferencesVersion = 1;

enum ThemeOrigin { custom, imported }

typedef StoredTheme = ({String id, ThemeOrigin origin, ThemeDocument document});

typedef StorageStatus = ({
  String location,
  bool persistent,
  String? problem,
  DateTime? savedAt,
});

/// Thrown when a theme or preferences file cannot be accepted.
final class PreferencesRejected implements Exception {
  const PreferencesRejected(this.message, [this.issues = const []]);

  final String message;
  final List<ThemeIssue> issues;

  @override
  String toString() => issues.isEmpty
      ? message
      : '$message\n${issues.map((i) => '• ${i.path}: ${i.message}').join('\n')}';
}

final class LocalPreferencesStore extends ChangeNotifier
    implements PreferencesStore {
  LocalPreferencesStore._(this._backend, this.platform, this.light, this.dark)
    : _keymap = Keymap(platform);

  /// Reads preferences without writing anything. An unreadable file is
  /// kept aside before the first save replaces it.
  static Future<LocalPreferencesStore> open({
    required ThemeDocument light,
    required ThemeDocument dark,
    PreferencesBackend? backend,
    KeymapPlatform platform = desktopPlatform,
  }) async {
    final store = LocalPreferencesStore._(
      backend ?? defaultPreferencesBackend(),
      platform,
      light,
      dark,
    );
    String? text;
    try {
      text = await store._backend.read();
    } catch (error) {
      store._problem = 'Could not read preferences: $error';
    }
    if (text != null) {
      try {
        store._load(jsonDecode(text));
      } catch (error) {
        store._resetFields();
        store._unreadable = text;
        store._problem =
            'The preferences file was unreadable, so defaults are in use. '
            'It will be kept aside at the next change.';
      }
    }
    return store;
  }

  final PreferencesBackend _backend;
  final KeymapPlatform platform;
  final ThemeDocument light;
  final ThemeDocument dark;

  ThemeSelection _theme = const BuiltInTheme(BuiltInScheme.dark);
  final Map<String, Object> _values = {};
  final Map<String, Object?> _unknownValues = {};
  Keymap _keymap;
  final Map<String, StoredTheme> _themes = {};

  final _changes = StreamController<WorkbenchPreferences>.broadcast();
  Future<void> _writing = Future.value();
  String? _unreadable;
  String? _problem;
  DateTime? _savedAt;

  // ── Contract ──────────────────────────────────────────────────────────

  @override
  WorkbenchPreferences get current => (
    theme: _theme,
    reduceMotion: value(Settings.reduceMotion),
    commandBindings: _keymap.effective,
  );

  @override
  Stream<WorkbenchPreferences> get changes => _changes.stream;

  @override
  Future<void> save(WorkbenchPreferences preferences) {
    _theme = _known(preferences.theme) ? preferences.theme : _theme;
    _set(Settings.reduceMotion, preferences.reduceMotion);
    _keymap = Keymap.fromEffective(platform, preferences.commandBindings);
    return _commit();
  }

  // ── Settings ──────────────────────────────────────────────────────────

  T value<T extends Object>(SettingDef<T> setting) =>
      (_values[setting.id] as T?) ?? setting.defaultValue;

  bool isModified(SettingDef<Object> setting) => _values.containsKey(setting.id);

  Future<void> setValue<T extends Object>(SettingDef<T> setting, T value) {
    _set(setting, value);
    return _commit();
  }

  Future<void> resetValue(SettingDef<Object> setting) {
    _values.remove(setting.id);
    return _commit();
  }

  Future<void> resetSection(SettingsSection section) {
    _values.removeWhere((id, _) => Settings.byId[id]?.section == section);
    if (section == SettingsSection.keyboard) _keymap = _keymap.resetAll();
    return _commit();
  }

  void _set<T extends Object>(SettingDef<T> setting, T value) {
    final valid = setting.read(setting.toJson(value));
    if (valid == null || valid == setting.defaultValue) {
      _values.remove(setting.id);
    } else {
      _values[setting.id] = valid;
    }
  }

  // ── Layout ────────────────────────────────────────────────────────────

  /// The preset the current Layout values match, or null for a custom one.
  LayoutPreset? get layoutPreset {
    for (final preset in layoutPresets) {
      if (preset.values.entries.every(
        (entry) => value(Settings.byId[entry.key]!) == entry.value,
      )) {
        return preset;
      }
    }
    return null;
  }

  Future<void> applyLayoutPreset(LayoutPreset preset) {
    for (final entry in preset.values.entries) {
      final setting = Settings.byId[entry.key]!;
      final valid = setting.read(entry.value);
      if (valid == null || valid == setting.defaultValue) {
        _values.remove(setting.id);
      } else {
        _values[setting.id] = valid;
      }
    }
    return _commit();
  }

  // ── Keymap ────────────────────────────────────────────────────────────

  Keymap get keymap => _keymap;

  Future<void> setKeymap(Keymap keymap) {
    _keymap = Keymap(platform, keymap.overrides);
    return _commit();
  }

  String exportKeymap() => '${const JsonEncoder.withIndent('  ').convert({
    'format': 'isn-workbench-keymap',
    'version': 1,
    'platform': platform.mac ? 'mac' : 'other',
    'bindings': _keymap.overrides,
  })}\n';

  /// Replaces the overrides; unknown commands and invalid chords are dropped
  /// and listed in the result.
  Future<List<String>> importKeymap(String source) async {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException catch (error) {
      throw PreferencesRejected('Not a keymap: ${error.message}');
    }
    if (json is! Map || json['format'] != 'isn-workbench-keymap') {
      throw const PreferencesRejected('Not an ISN workbench keymap.');
    }
    final bindings = json['bindings'];
    if (bindings is! Map) {
      throw const PreferencesRejected('The keymap has no bindings.');
    }
    final dropped = <String>[];
    var next = Keymap(platform);
    for (final entry in bindings.entries) {
      final spec = commandsById['${entry.key}'];
      if (spec == null || spec.locked || entry.value is! List) {
        dropped.add('${entry.key}');
        continue;
      }
      final chords = <KeyChord>[];
      for (final id in entry.value as List) {
        final chord = id is String ? KeyChord.tryParse(id) : null;
        if (chord == null || chord.problem(spec.scope, platform) != null) {
          dropped.add('${entry.key}: $id');
        } else {
          chords.add(chord);
        }
      }
      next = next.withBindings(spec.id, chords);
    }
    _keymap = next;
    await _commit();
    return dropped;
  }

  // ── Themes ────────────────────────────────────────────────────────────

  ThemeSelection get themeSelection => _theme;

  ThemeDocument builtIn(BuiltInScheme scheme) =>
      scheme == BuiltInScheme.light ? light : dark;

  List<StoredTheme> get themes => List.unmodifiable(_themes.values);

  StoredTheme? storedTheme(String id) => _themes[id];

  /// The theme in use. A missing custom theme falls back to the default.
  ThemeDocument get theme => documentFor(_theme) ?? dark;

  ThemeDocument? documentFor(ThemeSelection selection) => switch (selection) {
    BuiltInTheme(:final scheme) => builtIn(scheme),
    CommunityTheme(:final contentId) => _themes[contentId]?.document,
  };

  Future<void> selectTheme(ThemeSelection selection) {
    if (!_known(selection)) {
      throw PreferencesRejected('There is no theme "${_label(selection)}".');
    }
    _theme = selection;
    return _commit();
  }

  /// Validates and stores a theme. Partial themes are completed from the
  /// built-in of the same scheme. Returns its id.
  Future<String> installTheme(
    String source, {
    ThemeOrigin origin = ThemeOrigin.imported,
    String? replaceId,
  }) async {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException catch (error) {
      throw PreferencesRejected('Not a theme: ${error.message}');
    }
    if (json is! Map<String, dynamic> || json['format'] != 'isn-theme') {
      throw const PreferencesRejected('Not an ISN theme file.');
    }
    final base = json['scheme'] == 'light' ? light : dark;
    final document = ThemeDocument.layered(base, json);
    return putTheme(document, origin: origin, replaceId: replaceId);
  }

  Future<String> putTheme(
    ThemeDocument document, {
    ThemeOrigin origin = ThemeOrigin.custom,
    String? replaceId,
  }) async {
    final errors = [
      for (final issue in document.validate())
        if (issue.level == IssueLevel.error) issue,
    ];
    if (errors.isNotEmpty) {
      throw PreferencesRejected(
        '“${document.name}” cannot be used as it stands.',
        errors,
      );
    }
    final id = replaceId ??
        '${origin == ThemeOrigin.custom ? 'custom' : 'imported'}:'
            '${contentHash(document.encode())}';
    _themes[id] = (id: id, origin: origin, document: document);
    await _commit();
    return id;
  }

  /// Sets one token on the theme in use. Built-in and imported themes stay
  /// as they are: the first edit makes a custom copy and selects it.
  Future<void> editTheme(String path, Object? value) async {
    if (_theme case CommunityTheme(:final contentId)
        when _themes[contentId]?.origin == ThemeOrigin.custom) {
      await putTheme(theme.withValue(path, value), replaceId: contentId);
      return;
    }
    final id = await putTheme(duplicate(theme).withValue(path, value));
    _theme = CommunityTheme(id);
    await _commit();
  }

  /// A copy of any theme to edit, named so it never shadows a built-in.
  ThemeDocument duplicate(ThemeDocument source) {
    final names = {
      light.name,
      dark.name,
      for (final stored in _themes.values) stored.document.name,
    };
    var name = '${source.name} copy';
    for (var n = 2; names.contains(name); n++) {
      name = '${source.name} copy $n';
    }
    return source.renamed(name);
  }

  Future<void> removeTheme(String id) {
    _themes.remove(id);
    if (_theme case CommunityTheme(:final contentId) when contentId == id) {
      _theme = const BuiltInTheme(BuiltInScheme.dark);
    }
    return _commit();
  }

  bool _known(ThemeSelection selection) => switch (selection) {
    BuiltInTheme() => true,
    CommunityTheme(:final contentId) => _themes.containsKey(contentId),
  };

  String _label(ThemeSelection selection) => switch (selection) {
    BuiltInTheme(:final scheme) => scheme.name,
    CommunityTheme(:final contentId) => contentId,
  };

  // ── Whole file ────────────────────────────────────────────────────────

  StorageStatus get status => (
    location: _backend.location,
    persistent: _backend.persistent,
    problem: _problem,
    savedAt: _savedAt,
  );

  String export() => '${const JsonEncoder.withIndent('  ').convert(_toJson())}\n';

  /// Replaces everything with an exported file. Nothing changes if any
  /// part is rejected.
  Future<void> import(String source) async {
    final snapshot = _toJson();
    try {
      _load(jsonDecode(source), strict: true);
    } catch (error) {
      _load(snapshot);
      if (error is PreferencesRejected) rethrow;
      throw PreferencesRejected('Not a preferences file: $error');
    }
    await _commit();
  }

  Future<void> resetAll() {
    _resetFields();
    return _commit();
  }

  void _resetFields() {
    _theme = const BuiltInTheme(BuiltInScheme.dark);
    _values.clear();
    _unknownValues.clear();
    _keymap = Keymap(platform);
    _themes.clear();
  }

  Map<String, Object?> _toJson() => {
    'format': preferencesFormat,
    'version': preferencesVersion,
    'theme': switch (_theme) {
      BuiltInTheme(:final scheme) => {'builtIn': scheme.name},
      CommunityTheme(:final contentId) => {'theme': contentId},
    },
    'values': {
      ..._unknownValues,
      for (final entry in _values.entries)
        entry.key: Settings.byId[entry.key]!.toJson(entry.value),
    },
    'keymap': _keymap.overrides,
    'themes': {
      for (final stored in _themes.values)
        stored.id: {
          'origin': stored.origin.name,
          'theme': stored.document.toJson(),
        },
    },
  };

  void _load(Object? json, {bool strict = false}) {
    if (json is! Map ||
        json['format'] != preferencesFormat ||
        json['version'] is! int) {
      throw const PreferencesRejected('Not an ISN workbench preferences file.');
    }
    if ((json['version'] as int) > preferencesVersion) {
      throw const PreferencesRejected(
        'These preferences come from a newer workbench.',
      );
    }
    _resetFields();
    final themes = json['themes'];
    if (themes is Map) {
      for (final entry in themes.entries) {
        final stored = entry.value;
        if (stored is! Map || stored['theme'] is! Map) continue;
        final document = ThemeDocument.fromJson(
          Map<String, dynamic>.from(stored['theme'] as Map),
        );
        final errors = document
            .validate()
            .where((issue) => issue.level == IssueLevel.error)
            .toList();
        if (errors.isNotEmpty) {
          if (strict) {
            throw PreferencesRejected(
              'The theme “${document.name}” cannot be used.',
              errors,
            );
          }
          continue;
        }
        final origin = stored['origin'] == 'imported'
            ? ThemeOrigin.imported
            : ThemeOrigin.custom;
        final id = '${entry.key}';
        _themes[id] = (id: id, origin: origin, document: document);
      }
    }
    final theme = json['theme'];
    if (theme is Map) {
      if (theme['builtIn'] == 'light') {
        _theme = const BuiltInTheme(BuiltInScheme.light);
      } else if (theme['theme'] case final String id
          when _themes.containsKey(id)) {
        _theme = CommunityTheme(id);
      }
    }
    final values = json['values'];
    if (values is Map) {
      for (final entry in values.entries) {
        final id = '${entry.key}';
        final setting = Settings.byId[id];
        if (setting == null) {
          _unknownValues[id] = entry.value;
        } else if (setting.read(entry.value) case final value?) {
          if (value != setting.defaultValue) _values[id] = value;
        }
      }
    }
    final keymap = json['keymap'];
    if (keymap is Map) {
      _keymap = Keymap(platform, {
        for (final entry in keymap.entries)
          if (entry.value is List)
            '${entry.key}': [
              for (final id in entry.value as List)
                if (id is String) id,
            ],
      });
    }
  }

  Future<void> _commit() {
    notifyListeners();
    _changes.add(current);
    final snapshot = export();
    final unreadable = _unreadable;
    _unreadable = null;
    return _writing = _writing.then((_) async {
      try {
        if (unreadable != null) {
          final where = await _backend.keepAside(unreadable);
          _problem = 'The unreadable preferences were kept at $where.';
        } else {
          _problem = null;
        }
        await _backend.write(snapshot);
        _savedAt = DateTime.now();
      } catch (error) {
        _problem = 'Changes apply now but were not saved: $error';
      }
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _changes.close();
    super.dispose();
  }
}

/// A short stable hash for content-addressed theme ids (FNV-1a, 32-bit).
String contentHash(String text) {
  var hash = 0x811c9dc5;
  for (final unit in utf8.encode(text)) {
    hash ^= unit;
    hash = ((hash << 24) + hash * 0x193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
