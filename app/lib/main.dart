import 'dart:async';

import 'package:flutter/material.dart';

import 'contracts/workbench.dart';
import 'orbit_theme.dart';
import 'shell/site_example.dart';
import 'shell/tool_ports.dart';
import 'shell/workbench_screen.dart';
import 'trail/trail_store.dart';

void main() {
  configureSiteHistory();
  WidgetsFlutterBinding.ensureInitialized().ensureSemantics();
  runApp(const WorkbenchApp());
}

class WorkbenchApp extends StatefulWidget {
  const WorkbenchApp({super.key, this.module, this.trail});

  final String? module;
  final TrailStore? trail;

  @override
  State<WorkbenchApp> createState() => _WorkbenchAppState();
}

class _WorkbenchAppState extends State<WorkbenchApp> {
  final _preferences = TemporaryPreferences();
  final _intake = TemporaryIntake();
  late final _trail = widget.trail ?? PersistentTrailStore.platform();
  final _themes = Future.wait([
    OrbitTheme.load(Brightness.light),
    OrbitTheme.load(Brightness.dark),
  ]);

  @override
  void dispose() {
    unawaited(_preferences.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _themes,
    builder: (context, themeResult) => StreamBuilder(
      stream: _preferences.changes,
      initialData: _preferences.current,
      builder: (context, preferenceResult) {
        final themes = themeResult.data;
        final light = switch (preferenceResult.data?.theme) {
          BuiltInTheme(scheme: BuiltInScheme.light) => true,
          _ => false,
        };
        final palette = themes == null
            ? null
            : light
            ? themes.first
            : themes.last;
        return MaterialApp(
          title: 'ISN workbench',
          debugShowCheckedModeBanner: false,
          theme: themes?.first.material,
          darkTheme: themes?.last.material,
          themeMode: light ? ThemeMode.light : ThemeMode.dark,
          builder: (context, child) {
            final data = MediaQuery.of(context);
            return MediaQuery(
              data: data.copyWith(
                disableAnimations:
                    data.disableAnimations ||
                    (preferenceResult.data?.reduceMotion ?? false),
              ),
              child: child!,
            );
          },
          home: palette == null
              ? Scaffold(
                  body: Center(
                    child: Text(
                      themeResult.hasError
                          ? 'Could not load the workbench theme.'
                          : 'Opening the workbench…',
                    ),
                  ),
                )
              : WorkbenchScreen(
                  palette: palette,
                  module: widget.module,
                  preferences: _preferences,
                  intake: _intake,
                  trail: _trail,
                ),
        );
      },
    ),
  );
}
