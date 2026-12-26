import 'dart:convert';
import 'dart:math' as math;

import '../contracts/workbench.dart';
import '../editor/isn_lexer.dart';
import 'content_id.dart';
import 'intake_issue.dart';
import 'layers.dart';

/// The Orbit view's free inputs, as its upstream source names them (design record §73).
const orbitRadius = 'r';
const orbitTurn = 'turn';

typedef _Endpoint = ({String key, double value, SourceRange scope});

/// Offers bindings for Orbit's unbound inputs (§73 Q1). Nothing here is applied: the result is an
/// [OrbitOffer] with exact expressions, rationale and evidence, adopted only by
/// `AcceptOrbitBindings` for the same revision and view.
///
/// - `turn` = 2π / the members' finite, nonzero scope extent: one revolution over the extent.
///   2π is computed by the host, so the expression is an approximate decimal and says so.
/// - `r` = the largest |value| seen in [seen], labelled "seen", never a proven bound, and only
///   from exact finite numeric readings of the members.
///
/// Only names in [unbound] are offered: an authored binding stands as written. Returns `null`
/// when nothing can be offered; there is never a fallback number.
Future<OrbitOffer?> offerOrbitBindings({
  required CoreRespond respond,
  required TrailContext context,
  required String document,
  required Set<String> unbound,
  required List<String> members,
  Iterable<ReadFrame> seen = const [],
}) async {
  final bindings = <OrbitBinding>[];
  if (unbound.contains(orbitTurn)) {
    final turn = await _turn(respond, context.model.source, document, members);
    if (turn != null) bindings.add(turn);
  }
  if (unbound.contains(orbitRadius)) {
    final radius = _radius(seen, members, context);
    if (radius != null) bindings.add(radius);
  }
  if (bindings.isEmpty) return null;
  final id = contentIdOf(
    jsonEncode([
      context.model.study,
      context.model.id,
      context.view.id,
      for (final b in bindings) [b.name, b.expression],
    ]),
  );
  return (
    id: 'orbit-${id.substring(7, 23)}',
    revision: context.model.id,
    view: context.view.id,
    bindings: List<OrbitBinding>.unmodifiable(bindings),
  );
}

/// Whether [offer] may still be accepted for what is displayed.
bool offerIsCurrent(OrbitOffer offer, TrailContext displayed) =>
    offer.revision == displayed.model.id && offer.view == displayed.view.id;

/// The binding text accepting [offer] writes into the program's free inputs.
Map<String, String> offerInputs(OrbitOffer offer) => {
  for (final b in offer.bindings) b.name: b.expression,
};

Future<OrbitBinding?> _turn(
  CoreRespond respond,
  String source,
  String document,
  List<String> members,
) async {
  final outline = await outlineOf(respond, document, source);
  _Endpoint? first, last;
  for (final stream in outline.streams) {
    if (!members.contains(stream.name)) continue;
    for (final entry in stream.entries) {
      final ends = _scopeEnds(
        source.substring(entry.scope.start, entry.scope.end),
      );
      if (ends == null) return null;
      final parameters = stream.params.map((p) => p.name).toSet();
      if ([ends.$1, ends.$2].any(
        (end) => lex(end).any(
          (token) =>
              token.kind == TokenKind.name &&
              parameters.contains(token.of(end)),
        ),
      )) {
        return null;
      }
      final start = await _read(respond, source, ends.$1, entry.scope);
      final end = await _read(respond, source, ends.$2, entry.scope);
      if (start == null || end == null) return null;
      if (first == null || start.value < first.value) first = start;
      if (last == null || end.value > last.value) last = end;
    }
  }
  if (first == null || last == null) return null;
  final extent = last.value - first.value;
  if (!extent.isFinite || extent == 0) return null;
  final turn = 2 * math.pi / extent;
  return (
    name: orbitTurn,
    expression: '$turn',
    rationale:
        'One revolution over the scope extent ${first.key} to ${last.key} '
        '(${_number(extent)}): 2π / ${_number(extent)}, with 2π computed by the '
        'workbench, so this value is approximate.',
    evidence: List<SourceRange>.unmodifiable({first.scope, last.scope}),
  );
}

/// The two endpoint expressions of a scope such as `[0ₜ ⇒ 5ₜ]` or `[2ₜ]`, or `null` when an
/// end is open (`[⇒]`, `[aₜ ⇒]`) or the scope is empty, which has no finite extent.
(String, String)? _scopeEnds(String scope) {
  final text = scope.trim();
  if (!text.startsWith('[') || !text.endsWith(']')) return null;
  final inner = text.substring(1, text.length - 1);
  final parts = inner.split(RegExp('⇒|=>'));
  String tag(String side) =>
      side.trim().replaceAll(RegExp(r'(ₜ|_t)(?![A-Za-z0-9_])'), '').trim();
  if (parts.length == 1) {
    final point = tag(parts.single);
    return point.isEmpty ? null : (point, point);
  }
  if (parts.length != 2) return null;
  final start = tag(parts[0]), end = tag(parts[1]);
  if (start.isEmpty || end.isEmpty) return null;
  return (start, end);
}

Future<_Endpoint?> _read(
  CoreRespond respond,
  String source,
  String expression,
  SourceRange scope,
) async {
  final text = await respond(
    jsonEncode({'source': source, 'query': expression, 'at': '0'}),
  );
  final json = jsonDecode(text) as Map<String, dynamic>;
  final reading = json['reading'] as Map?;
  final value = reading?['value'] as Map?;
  final number = value?['float'];
  if (reading?['kind'] != 'value' ||
      value?['type'] != 'number' ||
      value?['exact'] != true ||
      number is! num ||
      !number.isFinite) {
    return null;
  }
  return (
    key: value!['display'] as String,
    value: number.toDouble(),
    scope: scope,
  );
}

OrbitBinding? _radius(
  Iterable<ReadFrame> seen,
  List<String> members,
  TrailContext context,
) {
  ({String display, double magnitude, String coordinate, ReadingValue reading})?
  best;
  for (final frame in seen) {
    if (frame.request.context.model.id != context.model.id) continue;
    for (final MapEntry(key: name, value: reading) in frame.readings.entries) {
      if (!members.contains(name) ||
          reading.kind != ReadingKind.value ||
          reading.exact != true) {
        continue;
      }
      final display = reading.display.trim();
      final magnitude = _parse(display)?.abs();
      if (magnitude == null || !magnitude.isFinite) continue;
      if (best == null || magnitude > best.magnitude) {
        best = (
          display: display.startsWith('-') ? display.substring(1) : display,
          magnitude: magnitude,
          coordinate: frame.request.context.coordinate.display,
          reading: reading,
        );
      }
    }
  }
  if (best == null || best.magnitude == 0) return null;
  return (
    name: orbitRadius,
    expression: best.display,
    rationale:
        'The largest |value| seen so far (at t = ${best.coordinate}). Seen, not a proven '
        'bound: a larger value may lie between the coordinates read.',
    evidence: [?best.reading.from],
  );
}

double? _parse(String display) {
  final parts = display.split('/');
  if (parts.length == 2) {
    final n = double.tryParse(parts[0]), d = double.tryParse(parts[1]);
    return n == null || d == null || d == 0 ? null : n / d;
  }
  return double.tryParse(display);
}

String _number(double value) =>
    value == value.roundToDouble() ? value.toInt().toString() : '$value';
