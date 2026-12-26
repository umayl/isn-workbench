/// An authored scope from the core's outline, and sampled winning readings.
/// A null endpoint is open-ended, not an inferred study boundary.
typedef ScopeArc = ({
  String stream,
  int line,
  double? start,
  double? end,
  bool startClosed,
  bool endClosed,
  bool point,
  List<bool> wins,
});

typedef ScopeBounds = ({
  double? start,
  double? end,
  bool startClosed,
  bool endClosed,
  bool point,
});

/// Only literal endpoints can be projected without guessing bindings or
/// evaluating coordinate-dependent expressions at an arbitrary coordinate.
ScopeBounds? literalScopeBounds(String source) {
  final text = source.trim();
  if (text.length < 2 ||
      !'(['.contains(text[0]) ||
      !')]'.contains(text[text.length - 1])) {
    return null;
  }
  final sides = text.substring(1, text.length - 1).split(RegExp('⇒|=>'));
  if (sides.length > 2) return null;
  double? number(String side) {
    final value = side.trim().replaceFirst(RegExp(r'(ₜ|_t)$'), '').trim();
    if (!RegExp(r'^-?\d+(?:\.\d+)?(?:/\d+)?$').hasMatch(value)) return null;
    final parts = value.split('/');
    final numerator = double.tryParse(parts[0]);
    final denominator = parts.length == 1 ? 1.0 : double.tryParse(parts[1]);
    if (numerator == null || denominator == null || denominator == 0) {
      return null;
    }
    final result = numerator / denominator;
    return result.isFinite ? result : null;
  }

  if (sides.length == 1) {
    final value = number(sides.single);
    if (value == null || text[0] != '[' || text[text.length - 1] != ']') {
      return null;
    }
    return (
      start: value,
      end: value,
      startClosed: true,
      endClosed: true,
      point: true,
    );
  }
  final left = sides[0].trim();
  final right = sides[1].trim();
  final start = left.isEmpty ? null : number(left);
  final end = right.isEmpty ? null : number(right);
  if ((left.isNotEmpty && start == null) ||
      (right.isNotEmpty && end == null) ||
      (start != null && end != null && start > end)) {
    return null;
  }
  return (
    start: start,
    end: end,
    startClosed: text[0] == '[',
    endClosed: text[text.length - 1] == ']',
    point: false,
  );
}
