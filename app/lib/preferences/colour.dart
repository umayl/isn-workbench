/// sRGB colour values and WCAG 2.x contrast, with no Flutter dependency so
/// the site exporter can share it.
library;

import 'dart:math' as math;

final class Rgba {
  const Rgba(this.r, this.g, this.b, [this.a = 1.0]);

  /// Parses `#RRGGBB` or `#RRGGBBAA`.
  static Rgba? tryParse(String text) {
    final match = RegExp(
      r'^#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$',
    ).firstMatch(text.trim());
    if (match == null) return null;
    final rgb = int.parse(match[1]!, radix: 16);
    final alpha = match[2] == null ? 255 : int.parse(match[2]!, radix: 16);
    return Rgba(
      (rgb >> 16) & 0xff,
      (rgb >> 8) & 0xff,
      rgb & 0xff,
      alpha / 255,
    );
  }

  final int r;
  final int g;
  final int b;
  final double a;

  Rgba withAlpha(double alpha) => Rgba(r, g, b, alpha.clamp(0.0, 1.0));

  bool get opaque => a >= 0.999;

  /// Straight-alpha source-over composite onto an opaque backdrop.
  Rgba over(Rgba backdrop) {
    if (opaque) return this;
    int mix(int top, int bottom) => (top * a + bottom * (1 - a)).round();
    return Rgba(mix(r, backdrop.r), mix(g, backdrop.g), mix(b, backdrop.b));
  }

  double get relativeLuminance {
    double channel(int value) {
      final c = value / 255;
      return c <= 0.04045
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
  }

  int get argb => ((a * 255).round() << 24) | (r << 16) | (g << 8) | b;

  String get hex {
    String two(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
    final rgb = '#${two(r)}${two(g)}${two(b)}';
    return opaque ? rgb : '$rgb${two((a * 255).round())}';
  }

  /// Hue in degrees, saturation and value in 0..1.
  ({double h, double s, double v}) get hsv {
    final rf = r / 255, gf = g / 255, bf = b / 255;
    final maxC = math.max(rf, math.max(gf, bf));
    final minC = math.min(rf, math.min(gf, bf));
    final delta = maxC - minC;
    double h;
    if (delta == 0) {
      h = 0;
    } else if (maxC == rf) {
      h = 60 * (((gf - bf) / delta) % 6);
    } else if (maxC == gf) {
      h = 60 * ((bf - rf) / delta + 2);
    } else {
      h = 60 * ((rf - gf) / delta + 4);
    }
    return (h: h < 0 ? h + 360 : h, s: maxC == 0 ? 0 : delta / maxC, v: maxC);
  }

  static Rgba fromHsv(double h, double s, double v, [double a = 1]) {
    final c = v * s;
    final x = c * (1 - ((h / 60) % 2 - 1).abs());
    final m = v - c;
    final (rf, gf, bf) = switch (h % 360) {
      < 60 => (c, x, 0.0),
      < 120 => (x, c, 0.0),
      < 180 => (0.0, c, x),
      < 240 => (0.0, x, c),
      < 300 => (x, 0.0, c),
      _ => (c, 0.0, x),
    };
    int byte(double f) => ((f + m) * 255).round().clamp(0, 255);
    return Rgba(byte(rf), byte(gf), byte(bf), a);
  }

  @override
  bool operator ==(Object other) => other is Rgba && other.argb == argb;

  @override
  int get hashCode => argb.hashCode;

  @override
  String toString() => hex;
}

/// WCAG 2.x contrast ratio between two opaque colours.
double contrastRatio(Rgba a, Rgba b) {
  final la = a.relativeLuminance;
  final lb = b.relativeLuminance;
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
