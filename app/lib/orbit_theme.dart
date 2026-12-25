import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

final class OrbitTheme {
  OrbitTheme._(this._tokens, this.brightness);

  static Future<OrbitTheme> load(Brightness brightness) async {
    final text = await rootBundle.loadString(
      'assets/theme/b-${brightness.name}.json',
    );
    return OrbitTheme._(jsonDecode(text) as Map<String, dynamic>, brightness);
  }

  final Map<String, dynamic> _tokens;
  final Brightness brightness;

  T _token<T>(String path) {
    dynamic value = _tokens;
    for (final key in path.split('.')) {
      value = (value as Map<String, dynamic>)[key];
    }
    return value as T;
  }

  Color _color(String path) {
    final [value, ...alpha] = _token<String>(path).split('/');
    final ink = value.startsWith('@')
        ? _color('global.${value.substring(1)}')
        : Color(0xff000000 | int.parse(value.substring(1), radix: 16));
    return alpha.isEmpty
        ? ink
        : ink.withValues(alpha: double.parse(alpha.single));
  }

  Color get ground => _color('global.surface.ground');
  Color get ink => _color('global.ink.1');
  Color get secondary => _color('global.ink.2');
  Color get issue => _color('global.meaning.error');
  Color get floor => _color('regions.canvas.floor');
  Color get grid => _color('regions.canvas.dot');
  Color get dot => _color('regions.canvas.ball');
  Color get notation => _color('regions.notation.ink');
  double get hairline => _token<num>('global.line.hair').toDouble();
  double get gridRadius => _token<num>('regions.canvas.dotRadius').toDouble();
  double get notationSize => _token<num>('regions.notation.size').toDouble();
  double get notationHeight =>
      _token<num>('regions.notation.lineHeight').toDouble();
  String get displayFont => _token('global.font.display');
  String get notationFont => _token('global.font.notation');

  ThemeData get material => ThemeData(
    brightness: brightness,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: ink,
      onPrimary: ground,
      secondary: secondary,
      onSecondary: ground,
      error: issue,
      onError: ground,
      surface: ground,
      onSurface: ink,
    ),
    scaffoldBackgroundColor: ground,
    fontFamily: _token('global.font.ui'),
    sliderTheme: SliderThemeData(
      trackHeight: hairline,
      trackShape: const RoundedRectSliderTrackShape(),
      activeTrackColor: secondary,
      inactiveTrackColor: secondary,
      disabledActiveTrackColor: floor,
      disabledInactiveTrackColor: floor,
      thumbColor: ink,
      disabledThumbColor: floor,
      overlayColor: ink.withValues(alpha: 0.16),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
      tickMarkShape: SliderTickMarkShape.noTickMark,
      showValueIndicator: ShowValueIndicator.never,
    ),
  );
}
