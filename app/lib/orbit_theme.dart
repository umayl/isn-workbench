import 'package:flutter/material.dart';

import 'preferences/theme_document.dart';
import 'preferences/workbench_theme.dart';

/// The VISN canvas's view of a theme. Reads the same [ThemeDocument] as
/// every other region, so a user or community theme restyles it too.
final class OrbitTheme {
  OrbitTheme(this.document)
    : brightness = document.isDark ? Brightness.dark : Brightness.light,
      workbench = WorkbenchTheme(document);

  static Future<OrbitTheme> load(Brightness brightness) async {
    final themes = await loadBuiltInThemes();
    return OrbitTheme(
      brightness == Brightness.dark ? themes.dark : themes.light,
    );
  }

  final ThemeDocument document;
  final Brightness brightness;
  final WorkbenchTheme workbench;

  Color _color(String path) => workbench.colour(path);

  Color get ground => _color('global.surface.ground');
  Color get ink => _color('global.ink.1');
  Color get secondary => _color('global.ink.2');
  Color get issue => _color('global.meaning.error');
  Color get gap => _color('global.meaning.gap');
  Color get floor => _color('regions.canvas.floor');
  Color get grid => _color('regions.canvas.dot');
  Color get dot => _color('regions.canvas.ball');
  Color get notation => _color('regions.notation.ink');
  double get hairline => document.number('global.line.hair');
  double get gridRadius => document.number('regions.canvas.dotRadius');
  double get notationSize => document.number('regions.notation.size');
  double get notationHeight => document.number('regions.notation.lineHeight');
  String get displayFont => document.font('global.font.display');
  String get uiFont => document.font('global.font.ui');
  String get notationFont => document.font('global.font.notation');

  ThemeData get material {
    final base = workbench.material();
    return base.copyWith(
      sliderTheme: SliderThemeData(
        trackHeight: hairline,
        trackShape: const RoundedRectSliderTrackShape(),
        activeTrackColor: _color('regions.scrubber.track'),
        inactiveTrackColor: _color('regions.scrubber.trackRest'),
        disabledActiveTrackColor: floor,
        disabledInactiveTrackColor: floor,
        thumbColor: _color('regions.scrubber.thumb'),
        disabledThumbColor: floor,
        overlayColor: _color('regions.scrubber.focus').withValues(alpha: 0.16),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        showValueIndicator: ShowValueIndicator.never,
      ),
    );
  }
}
