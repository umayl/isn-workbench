/// Puts the preferences store above the workbench, and derives the theme,
/// motion and text scale every region reads.
library;

import 'package:flutter/material.dart';

import 'motion.dart';
import 'preferences_store.dart';
import 'settings_schema.dart';
import 'workbench_theme.dart';

final class PreferencesScope extends InheritedNotifier<LocalPreferencesStore> {
  const PreferencesScope({
    super.key,
    required LocalPreferencesStore store,
    required super.child,
  }) : super(notifier: store);

  static LocalPreferencesStore of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PreferencesScope>()!
          .notifier!;

  static LocalPreferencesStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PreferencesScope>()?.notifier;

  /// Reduced motion is on when the user asks, or when the system asks and
  /// the user follows it.
  static bool reduceMotion(BuildContext context) {
    final store = of(context);
    final system = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return store.value(Settings.reduceMotion) ||
        (system && store.value(Settings.followSystemMotion));
  }

  static WorkbenchMotion motion(BuildContext context) {
    final store = of(context);
    return WorkbenchMotion(
      store.theme,
      reduce: reduceMotion(context),
      speed: store.value(Settings.motionSpeed),
    );
  }

  static WorkbenchTheme theme(BuildContext context) =>
      WorkbenchTheme(of(context).theme);
}

/// Applies the store's theme and text scale to [child], crossfading colours
/// when the theme changes.
class PreferencesThemeHost extends StatefulWidget {
  const PreferencesThemeHost({super.key, required this.child});

  final Widget child;

  @override
  State<PreferencesThemeHost> createState() => _PreferencesThemeHostState();
}

class _PreferencesThemeHostState extends State<PreferencesThemeHost> {
  WorkbenchTheme? _theme;

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final document = store.theme;
    if (_theme?.document != document) _theme = WorkbenchTheme(document);
    final motion = PreferencesScope.motion(context).of('panelSwap');
    final density = switch (store.value(Settings.density)) {
      'compact' => 0.5,
      'spacious' => 1.5,
      _ => 1.0,
    };
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        textScaler: TextScaler.linear(
          media.textScaler.scale(1) * store.value(Settings.textScale),
        ),
      ),
      child: AnimatedTheme(
        data: _theme!.material(density: density),
        duration: motion.duration,
        curve: motion.curve,
        child: widget.child,
      ),
    );
  }
}
