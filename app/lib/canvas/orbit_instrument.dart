import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../contracts/workbench.dart';
import '../orbit_theme.dart';

class OrbitInstrument extends StatefulWidget {
  const OrbitInstrument({
    super.key,
    required this.palette,
    required this.frame,
    required this.paths,
    required this.gaps,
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
          final note = switch (reading?.kind) {
            ReadingKind.value => reading!.display,
            ReadingKind.gap => 'No value',
            ReadingKind.empty => '∅',
            ReadingKind.unfinished => 'Unfinished',
            ReadingKind.depends => 'Depends on an input',
            ReadingKind.error => 'Reading unavailable',
            null => null,
          };
          final noteLeft = selected == null
              ? 12.0
              : (selected.dx + 16).clamp(
                  12.0,
                  math.max(12.0, size.width - 114),
                );
          final noteTop = selected == null
              ? 36.0
              : (selected.dy - 42).clamp(
                  30.0,
                  math.max(30.0, size.height - 42),
                );
          return Semantics(
            container: true,
            label: 'VISN canvas',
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
                    child: CustomPaint(
                      painter: _OrbitPainter(
                        palette: widget.palette,
                        camera: camera,
                        paths: paths,
                        gaps: widget.gaps,
                        marks: marks,
                        staleMarks: widget.staleMarks,
                        focused: _focus.hasPrimaryFocus,
                      ),
                    ),
                  ),
                  if (note != null && size.height > 110)
                    Positioned(
                      left: noteLeft.toDouble(),
                      top: noteTop.toDouble(),
                      child: TextButton(
                        onPressed: widget.onInspect,
                        style: TextButton.styleFrom(
                          foregroundColor: widget.palette.ink,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: Text.rich(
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
    required this.marks,
    required this.staleMarks,
    required this.focused,
  });

  final OrbitTheme palette;
  final _Camera camera;
  final List<List<SceneMark?>> paths;
  final Set<int> gaps;
  final List<SceneMark> marks;
  final Set<String> staleMarks;
  final bool focused;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final grid = Paint()..color = palette.grid;
    for (var x = 10.0; x < size.width; x += 24) {
      for (var y = 10.0; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), palette.gridRadius, grid);
      }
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
      for (final mark in path) {
        final point = mark == null ? null : camera.point(mark);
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
      if (floor.length > 1) {
        for (var i = 0; i <= 3; i++) {
          final mark = floor[(floor.length - 1) * i ~/ 3];
          final point = mark == null ? null : camera.point(mark);
          if (point == null) continue;
          final tick = Paint()
            ..color = palette.secondary
            ..strokeWidth = palette.hairline;
          canvas.drawLine(
            point - const Offset(0, 4),
            point + const Offset(0, 4),
            tick,
          );
          _label(canvas, '$iₜ', point + const Offset(-7, 9), palette.secondary);
        }
      }
      final gap = <Offset>[];
      for (final i in gaps) {
        final guide = floor[i];
        final point = guide == null ? null : camera.point(guide);
        if (point != null) gap.add(point + const Offset(0, 13));
      }
      if (gap.length > 2) {
        final hatch = Paint()
          ..color = palette.issue.withValues(alpha: 0.75)
          ..strokeWidth = palette.hairline;
        for (final point in gap) {
          canvas.drawLine(
            point - const Offset(2, -4),
            point + const Offset(2, -4),
            hatch,
          );
        }
        _label(
          canvas,
          'seen · no value',
          gap[gap.length ~/ 2] + const Offset(2, 9),
          palette.issue,
        );
      }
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
    canvas.restore();
  }

  void _label(Canvas canvas, String value, Offset position, Color color) {
    final label = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          fontFamily: palette.notationFont,
          fontSize: 12,
          color: color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    label.paint(canvas, position);
    label.dispose();
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) =>
      oldDelegate.camera != camera ||
      oldDelegate.palette != palette ||
      oldDelegate.paths != paths ||
      oldDelegate.gaps != gaps ||
      oldDelegate.marks != marks ||
      oldDelegate.staleMarks != staleMarks ||
      oldDelegate.focused != focused;
}
