import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../contracts/workbench.dart';
import '../orbit_theme.dart';
import 'scope_arc.dart';

class OrbitInstrument extends StatefulWidget {
  const OrbitInstrument({
    super.key,
    required this.palette,
    required this.frame,
    required this.paths,
    required this.gaps,
    this.hiddenGuide = const {},
    required this.traceCoordinates,
    required this.guideReading,
    this.scopes = const [],
    required this.staleMarks,
    required this.onInspect,
    required this.onViews,
    required this.onPlayback,
    required this.onScrub,
  });

  final OrbitTheme palette;
  final ReadFrame? frame;
  final List<List<SceneMark?>> paths;
  final Set<int> gaps;
  final Set<int> hiddenGuide;
  final List<AxisCoordinate> traceCoordinates;
  final String? guideReading;
  final List<ScopeArc> scopes;
  final Set<String> staleMarks;
  final VoidCallback onInspect;
  final void Function(BuildContext, Offset?) onViews;
  final VoidCallback onPlayback;
  final ValueChanged<double> onScrub;

  @override
  State<OrbitInstrument> createState() => _OrbitInstrumentState();
}

class _OrbitInstrumentState extends State<OrbitInstrument> {
  final _focus = FocusNode(debugLabel: 'Canvas');
  double _zoom = 1;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(OrbitInstrument oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.frame?.request.context.view.id !=
        widget.frame?.request.context.view.id) {
      _zoom = 1;
    }
  }

  void _zoomBy(double factor) =>
      setState(() => _zoom = (_zoom * factor).clamp(1, 8));

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.space): widget.onPlayback,
      const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
          widget.onViews(context, null),
      const SingleActivator(LogicalKeyboardKey.f10, shift: true): () =>
          widget.onViews(context, null),
      const SingleActivator(LogicalKeyboardKey.add): () => _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.add, shift: true): () =>
          _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.numpadAdd): () => _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.equal, shift: true): () =>
          _zoomBy(1.25),
      const SingleActivator(LogicalKeyboardKey.minus): () => _zoomBy(0.8),
      const SingleActivator(LogicalKeyboardKey.numpadSubtract): () =>
          _zoomBy(0.8),
      const SingleActivator(LogicalKeyboardKey.enter): widget.onInspect,
    },
    child: Focus(
      focusNode: _focus,
      onFocusChange: (_) => setState(() {}),
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          final frame = widget.frame;
          final paths = widget.paths;
          final lanes = frame?.request.context.view.id == 'lanes';
          final marks = frame?.marks ?? const <SceneMark>[];
          final camera = _Camera.fit(
            size,
            paths.expand((path) => path),
            marks,
            zoom: _zoom,
            proportional: !lanes,
          );
          final readingEntry = frame?.readings.entries.firstOrNull;
          final reading = readingEntry?.value;
          final mark = marks.where((item) => item.drawn).firstOrNull;
          final selected = mark == null ? null : camera.point(mark);
          final floor = _pointAt(
            paths.firstOrNull,
            widget.traceCoordinates,
            frame?.request.context.coordinate.number,
            camera,
          );
          final guide = _pointAt(
            paths.length > 2 ? paths[2] : null,
            widget.traceCoordinates,
            frame?.request.context.coordinate.number,
            camera,
          );
          Offset? cursorEnd;
          Offset? cursorStart;
          if (selected != null && floor != null && guide != null) {
            final direction = floor - guide;
            if (direction.distance > 0.001) {
              final unit = direction / direction.distance;
              cursorStart = guide - unit * 14;
              cursorEnd =
                  floor +
                  unit * math.max(100, (selected - floor).distance + 24);
            }
          }
          final note = switch (reading?.kind) {
            ReadingKind.value => reading!.display,
            ReadingKind.gap => 'No value',
            ReadingKind.empty => '∅',
            ReadingKind.unfinished => 'Unfinished',
            ReadingKind.depends => 'Depends on an input',
            ReadingKind.error => 'Reading unavailable',
            null => null,
          };
          final labelAnchor = cursorEnd ?? selected;
          final noteLeft = labelAnchor == null
              ? 12.0
              : (labelAnchor.dx + 8).clamp(
                  12.0,
                  math.max(12.0, size.width - 180),
                );
          final noteTop = labelAnchor == null
              ? 36.0
              : (labelAnchor.dy - 22).clamp(
                  4.0,
                  math.max(4.0, size.height - 80),
                );
          return Semantics(
            container: true,
            label: [
              'VISN canvas',
              if (widget.gaps.isNotEmpty && widget.guideReading != null)
                '${widget.guideReading} has sampled gaps',
              if (widget.scopes.isNotEmpty)
                '${widget.scopes.length} supported authored scopes, lines '
                    '${widget.scopes.map((scope) => scope.line).join(', ')}; '
                    'winning portions are sampled',
              if (widget.scopes.length > 8) 'first 8 scopes drawn',
            ].join(', '),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapDown: (event) {
                _focus.requestFocus();
                widget.onViews(context, event.globalPosition);
              },
              onLongPressStart: (event) {
                _focus.requestFocus();
                widget.onViews(context, event.globalPosition);
              },
              onTapUp: (event) {
                _focus.requestFocus();
                final floor = paths.firstOrNull;
                if (floor == null || !_zoom.isFinite) return;
                var bestDistance = 28.0;
                int? bestIndex;
                for (final (index, mark) in floor.indexed) {
                  final point = mark == null ? null : camera.point(mark);
                  if (point == null) continue;
                  final distance = (point - event.localPosition).distance;
                  if (distance < bestDistance) {
                    bestIndex = index;
                    bestDistance = distance;
                  }
                }
                if (bestIndex != null) {
                  widget.onScrub(bestIndex / (floor.length - 1));
                }
              },
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _OrbitPainter(
                          palette: widget.palette,
                          camera: camera,
                          paths: paths,
                          gaps: widget.gaps,
                          hiddenGuide: widget.hiddenGuide,
                          marks: marks,
                          staleMarks: widget.staleMarks,
                          focused: _focus.hasPrimaryFocus,
                          coordinates: widget.traceCoordinates,
                          guideReading: widget.guideReading,
                          scopes: widget.scopes,
                          guideIsGap:
                              frame?.readings[widget.guideReading]?.kind ==
                              ReadingKind.gap,
                          cursorStart: cursorStart,
                          cursorEnd: cursorEnd,
                          staticLayer: true,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _OrbitPainter(
                          palette: widget.palette,
                          camera: camera,
                          paths: paths,
                          gaps: widget.gaps,
                          hiddenGuide: widget.hiddenGuide,
                          marks: marks,
                          staleMarks: widget.staleMarks,
                          focused: _focus.hasPrimaryFocus,
                          coordinates: widget.traceCoordinates,
                          guideReading: widget.guideReading,
                          scopes: widget.scopes,
                          guideIsGap:
                              frame?.readings[widget.guideReading]?.kind ==
                              ReadingKind.gap,
                          cursorStart: cursorStart,
                          cursorEnd: cursorEnd,
                          staticLayer: false,
                        ),
                      ),
                    ),
                  ),
                  if (note != null && size.height > 110)
                    Positioned(
                      left: noteLeft.toDouble(),
                      top: noteTop.toDouble(),
                      width: math.min(240, math.max(0, size.width - noteLeft)),
                      child: TextButton(
                        onPressed: widget.onInspect,
                        style: TextButton.styleFrom(
                          foregroundColor: widget.palette.ink,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '${readingEntry!.key}  ',
                                    style: TextStyle(
                                      color: widget.palette.secondary,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                  TextSpan(
                                    text: note,
                                    style: TextStyle(
                                      fontFamily: widget.palette.notationFont,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (_readingDetail(reading!, frame!)
                                case final detail?)
                              Text(
                                detail,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: widget.palette.secondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (guide != null && widget.guideReading != null)
                    if (frame?.readings[widget.guideReading]
                        case final secondary?
                        when (secondary.kind == ReadingKind.value &&
                                secondary.from != null) ||
                            secondary.kind == ReadingKind.gap)
                      Positioned(
                        left: (guide.dx + 8).clamp(
                          4.0,
                          math.max(4.0, size.width - 160),
                        ),
                        top: (guide.dy + 8).clamp(
                          4.0,
                          math.max(4.0, size.height - 24),
                        ),
                        child: IgnorePointer(
                          child: Text(
                            '${widget.guideReading}  ${secondary.kind == ReadingKind.gap ? 'no value' : secondary.display}',
                            style: TextStyle(
                              fontFamily: widget.palette.notationFont,
                              fontSize: 11,
                              color: secondary.kind == ReadingKind.gap
                                  ? widget.palette.gap
                                  : widget.palette.secondary,
                            ),
                          ),
                        ),
                      ),
                  Positioned(
                    right: 2,
                    bottom: 0,
                    child: Row(
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Zoom out',
                          onPressed: _zoom > 1 ? () => _zoomBy(0.8) : null,
                          icon: const Icon(Icons.remove, size: 15),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Zoom in',
                          onPressed: _zoom < 8 ? () => _zoomBy(1.25) : null,
                          icon: const Icon(Icons.add, size: 15),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

String? _readingDetail(ReadingValue reading, ReadFrame frame) {
  final parts = <String>[];
  if (reading.kind == ReadingKind.value) {
    if (reading.exact == true &&
        reading.key != null &&
        reading.key != reading.display) {
      parts.add('= ${reading.key}');
    }
    if (reading.exact == true) parts.add('exact');
    if (reading.exact == false) parts.add('≈');
  }
  final range = reading.from;
  final model = frame.request.context.model;
  if (range != null &&
      range.document == '${model.study}:${model.id}' &&
      range.start >= 0 &&
      range.start <= model.source.length) {
    final line =
        '\n'.allMatches(model.source.substring(0, range.start)).length + 1;
    parts.add('from line $line');
  }
  return parts.isEmpty ? null : parts.join('  ·  ');
}

Offset? _pointAt(
  List<SceneMark?>? path,
  List<AxisCoordinate> coordinates,
  double? at,
  _Camera camera,
) {
  if (path == null || at == null || path.length != coordinates.length) {
    return null;
  }
  for (var i = 0; i < coordinates.length; i++) {
    final value = coordinates[i].number;
    if (value == null) return null;
    if ((value - at).abs() < 1e-9) {
      final mark = path[i];
      return mark == null ? null : camera.point(mark);
    }
    if (value > at && i > 0) {
      final previous = coordinates[i - 1].number;
      final a = path[i - 1], b = path[i];
      if (previous == null || value <= previous || a == null || b == null) {
        return null;
      }
      final p = camera.point(a), q = camera.point(b);
      if (p == null || q == null) return null;
      return Offset.lerp(p, q, (at - previous) / (value - previous));
    }
  }
  return null;
}

final class _Camera {
  _Camera(this.center, this.worldCenter, this.xScale, this.yScale);

  factory _Camera.fit(
    Size size,
    Iterable<SceneMark?> path,
    Iterable<SceneMark> marks, {
    required double zoom,
    required bool proportional,
  }) {
    // Keep the camera stable while scrubbing; only use the current mark
    // when there is no bounded trajectory to fit.
    final track = path.whereType<SceneMark>().toList();
    final data = track.isEmpty ? marks.where((mark) => mark.drawn) : track;
    final points = [
      for (final mark in data) ...[
        ?worldPoint(mark),
        if (mark.kind == MarkKind.line) ?worldPoint(mark, '2'),
      ],
    ];
    final bounds =
        points.fold<Rect?>(null, (rect, point) {
          final next = Rect.fromCircle(center: point, radius: 0);
          return rect == null ? next : rect.expandToInclude(next);
        }) ??
        Rect.zero;
    final plot = Rect.fromLTWH(
      24,
      30,
      math.max(1, size.width - 52),
      math.max(1, size.height - 78),
    );
    final x = plot.width / math.max(1, bounds.width);
    final y = plot.height / math.max(1, bounds.height);
    final equal = math.min(x, y);
    return _Camera(
      plot.center,
      bounds.center,
      (proportional ? equal : x) * zoom,
      (proportional ? equal : y) * zoom,
    );
  }

  final Offset center;
  final Offset worldCenter;
  final double xScale;
  final double yScale;

  @override
  bool operator ==(Object other) =>
      other is _Camera &&
      center == other.center &&
      worldCenter == other.worldCenter &&
      xScale == other.xScale &&
      yScale == other.yScale;

  @override
  int get hashCode => Object.hash(center, worldCenter, xScale, yScale);

  static Offset? worldPoint(SceneMark mark, [String suffix = '']) {
    final x = mark.positions['x$suffix'];
    final y = mark.positions['y$suffix'];
    return x == null && y == null ? null : Offset(x ?? 0, y ?? 0);
  }

  Offset? point(SceneMark mark, [String suffix = '']) {
    final value = worldPoint(mark, suffix);
    if (value == null) return null;
    return center +
        Offset(
          (value.dx - worldCenter.dx) * xScale,
          (worldCenter.dy - value.dy) * yScale,
        );
  }
}

final class _OrbitPainter extends CustomPainter {
  const _OrbitPainter({
    required this.palette,
    required this.camera,
    required this.paths,
    required this.gaps,
    required this.hiddenGuide,
    required this.marks,
    required this.staleMarks,
    required this.focused,
    required this.coordinates,
    required this.guideReading,
    required this.scopes,
    required this.guideIsGap,
    required this.cursorStart,
    required this.cursorEnd,
    required this.staticLayer,
  });

  final OrbitTheme palette;
  final _Camera camera;
  final List<List<SceneMark?>> paths;
  final Set<int> gaps;
  final Set<int> hiddenGuide;
  final List<SceneMark> marks;
  final Set<String> staleMarks;
  final bool focused;
  final List<AxisCoordinate> coordinates;
  final String? guideReading;
  final List<ScopeArc> scopes;
  final bool guideIsGap;
  final Offset? cursorStart;
  final Offset? cursorEnd;
  final bool staticLayer;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (!staticLayer) {
      _paintCursorAndMarks(canvas);
      canvas.restore();
      return;
    }
    final columns = math.max(0, ((size.width - 10) / 24).ceil());
    final rows = math.max(0, ((size.height - 10) / 24).ceil());
    final points = Float32List(columns * rows * 2);
    var index = 0;
    for (var column = 0; column < columns; column++) {
      for (var row = 0; row < rows; row++) {
        points[index++] = 10.0 + column * 24;
        points[index++] = 10.0 + row * 24;
      }
    }
    if (points.isNotEmpty && palette.gridRadius > 0) {
      canvas.drawRawPoints(
        PointMode.points,
        points,
        Paint()
          ..color = palette.grid
          ..strokeCap = StrokeCap.round
          ..strokeWidth = palette.gridRadius * 2,
      );
    }
    if (focused) {
      canvas.drawRect(
        (Offset.zero & size).deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = palette.hairline
          ..color = palette.secondary,
      );
    }
    for (final (track, path) in paths.indexed) {
      final stroke = Paint()
        ..strokeWidth = track == 1 ? 1 : palette.hairline
        ..color = switch (track) {
          0 => palette.floor,
          1 => palette.ink,
          _ => palette.secondary,
        }
        ..style = PaintingStyle.stroke;
      final line = Path();
      var connected = false;
      for (final (index, mark) in path.indexed) {
        final point =
            mark == null ||
                (track == 2 &&
                    (gaps.contains(index) || hiddenGuide.contains(index)))
            ? null
            : camera.point(mark);
        if (point == null) {
          connected = false;
        } else if (connected) {
          line.lineTo(point.dx, point.dy);
        } else {
          line.moveTo(point.dx, point.dy);
          connected = true;
        }
      }
      if (track != 2) {
        canvas.drawPath(line, stroke);
      } else {
        for (final metric in line.computeMetrics()) {
          for (var next = 0.0; next < metric.length; next += 7) {
            canvas.drawPath(
              metric.extractPath(next, math.min(next + 4, metric.length)),
              stroke,
            );
          }
        }
      }
    }
    if (paths.length == 3) {
      final floor = paths[0];
      if (floor.length > 1 && floor.length == coordinates.length) {
        for (var i = 0; i <= 3; i++) {
          final index = (floor.length - 1) * i ~/ 3;
          final mark = floor[index];
          final point = mark == null ? null : camera.point(mark);
          if (point == null) continue;
          final guideMark = index < paths[2].length ? paths[2][index] : null;
          final guidePoint = guideMark == null ? null : camera.point(guideMark);
          final direction = guidePoint == null ? null : point - guidePoint;
          final unit = direction != null && direction.distance > .001
              ? direction / direction.distance
              : const Offset(0, -1);
          final tick = Paint()
            ..color = palette.secondary
            ..strokeWidth = palette.hairline;
          canvas.drawLine(point, point - unit * 7, tick);
          final text = '${coordinates[index].display}ₜ';
          var labelPosition = point - unit * 18 - const Offset(7, 6);
          if (compact) {
            final measure = TextPainter(
              text: TextSpan(
                text: text,
                style: TextStyle(
                  fontFamily: palette.notationFont,
                  fontSize: 12,
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            final tangent = Offset(-unit.dy, unit.dx);
            final side = tangent.dx * (size.width / 2 - point.dx) >= 0
                ? 1.0
                : -1.0;
            final clearance =
                (tangent.dx.abs() * measure.width +
                        tangent.dy.abs() * measure.height) /
                    2 +
                4;
            final centers = [
              point - unit * 18 + tangent * side * clearance,
              point - unit * 18 - tangent * side * clearance,
              point + unit * 18 + tangent * side * clearance,
              point + unit * 18 - tangent * side * clearance,
            ];
            Rect? best;
            var bestScore = double.infinity;
            for (final center in centers) {
              final candidate = Rect.fromLTWH(
                (center.dx - measure.width / 2).clamp(
                  0.0,
                  math.max(0.0, size.width - measure.width),
                ),
                (center.dy - measure.height / 2).clamp(
                  0.0,
                  math.max(0.0, size.height - measure.height),
                ),
                measure.width,
                measure.height,
              );
              final clear = candidate.inflate(2);
              var score =
                  (candidate.center - point).distance +
                  (candidate.center - center).distance;
              if (placedLabels.any((label) => label.overlaps(clear))) {
                score += size.longestSide * 20;
              }
              if (cursorStart != null &&
                  cursorEnd != null &&
                  _segmentIntersectsRect(cursorStart!, cursorEnd!, clear)) {
                score += size.longestSide * 10;
              }
              for (final path in paths) {
                Offset? previous;
                for (final mark in path) {
                  final current = mark == null ? null : camera.point(mark);
                  if (current != null &&
                      previous != null &&
                      _segmentIntersectsRect(previous, current, clear)) {
                    score += size.longestSide;
                  }
                  previous = current;
                }
              }
              for (final gapIndex in gaps) {
                if (gapIndex < 0 || gapIndex >= paths[2].length) continue;
                final mark = paths[2][gapIndex];
                final hatch = mark == null ? null : camera.point(mark);
                if (hatch != null &&
                    _segmentIntersectsRect(
                      hatch - const Offset(2, -4),
                      hatch + const Offset(2, -4),
                      clear,
                    )) {
                  score += size.longestSide * 2;
                }
              }
              if (score < bestScore) {
                best = candidate;
                bestScore = score;
              }
            }
            placedLabels.add(best!);
            labelPosition = best.topLeft;
            measure.dispose();
          }
          _label(canvas, text, labelPosition, palette.secondary);
        }
      }
      _paintScopes(canvas, size);
      final gap = <Offset>[];
      for (final i in gaps) {
        if (i < 0 || i >= paths[2].length) continue;
        final guide = paths[2][i];
        final point = guide == null ? null : camera.point(guide);
        if (point != null) gap.add(point);
      }
      if (gap.length > 2) {
        final hatch = Paint()
          ..color = palette.secondary.withValues(alpha: 0.5)
          ..strokeWidth = palette.hairline;
        for (final point in gap) {
          canvas.drawLine(
            point - const Offset(2, -4),
            point + const Offset(2, -4),
            hatch,
          );
        }
        if (!guideIsGap && size.width >= 500) {
          _label(
            canvas,
            '${guideReading ?? ''} · no value',
            gap[gap.length ~/ 2] + const Offset(2, 9),
            palette.secondary,
          );
        }
      }
    }
    canvas.restore();
  }

  void _paintCursorAndMarks(Canvas canvas) {
    if (paths.length == 3 && cursorStart != null && cursorEnd != null) {
      canvas.drawLine(
        cursorStart!,
        cursorEnd!,
        Paint()
          ..color = palette.secondary
          ..strokeWidth = palette.hairline,
      );
    }
    for (final mark in marks.where((mark) => mark.drawn)) {
      final point = camera.point(mark);
      if (point == null) continue;
      final paint = Paint()
        ..color = switch (mark.fill) {
          (r: final r, g: final g, b: final b) => Color.from(
            alpha: 1,
            red: r,
            green: g,
            blue: b,
          ),
          null => palette.ink,
        };
      switch (mark.kind) {
        case MarkKind.dot:
          final radius = mark.size == null
              ? 4.0
              : mark.size! * math.min(camera.xScale, camera.yScale) / 2;
          if (!radius.isFinite || radius <= 0) continue;
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = palette.hairline;
          canvas.drawCircle(point, radius + 3, paint);
          if (!staleMarks.contains(mark.id)) {
            paint.style = PaintingStyle.fill;
            canvas.drawCircle(point, radius, paint);
double? _coordinateAtPoint(
  List<SceneMark?>? path,
  List<AxisCoordinate> coordinates,
  _Camera camera,
  Offset point, {
  required double maxDistance,
}) {
  if (path == null || path.length != coordinates.length) return null;
  var distance = maxDistance;
  double? coordinate;
  for (var i = 0; i < path.length; i++) {
    final mark = path[i];
    final value = coordinates[i].number;
    final current = mark == null ? null : camera.point(mark);
    if (value == null || !value.isFinite || current == null) continue;
    final pointDistance = (point - current).distance;
    if (pointDistance < distance) {
      distance = pointDistance;
      coordinate = value;
    }
    if (i == 0) continue;
    final priorMark = path[i - 1];
    final priorValue = coordinates[i - 1].number;
    final prior = priorMark == null ? null : camera.point(priorMark);
    if (prior == null || priorValue == null || !priorValue.isFinite) continue;
    final delta = current - prior;
    final lengthSquared = delta.distanceSquared;
    if (lengthSquared <= 0) continue;
    final relative = point - prior;
    final fraction =
        ((relative.dx * delta.dx + relative.dy * delta.dy) / lengthSquared)
            .clamp(0.0, 1.0);
    final projected = prior + delta * fraction;
    final segmentDistance = (point - projected).distance;
    if (segmentDistance < distance) {
      distance = segmentDistance;
      coordinate = priorValue + (value - priorValue) * fraction;
    }
  }
  return coordinate;
}

          }
        case MarkKind.line:
          final other = camera.point(mark, '2');
          if (other == null) continue;
          paint.strokeWidth = mark.size == null
              ? palette.hairline
              : mark.size! * math.min(camera.xScale, camera.yScale);
          canvas.drawLine(point, other, paint);
        case MarkKind.text:
          _label(canvas, mark.text ?? '', point, paint.color);
        case null:
          break;
      }
    }
  }

  void _paintScopes(Canvas canvas, Size size) {
    if (paths.length < 3 || coordinates.length < 2) return;
    final floor = paths[0], guide = paths[2];
    if (floor.length != coordinates.length ||
        guide.length != coordinates.length) {
      return;
    }
    final shown = scopes.take(8).toList(growable: false);
    final color = palette.secondary;
    final width = palette.hairline;
    final firstCoordinate = coordinates.first.number;
    final lastCoordinate = coordinates.last.number;
    if (firstCoordinate == null || lastCoordinate == null) return;
    int? labelLane;
bool _segmentIntersectsRect(Offset a, Offset b, Rect rect) {
  var lo = 0.0;
  var hi = 1.0;
  final delta = b - a;
  for (final (start, direction, min, max) in [
    (a.dx, delta.dx, rect.left, rect.right),
    (a.dy, delta.dy, rect.top, rect.bottom),
  ]) {
    if (direction.abs() < 1e-9) {
      if (start < min || start > max) return false;
      continue;
    }
    final first = (min - start) / direction;
    final last = (max - start) / direction;
    lo = math.max(lo, math.min(first, last));
    hi = math.min(hi, math.max(first, last));
    if (lo > hi) return false;
  }
  return true;
}

Rect _guideLabelRect({
  required Size size,
  required Offset guide,
  required String text,
  required TextStyle style,
  required TextScaler textScaler,
  required List<List<SceneMark?>> paths,
  required _Camera camera,
  required Offset? cursorStart,
  required Offset? cursorEnd,
  required bool avoidPlot,
  bool minTarget = false,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout(maxWidth: math.max(1.0, size.width - 8));
  final width = math.max(
    painter.width,
    minTarget ? math.min(44.0, size.width) : 0.0,
  );
  final height = math.max(
    painter.height,
    minTarget ? math.min(44.0, size.height) : 0.0,
  );
  painter.dispose();
  Rect bounded(Offset position) => Rect.fromLTWH(
    position.dx.clamp(0.0, math.max(0.0, size.width - width)),
    position.dy.clamp(0.0, math.max(0.0, size.height - height)),
    width,
    height,
  );

  if (!avoidPlot) {
    return bounded(
      Offset(
        (guide.dx + 8).clamp(4.0, math.max(4.0, size.width - 160)),
        (guide.dy + 8).clamp(4.0, math.max(4.0, size.height - 24)),
      ),
    );
  }
  final candidates = [
    guide + const Offset(8, 8),
    guide + Offset(8, -height - 8),
    guide + Offset(-width - 8, 8),
    guide + Offset(-width - 8, -height - 8),
  ].map(bounded);
  Rect? best;
  var bestScore = double.infinity;
  for (final candidate in candidates) {
    final clear = candidate.inflate(3);
    var score = (candidate.center - guide).distance;
    if (cursorStart != null &&
        cursorEnd != null &&
        _segmentIntersectsRect(cursorStart, cursorEnd, clear)) {
      score += size.longestSide * 10;
    }
    for (final path in paths) {
      Offset? previous;
      for (final mark in path) {
        final point = mark == null ? null : camera.point(mark);
        if (point != null &&
            previous != null &&
            _segmentIntersectsRect(previous, point, clear)) {
          score += size.longestSide;
        }
        previous = point;
      }
    }
    if (score < bestScore) {
      bestScore = score;
      best = candidate;
    }
  }
  return best!;
}

    var labelExtent = 0.0;
    for (final (index, scope) in shown.indexed) {
      if (scope.point) continue;
      final start = math.max(firstCoordinate, scope.start ?? firstCoordinate);
      final end = math.min(lastCoordinate, scope.end ?? lastCoordinate);
      if (end - start > labelExtent) {
        labelExtent = end - start;
        labelLane = index;
      }
    }
    for (final (lane, scope) in shown.indexed) {
      if (scope.wins.length != coordinates.length) continue;
      final factor = (lane + 1) / (shown.length + 1);
      Offset? position(int index) {
        final a = floor[index], b = guide[index];
        if (a == null || b == null) return null;
        final p = camera.point(a), q = camera.point(b);
        return p == null || q == null ? null : Offset.lerp(p, q, factor);
      }

      final path = Path(), winning = Path();
      Offset? last;
      for (var i = 0; i + 1 < coordinates.length; i++) {
        final a = coordinates[i].number, b = coordinates[i + 1].number;
        final p = position(i), q = position(i + 1);
        if (a == null || b == null || b <= a || p == null || q == null) {
          last = null;
          continue;
        }
        final lo = math.max(a, scope.start ?? a);
        final hi = math.min(b, scope.end ?? b);
        if (hi < lo || (hi == lo && !scope.point)) {
          last = null;
          continue;
        }
        final begin = Offset.lerp(p, q, (lo - a) / (b - a))!;
        final end = Offset.lerp(p, q, (hi - a) / (b - a))!;
        if (last == null || (last - begin).distance > .01) {
          path.moveTo(begin.dx, begin.dy);
        }
        path.lineTo(end.dx, end.dy);
        if (scope.wins[i] && scope.wins[i + 1]) {
          winning
            ..moveTo(begin.dx, begin.dy)
            ..lineTo(end.dx, end.dy);
        }
        last = end;
      }
      final dots = <double>[];
      for (final metric in path.computeMetrics()) {
        for (var distance = 0.0; distance <= metric.length; distance += 4) {
          final point = metric.getTangentForOffset(distance)?.position;
          if (point != null) dots.addAll([point.dx, point.dy]);
        }
      }
      if (dots.isNotEmpty) {
        canvas.drawRawPoints(
          PointMode.points,
          Float32List.fromList(dots),
          Paint()
            ..color = color.withValues(alpha: .65)
            ..strokeCap = StrokeCap.round
            ..strokeWidth = math.max(1, width),
        );
      }
      canvas.drawPath(
        winning,
        Paint()
          ..color = color
          ..strokeWidth = width * 1.4
          ..style = PaintingStyle.stroke,
      );
      final first = firstCoordinate;
      final start = scope.start == null ? first : math.max(first, scope.start!);
      final end = scope.end == null
          ? lastCoordinate
          : math.min(lastCoordinate, scope.end!);
      if (start > end) continue;
      Offset? at(double t) {
        final a = _pointAt(floor, coordinates, t, camera);
        final b = _pointAt(guide, coordinates, t, camera);
        return a == null || b == null ? null : Offset.lerp(a, b, factor);
      }

      final begin = at(start);
      if (begin != null) {
        if (scope.start != null && scope.start! >= first) {
          canvas.drawCircle(
            begin,
            2,
            Paint()
              ..color = color
              ..style = scope.startClosed
                  ? PaintingStyle.fill
                  : PaintingStyle.stroke
              ..strokeWidth = width,
          );
        }
        if (size.width >= 500) {
          final floorPoint = _pointAt(floor, coordinates, start, camera);
          final guidePoint = _pointAt(guide, coordinates, start, camera);
          final inward = floorPoint == null || guidePoint == null
              ? Offset.zero
              : guidePoint - floorPoint;
          final labelOffset = inward.distance > .001
              ? inward / inward.distance * 12
              : Offset.zero;
          _label(
            canvas,
            '${scope.line}',
            begin + labelOffset + const Offset(-5, 10),
            color,
            fontSize: 10,
          );
        }
      }
      if (size.width >= 500 && lane == labelLane && end > start) {
        final t = start + (end - start) * .3;
        final p = at(t);
        final q = at(math.min(end, t + (end - start) * .03));
        if (p != null && q != null && (q - p).distance > .001) {
          _pathLabel(canvas, scope.stream, p, q - p, color);
        }
      }
      if (!scope.point && scope.end != null && scope.end! <= lastCoordinate) {
        final endpoint = at(end);
        if (endpoint != null) {
          canvas.drawCircle(
            endpoint,
            2,
            Paint()
              ..color = color
              ..style = scope.endClosed
                  ? PaintingStyle.fill
                  : PaintingStyle.stroke
              ..strokeWidth = width,
          );
        }
      }
    }
  }

  void _label(
    Canvas canvas,
    String value,
    Offset position,
    Color color, {
    double fontSize = 12,
  }) {
    final label = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          fontFamily: palette.notationFont,
          fontSize: fontSize,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, position);
    label.dispose();
  }

  void _pathLabel(
    Canvas canvas,
    String value,
    Offset position,
    Offset tangent,
    Color color,
  ) {
    final label = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          fontFamily: palette.uiFont,
          fontStyle: FontStyle.italic,
          fontSize: 11,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(position.dx, position.dy);
    canvas.rotate(math.atan2(tangent.dy, tangent.dx));
    label.paint(canvas, Offset(-label.width / 2, -label.height - 2));
    canvas.restore();
    label.dispose();
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) {
    if (oldDelegate.staticLayer != staticLayer ||
        oldDelegate.camera != camera ||
        oldDelegate.palette != palette) {
      return true;
    }
    if (staticLayer) {
      return oldDelegate.paths != paths ||
          oldDelegate.gaps != gaps ||
          oldDelegate.hiddenGuide != hiddenGuide ||
          oldDelegate.coordinates != coordinates ||
          oldDelegate.guideReading != guideReading ||
          oldDelegate.scopes != scopes ||
          oldDelegate.guideIsGap != guideIsGap ||
          oldDelegate.focused != focused;
    }
    return oldDelegate.paths.length != paths.length ||
        oldDelegate.marks != marks ||
        oldDelegate.staleMarks != staleMarks ||
        oldDelegate.cursorStart != cursorStart ||
        oldDelegate.cursorEnd != cursorEnd;
  }
}
        final placedLabels = <Rect>[];
    if (scrubStart != null &&
        scrubCurrent != null &&
        paths.isNotEmpty &&
        paths.first.length == coordinates.length) {
      final lo = math.min(scrubStart!, scrubCurrent!);
      final hi = math.max(scrubStart!, scrubCurrent!);
      final path = Path();
      var connected = false;
      for (var i = 0; i + 1 < coordinates.length; i++) {
        final a = coordinates[i].number;
        final b = coordinates[i + 1].number;
        final first = paths.first[i];
        final second = paths.first[i + 1];
        if (a == null ||
            b == null ||
            b <= a ||
            first == null ||
            second == null) {
          connected = false;
          continue;
        }
        final start = math.max(a, lo), end = math.min(b, hi);
        if (start > end) {
          connected = false;
          continue;
        }
        final p = camera.point(first), q = camera.point(second);
        if (p == null || q == null) {
          connected = false;
          continue;
        }
        final from = Offset.lerp(p, q, (start - a) / (b - a))!;
        final to = Offset.lerp(p, q, (end - a) / (b - a))!;
        if (!connected) path.moveTo(from.dx, from.dy);
        path.lineTo(to.dx, to.dy);
        connected = true;
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.ink
          ..strokeWidth = palette.hairline * 2
          ..style = PaintingStyle.stroke,
      );
    }
