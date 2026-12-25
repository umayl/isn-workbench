/// Exports of what the study reads: one coordinate as JSON, a range of coordinates as CSV.
library;

import 'dart:convert';

/// One stream's reading as exported: the core's own value, never a rounded one.
typedef ExportedReading = ({
  String kind,
  String display,
  String? type,
  String? value,
  bool? exact,
});

/// The readings at one coordinate, by stream, in the order the core lists the streams.
typedef ExportedFrame = ({String at, Map<String, ExportedReading> readings});

/// [frame] as JSON. Exact values are the core's exact rationals, as strings, so nothing is lost to
/// a float; `exact` is kept as the core gave it, and absent where the core gave none.
String readingJson(ExportedFrame frame) =>
    '${const JsonEncoder.withIndent('  ').convert({
      'isn_reading': 0,
      'at': frame.at,
      'readings': {
        for (final MapEntry(key: name, value: reading) in frame.readings.entries) name: {'kind': reading.kind, 'type': ?reading.type, 'value': ?reading.value, 'exact': ?reading.exact, 'display': reading.display},
      },
    })}\n';

/// [frames] as CSV: a column for the coordinate, then one per stream, a row per coordinate. A
/// cell holds the core's value, or its display where there is no value, such as `no value`.
String readingsCsv(String axis, List<ExportedFrame> frames) {
  final names = <String>{
    for (final frame in frames)
      for (final name in frame.readings.keys) name,
  }.toList();
  String row(Iterable<String> cells) => '${cells.map(_csvCell).join(',')}\r\n';
  return [
    row([axis, ...names]),
    for (final frame in frames)
      row([
        frame.at,
        for (final name in names)
          switch (frame.readings[name]) {
            null => '',
            final reading => reading.value ?? reading.display,
          },
      ]),
  ].join();
}

String _csvCell(String cell) => cell.contains(RegExp('[",\r\n]'))
    ? '"${cell.replaceAll('"', '""')}"'
    : cell;

/// The coordinates from [from] to [to], [step] apart, all exact: integers, decimals or `n/d`.
/// [to] is included when a step lands on it. Throws [ArgumentError] for a coordinate that is not
/// such a number, a step that is not positive, or [to] before [from].
List<String> coordinatesOver(String from, String to, String step) {
  final start = _Rational.parse(from, 'from');
  final end = _Rational.parse(to, 'to');
  final by = _Rational.parse(step, 'step');
  if (by.numerator <= BigInt.zero) {
    throw ArgumentError.value(step, 'step', 'must be more than 0');
  }
  if (end < start) throw ArgumentError.value(to, 'to', 'is before `from`');
  return [for (var at = start; !(end < at); at = at + by) at.toString()];
}

final class _Rational {
  _Rational(BigInt numerator, BigInt denominator)
    : this._reduced(numerator, denominator, numerator.gcd(denominator));

  _Rational._reduced(BigInt numerator, BigInt denominator, BigInt gcd)
    : numerator = numerator ~/ gcd,
      denominator = denominator ~/ gcd;

  static final _form = RegExp(r'^\s*(-?)(\d+)(?:\.(\d+)|/(\d+))?\s*$');

  factory _Rational.parse(String text, String name) {
    final match = _form.firstMatch(text);
    final over = match?[4] == null ? null : BigInt.parse(match![4]!);
    if (match == null || over == BigInt.zero) {
      throw ArgumentError.value(text, name, 'is not an exact number');
    }
    final sign = match[1] == '-' ? -BigInt.one : BigInt.one;
    final whole = BigInt.parse(match[2]!);
    if (match[3] case final fraction?) {
      final scale = BigInt.from(10).pow(fraction.length);
      return _Rational(sign * (whole * scale + BigInt.parse(fraction)), scale);
    }
    return _Rational(sign * whole, over ?? BigInt.one);
  }

  final BigInt numerator;
  final BigInt denominator;

  _Rational operator +(_Rational other) => _Rational(
    numerator * other.denominator + other.numerator * denominator,
    denominator * other.denominator,
  );

  bool operator <(_Rational other) =>
      numerator * other.denominator < other.numerator * denominator;

  /// An integer, a terminating decimal, or `n/d`.
  @override
  String toString() {
    if (denominator == BigInt.one) return '$numerator';
    var rest = denominator;
    var digits = 0;
    final two = BigInt.two, five = BigInt.from(5), ten = BigInt.from(10);
    var twos = 0, fives = 0;
    while (rest % two == BigInt.zero) {
      rest ~/= two;
      twos++;
    }
    while (rest % five == BigInt.zero) {
      rest ~/= five;
      fives++;
    }
    if (rest != BigInt.one) return '$numerator/$denominator';
    digits = twos > fives ? twos : fives;
    final scaled = numerator * ten.pow(digits) ~/ denominator;
    final negative = scaled.isNegative;
    final text = scaled.abs().toString().padLeft(digits + 1, '0');
    return '${negative ? '-' : ''}${text.substring(0, text.length - digits)}'
        '.${text.substring(text.length - digits)}';
  }
}
