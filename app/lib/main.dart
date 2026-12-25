import 'dart:async';

import 'package:flutter/material.dart';

import 'contracts/workbench.dart';
import 'orbit_theme.dart';
import 'preferences/preferences_scope.dart';
import 'preferences/preferences_store.dart';
import 'preferences/workbench_theme.dart';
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
  final _store = loadBuiltInThemes().then(
    (themes) =>
        LocalPreferencesStore.open(light: themes.light, dark: themes.dark),
  );
  final _intake = TemporaryIntake();
  late final _trail = widget.trail ?? PersistentTrailStore.platform();
  final _themes = Future.wait([
    OrbitTheme.load(Brightness.light),
    OrbitTheme.load(Brightness.dark),
  ]);

  @override
  void dispose() {
    unawaited(_store.then((store) => store.dispose()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: Future.wait([_themes, _store]),
    builder: (context, loaded) {
      final themes = loaded.data?.first as List<OrbitTheme>?;
      final store = loaded.data?.last as LocalPreferencesStore?;
      if (themes == null || store == null) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: Text(
                loaded.hasError
                    ? 'Could not load the workbench theme.'
                    : 'Opening the workbench?',
              ),
            ),
          ),
        );
      }
      return StreamBuilder(
        stream: store.changes,
        initialData: store.current,
        builder: (context, preferenceResult) {
          final light = switch (preferenceResult.data?.theme) {
            BuiltInTheme(scheme: BuiltInScheme.light) => true,
            _ => false,
          };
          return MaterialApp(
            title: 'ISN workbench',
            debugShowCheckedModeBanner: false,
            theme: themes.first.material,
            darkTheme: themes.last.material,
            themeMode: light ? ThemeMode.light : ThemeMode.dark,
            builder: (context, child) {
              final data = MediaQuery.of(context);
              return PreferencesScope(
                store: store,
                child: MediaQuery(
                  data: data.copyWith(
                    disableAnimations:
                        data.disableAnimations ||
                        (preferenceResult.data?.reduceMotion ?? false),
                  ),
                  child: PreferencesThemeHost(child: child!),
                ),
              );
            },
            home: WorkbenchScreen(
              palette: light ? themes.first : themes.last,
              module: widget.module,
              preferences: store,
              intake: _intake,
              trail: _trail,
            ),
          );
        },
      );
    },
  );
}
