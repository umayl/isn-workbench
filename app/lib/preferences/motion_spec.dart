/// Motion vocabulary: named curves, springs and reduced-motion substitutes.
/// Pure Dart so the site exporter can turn the same tokens into CSS.
library;

import 'dart:math' as math;

/// A timing curve on normalised time, with a CSS rendering.
sealed class CurveSpec {
  const CurveSpec();

  static const named = <String, CurveSpec>{
    'linear': CubicCurveSpec('linear', 0, 0, 1, 1),
    'ease': CubicCurveSpec('ease', 0.25, 0.1, 0.25, 1),
    'easeIn': CubicCurveSpec('easeIn', 0.42, 0, 1, 1),
    'easeOut': CubicCurveSpec('easeOut', 0, 0, 0.58, 1),
    'easeInOut': CubicCurveSpec('easeInOut', 0.42, 0, 0.58, 1),
    'easeInCubic': CubicCurveSpec('easeInCubic', 0.55, 0.055, 0.675, 0.19),
    'easeOutCubic': CubicCurveSpec('easeOutCubic', 0.215, 0.61, 0.355, 1),
    'easeInOutCubic': CubicCurveSpec('easeInOutCubic', 0.645, 0.045, 0.355, 1),
    'easeOutQuart': CubicCurveSpec('easeOutQuart', 0.165, 0.84, 0.44, 1),
    'easeOutQuint': CubicCurveSpec('easeOutQuint', 0.23, 1, 0.32, 1),
    'easeOutExpo': CubicCurveSpec('easeOutExpo', 0.19, 1, 0.22, 1),
    'fastOutSlowIn': CubicCurveSpec('fastOutSlowIn', 0.4, 0, 0.2, 1),
    'exponentialDecay': SampledCurveSpec('exponentialDecay', _decay),
  };

  static double _decay(double t) => (1 - math.exp(-5 * t)) / (1 - math.exp(-5));

  /// A curve token is a name above or explicit `[x1, y1, x2, y2]` controls.
  static CurveSpec? parse(Object? json) {
    if (json is String) return named[json];
    if (json is List && json.length == 4 && json.every((v) => v is num)) {
      final [x1, y1, x2, y2] = [for (final v in json) (v as num).toDouble()];
      if (x1 < 0 || x1 > 1 || x2 < 0 || x2 > 1) return null;
      return CubicCurveSpec(
        'cubic(${_n(x1)}, ${_n(y1)}, ${_n(x2)}, ${_n(y2)})',
        x1,
        y1,
        x2,
        y2,
        explicit: true,
      );
    }
    return null;
  }

  String get name;

  /// The token form: a name or the four controls.
  Object get json => name;

  double transform(double t);

  String get css;
}

final class CubicCurveSpec extends CurveSpec {
  const CubicCurveSpec(
    this.name,
    this.x1,
    this.y1,
    this.x2,
    this.y2, {
    this.explicit = false,
  });

  @override
  final String name;
  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final bool explicit;

  @override
  Object get json => explicit ? [x1, y1, x2, y2] : name;

  double _bezier(double a, double b, double m) =>
      3 * a * (1 - m) * (1 - m) * m + 3 * b * (1 - m) * m * m + m * m * m;

  @override
  double transform(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    var lo = 0.0, hi = 1.0;
    for (var i = 0; i < 40; i++) {
      final mid = (lo + hi) / 2;
      if (_bezier(x1, x2, mid) < t) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return _bezier(y1, y2, (lo + hi) / 2);
  }

  @override
  String get css => name == 'linear'
      ? 'linear'
      : 'cubic-bezier(${_n(x1)}, ${_n(y1)}, ${_n(x2)}, ${_n(y2)})';
}

final class SampledCurveSpec extends CurveSpec {
  const SampledCurveSpec(this.name, this._f);

  @override
  final String name;
  final double Function(double) _f;

  @override
  double transform(double t) => t <= 0 ? 0 : (t >= 1 ? 1 : _f(t));

  @override
  String get css => _linearEasing(transform);
}

String _n(double value) {
  final text = value.toStringAsFixed(4);
  return text.contains('.')
      ? text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
      : text;
}

String _linearEasing(double Function(double) f, [int samples = 24]) {
  final points = [for (var i = 0; i <= samples; i++) _n(f(i / samples))];
  return 'linear(${points.join(', ')})';
}

/// How a motion behaves when motion is reduced. Themes cannot remove this.
enum ReducedMode { instant, crossfade }

typedef ReducedMotion = ({ReducedMode mode, int duration});

/// Longest crossfade a theme may substitute for reduced motion.
const maxReducedDuration = 200;

sealed class MotionSpec {
  const MotionSpec(this.name, this.reduced);

  final String name;
  final ReducedMotion reduced;

  /// Full-motion duration in milliseconds.
  int get duration;

  CurveSpec get curve;

  /// Effective duration in milliseconds under the given preferences.
  int durationFor({required bool reduce, double speed = 1}) {
    if (reduce) {
      return reduced.mode == ReducedMode.instant ? 0 : reduced.duration;
    }
    return (duration * speed).round();
  }

