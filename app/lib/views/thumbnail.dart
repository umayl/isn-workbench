/// A small drawing of one view's reading: the marks at the selected coordinate, over a faint
/// trace of the same view at the coordinates the caller proves.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../contracts/workbench.dart';

/// Reads [context] for a thumbnail. Give it an engine of its own: a study engine answers only its
/// latest read, so sharing the session's would supersede the session's frame.
typedef ThumbnailRead = Future<ReadFrame> Function(TrailContext context);

/// The marks of one view: at the selected coordinate, and along a trace.
typedef ThumbnailScene = ({List<SceneMark> now, List<SceneMark> trace});

/// Reads thumbnails one at a time, so no read supersedes another, and keeps each by view id and
/// context until the model or coordinate changes.
final class ThumbnailReader {
  ThumbnailReader(this._read);

  final ThumbnailRead _read;
  final _cache = <String, Future<ThumbnailScene?>>{};
  Future<void> _queue = Future.value();

  /// The scene of [view] over [displayed]'s model at its coordinate and at [trace]; `null` when
  /// the view draws nothing readable there.
  Future<ThumbnailScene?> scene(
    TrailContext displayed,
    ViewState view, {
    List<AxisCoordinate> trace = const [],
  }) {
    final key = [
      displayed.model.study,
      displayed.model.id,
      displayed.coordinate.key,
      view.id,
      view.source,
      for (final at in trace) at.key,
    ].join('\u0000');
    return _cache[key] ??= _serial(() async {
      Future<List<SceneMark>> at(AxisCoordinate coordinate) async {
        final frame = await _read((
          model: displayed.model,
          view: view,
          coordinate: coordinate,
        ));
        return frame.marks;
      }

      try {
        final now = await at(displayed.coordinate);
        return (
          now: now,
          trace: [for (final coordinate in trace) ...await at(coordinate)],
        );
      } on Object {
        return null;
      }
    });
  }

  Future<T> _serial<T>(Future<T> Function() task) {
    final result = _queue.then((_) => task());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}

/// A view's thumbnail, drawn from [scene] once it has been read.
class ViewThumbnail extends StatelessWidget {
  const ViewThumbnail({
    super.key,
    required this.scene,
    this.size = const Size(96, 60),
  });

  final Future<ThumbnailScene?> scene;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.fromSize(
      size: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: colors.outlineVariant, width: 1),
          borderRadius: BorderRadius.circular(3),
        ),
        child: FutureBuilder<ThumbnailScene?>(
          future: scene,
          builder: (context, snapshot) => switch (snapshot) {
            AsyncSnapshot(
              connectionState: ConnectionState.done,
              data: final ThumbnailScene scene,
            ) =>
              CustomPaint(
                painter: ThumbnailPainter(
                  scene,
                  ink: colors.onSurface,
                  accent: colors.primary,
                ),
              ),
            AsyncSnapshot(connectionState: ConnectionState.done) => Center(
              child: Text(
                'Not drawn',
                style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant),
              ),
            ),
            _ => const SizedBox.expand(),
          },
        ),
      ),
    );
  }
}

/// Draws a [ThumbnailScene] at one scale on both axes. A position a mark leaves absent is drawn
/// at the centre of that axis, as VISN asks, never at an invented value.
class ThumbnailPainter extends CustomPainter {
  ThumbnailPainter(this.scene, {required this.ink, required this.accent});

  final ThumbnailScene scene;
  final Color ink;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final marks = [...scene.trace, ...scene.now].where((mark) => mark.drawn);
    final xs = <double>[];
    final ys = <double>[];
    for (final mark in marks) {
      for (final (axis, into) in [
        ('x', xs),
        ('x2', xs),
        ('y', ys),
        ('y2', ys),
      ]) {
        if (mark.positions[axis] case final value? when value.isFinite) {
          into.add(value);
        }
      }
    }
    if (xs.isEmpty && ys.isEmpty) return;
    (double, double) span(List<double> values) => values.isEmpty
        ? (0, 0)
        : (
            values.reduce((a, b) => a < b ? a : b),
            values.reduce((a, b) => a > b ? a : b),
          );
    final (x0, x1) = span(xs);
    final (y0, y1) = span(ys);
    const inset = 8.0;
    final width = x1 - x0;
    final height = y1 - y0;
    final scale = [
      if (width > 0) (size.width - 2 * inset) / width,
      if (height > 0) (size.height - 2 * inset) / height,
    ].fold<double?>(null, (a, b) => a == null || b < a ? b : a);
    final cx = (x0 + x1) / 2;
    final cy = (y0 + y1) / 2;
    Offset place(double? x, double? y) => Offset(
      size.width / 2 + (x == null || scale == null ? 0 : (x - cx) * scale),
      size.height / 2 - (y == null || scale == null ? 0 : (y - cy) * scale),
    );

    void draw(SceneMark mark, Paint paint, double radius) {
      final at = place(mark.positions['x'], mark.positions['y']);
      switch (mark.kind) {
        case MarkKind.line:
          canvas.drawLine(
            at,
            place(mark.positions['x2'], mark.positions['y2']),
            paint..strokeWidth = 1,
          );
        case MarkKind.text:
          final text = TextPainter(
            text: TextSpan(
              text: mark.text ?? '',
              style: TextStyle(fontSize: 8, color: paint.color),
            ),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: size.width);
          text.paint(canvas, at);
        case MarkKind.dot || null:
          canvas.drawCircle(at, radius, paint);
      }
    }

    final faint = Paint()..color = ink.withValues(alpha: 0.28);
    for (final mark in scene.trace.where((mark) => mark.drawn)) {
      draw(mark, faint, 1.2);
    }
    for (final mark in scene.now.where((mark) => mark.drawn)) {
      draw(mark, Paint()..color = accent, 3);
    }
  }

  @override
  bool shouldRepaint(ThumbnailPainter old) =>
      old.scene != scene || old.ink != ink || old.accent != accent;
}
