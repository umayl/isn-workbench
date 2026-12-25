/// Motion tokens in Flutter, with the reduced-motion substitute applied.
library;

import 'package:flutter/widgets.dart';

import 'theme_document.dart';

final class _SpecCurve extends Curve {
  const _SpecCurve(this.spec);

  final CurveSpec spec;

  @override
  double transformInternal(double t) => spec.transform(t);
}

Curve curveOf(CurveSpec spec) => _SpecCurve(spec);

/// One motion token as the widgets use it.
typedef ResolvedMotion = ({
  Duration duration,
  Curve curve,

  /// Under reduced motion only opacity may change; nothing travels.
  bool fadeOnly,
});

@immutable
final class WorkbenchMotion {
  const WorkbenchMotion(this.document, {required this.reduce, this.speed = 1});

  final ThemeDocument document;
  final bool reduce;
  final double speed;

  ResolvedMotion of(String name) {
    final spec = document.motion(name);
    final ms = spec.durationFor(reduce: reduce, speed: speed);
    return (
      duration: Duration(milliseconds: ms),
      curve: reduce ? Curves.linear : curveOf(spec.curve),
      fadeOnly: reduce,
    );
  }

  Duration duration(String name) => of(name).duration;

  Curve curve(String name) => of(name).curve;

  @override
  bool operator ==(Object other) =>
      other is WorkbenchMotion &&
      identical(other.document, document) &&
      other.reduce == reduce &&
      other.speed == speed;

  @override
  int get hashCode => Object.hash(identityHashCode(document), reduce, speed);
}