  /// Whether reduced motion keeps only an opacity change.
  bool crossfadeOnly(bool reduce) => reduce;

  Map<String, Object?> toJson();
}

final class TimedMotion extends MotionSpec {
  const TimedMotion(super.name, super.reduced, this.duration, this.curve);

  @override
  final int duration;
  @override
  final CurveSpec curve;

  @override
  Map<String, Object?> toJson() => {
    'duration': duration,
    'curve': curve.json,
    'reduced': _reducedJson(reduced),
  };
}

/// A damped spring from rest to target with no initial velocity.
final class SpringMotion extends MotionSpec {
  SpringMotion(
    super.name,
    super.reduced, {
    required this.mass,
    required this.stiffness,
    required this.damping,
  });

  final double mass;
  final double stiffness;
  final double damping;

  late final int _settle = _settleTime();

  double position(double seconds) {
    final w0 = math.sqrt(stiffness / mass);
    final zeta = damping / (2 * math.sqrt(stiffness * mass));
    final t = seconds;
    if (zeta < 1) {
      final wd = w0 * math.sqrt(1 - zeta * zeta);
      return 1 -
          math.exp(-zeta * w0 * t) *
              (math.cos(wd * t) + zeta * w0 / wd * math.sin(wd * t));
    }
    if (zeta == 1) {
      return 1 - math.exp(-w0 * t) * (1 + w0 * t);
    }
    final s = math.sqrt(zeta * zeta - 1);
    final r1 = -w0 * (zeta - s), r2 = -w0 * (zeta + s);
    return 1 - (r2 * math.exp(r1 * t) - r1 * math.exp(r2 * t)) / (r2 - r1);
  }

  int _settleTime() {
    var last = 0;
    for (var ms = 0; ms <= 5000; ms++) {
      if ((1 - position(ms / 1000)).abs() > 0.002) last = ms;
    }
    return last + 1;
  }

  @override
  int get duration => _settle;

  @override
  CurveSpec get curve => SampledCurveSpec(
    '$name spring',
    (t) => position(t * _settle / 1000),
  );

  @override
  Map<String, Object?> toJson() => {
    'type': 'spring',
    'mass': mass,
    'stiffness': stiffness,
    'damping': damping,
    'reduced': _reducedJson(reduced),
  };
}

Map<String, Object?> _reducedJson(ReducedMotion reduced) => {
  'mode': reduced.mode.name,
  if (reduced.mode == ReducedMode.crossfade) 'duration': reduced.duration,
};

/// Parses one motion token. Returns an error message instead of throwing.
({MotionSpec? spec, String? error}) parseMotion(
  String name,
  Object? json,
  ReducedMotion fallback,
) {
  if (json is! Map) return (spec: null, error: 'motion.$name is not an object');
  final reducedJson = json['reduced'];
  var reduced = fallback;
  if (reducedJson != null) {
    if (reducedJson is! Map) {
      return (spec: null, error: 'motion.$name.reduced is not an object');
    }
    final parsed = parseReduced(reducedJson);
    if (parsed.error case final error?) {
      return (spec: null, error: 'motion.$name.reduced: $error');
    }
    reduced = parsed.value!;
  }
  if (json['type'] == 'spring') {
    final mass = json['mass'], stiffness = json['stiffness'];
    final damping = json['damping'];
    if (mass is! num || stiffness is! num || damping is! num) {
      return (spec: null, error: 'motion.$name needs mass, stiffness, damping');
    }
    if (mass <= 0 || stiffness <= 0 || damping <= 0) {
      return (spec: null, error: 'motion.$name spring values must be positive');
    }
    return (
      spec: SpringMotion(
        name,
        reduced,
        mass: mass.toDouble(),
        stiffness: stiffness.toDouble(),
        damping: damping.toDouble(),
      ),
      error: null,
    );
  }
  final duration = json['duration'], curve = json['curve'];
  if (duration is! num || duration < 0 || duration > 5000) {
    return (spec: null, error: 'motion.$name.duration must be 0–5000 ms');
  }
  final spec = CurveSpec.parse(curve);
  if (spec == null) {
    return (
      spec: null,
      error: 'motion.$name.curve $curve is not a known curve or [x1, y1, x2, y2]',
    );
  }
  return (
    spec: TimedMotion(name, reduced, duration.round(), spec),
    error: null,
  );
}

({ReducedMotion? value, String? error}) parseReduced(Map<Object?, Object?> json) {
  final mode = switch (json['mode']) {
    'instant' => ReducedMode.instant,
    'crossfade' => ReducedMode.crossfade,
    _ => null,
  };
  if (mode == null) {
    return (value: null, error: 'mode must be "instant" or "crossfade"');
  }
  if (mode == ReducedMode.instant) {
    return (value: (mode: mode, duration: 0), error: null);
  }
  final duration = json['duration'];
  if (duration is! num || duration < 0 || duration > maxReducedDuration) {
    return (
      value: null,
      error: 'crossfade duration must be 0–$maxReducedDuration ms',
    );
  }
  return (value: (mode: mode, duration: duration.round()), error: null);
}
