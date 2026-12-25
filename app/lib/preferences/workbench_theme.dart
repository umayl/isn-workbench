/// The theme in Flutter: resolved role colours for every region, and the
/// Material theme the shell's own controls inherit.
library;

import 'dart:convert';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme_document.dart';

Color toColor(Rgba rgba) => Color(rgba.argb);

/// Loads `b-light` and `b-dark` from the bundle.
Future<({ThemeDocument light, ThemeDocument dark})> loadBuiltInThemes([
  AssetBundle? bundle,
]) async {
  final assets = bundle ?? rootBundle;
  Future<ThemeDocument> load(String scheme) async => ThemeDocument.fromJson(
    jsonDecode(await assets.loadString('assets/theme/b-$scheme.json'))
        as Map<String, dynamic>,
  );
  return (light: await load('light'), dark: await load('dark'));
}

final class WorkbenchTheme extends ThemeExtension<WorkbenchTheme> {
  WorkbenchTheme(this.document)
    : _colours = {
        for (final spec in themeSchema)
          if (spec.kind == TokenKind.colour)
            if (document.tryColour(spec.path) case final rgba?)
              spec.path: toColor(rgba),
      },
      _numbers = {
        for (final spec in themeSchema)
          if (spec.kind == TokenKind.number) spec.path: document.number(spec.path),
      };

  WorkbenchTheme._(this.document, this._colours, this._numbers);

  final ThemeDocument document;
  final Map<String, Color> _colours;
  final Map<String, double> _numbers;

  Brightness get brightness =>
      document.isDark ? Brightness.dark : Brightness.light;

  Color colour(String path) => _colours[path] ?? const Color(0xFFFF00FF);

  double number(String path) => _numbers[path] ?? 0;

  String font(String path) => document.font(path);

  Color get ground => colour('global.surface.ground');
  Color get ink => colour('global.ink.1');

  // Interface region roles used by Settings and other shell panels.
  Color get chromeSurface => colour('regions.chrome.surface');
  Color get chromePanel => colour('regions.chrome.panel');
  Color get chromeEdge => colour('regions.chrome.edge');
  Color get chromeHover => colour('regions.chrome.hover');
  Color get chromeSelected => colour('regions.chrome.selected');
  Color get chromeText => colour('regions.chrome.text');
  Color get chromeLabel => colour('regions.chrome.label');
  Color get chromeDescription => colour('regions.chrome.description');
  Color get control => colour('regions.chrome.control');
  Color get controlEdge => colour('regions.chrome.controlEdge');
  Color get controlFill => colour('regions.chrome.controlFill');
  Color get focus => colour('regions.chrome.focus');
  Color get modified => colour('regions.chrome.modified');
  Color get error => colour('global.meaning.error');
  double get hairline => number('global.line.hair');
  double get radius => number('global.radius.control');

  static WorkbenchTheme of(BuildContext context) =>
      Theme.of(context).extension<WorkbenchTheme>()!;

  /// The Material theme for the shell. Apply and Cancel keep Material's
  /// structure; themes only colour them (§75 E).
  ThemeData material({double density = 1}) {
    final brightness = this.brightness;
    final uiFont = font('global.font.ui');
    final base = ThemeData(
      brightness: brightness,
      fontFamily: uiFont,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: ink,
        onPrimary: ground,
        secondary: colour('global.ink.2'),
        onSecondary: ground,
        error: error,
        onError: ground,
        surface: ground,
        onSurface: ink,
        surfaceContainerHighest: chromePanel,
        outline: controlEdge,
        outlineVariant: chromeEdge,
      ),
      scaffoldBackgroundColor: ground,
      visualDensity: VisualDensity(
        horizontal: (density - 1) * 4,
        vertical: (density - 1) * 4,
      ),
      focusColor: focus.withValues(alpha: 0.12),
      hoverColor: chromeHover,
      highlightColor: chromeSelected,
      splashFactory: NoSplash.splashFactory,
      dividerColor: chromeEdge,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: ink,
        selectionColor: colour('regions.notation.selection'),
        selectionHandleColor: ink,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: chromePanel,
          border: Border.all(color: chromeEdge, width: hairline),
          borderRadius: BorderRadius.circular(radius),
        ),
        textStyle: TextStyle(color: chromeText, fontSize: 12, fontFamily: uiFont),
      ),
      extensions: [this],
    );
    return base;
  }

  @override
  WorkbenchTheme copyWith({ThemeDocument? document}) =>
      document == null ? this : WorkbenchTheme(document);

  /// Colours crossfade between themes; the document switches halfway.
  @override
  WorkbenchTheme lerp(covariant WorkbenchTheme? other, double t) {
    if (other == null || identical(other, this)) return this;
    return WorkbenchTheme._(
      t < 0.5 ? document : other.document,
      {
        for (final entry in other._colours.entries)
          entry.key: Color.lerp(_colours[entry.key], entry.value, t)!,
      },
      {
        for (final entry in other._numbers.entries)
          entry.key: lerpDouble(_numbers[entry.key], entry.value, t)!,
      },
    );
  }
}
