/// Playback at the study's natural rate: one unit of the axis per second of wall time.
library;

/// Where playback should be, from the time it has been playing, not from how many frames have
/// been read. A slow read never slows the axis: the next read is of the coordinate due now, and
/// the coordinates passed while waiting are skipped, never queued.
///
/// The rate is the study's declared [stepsPerUnit], so it is an explicitly selected value, never
/// inferred. Steps are whole; playback starts at [from] and ends exactly at [to].
final class Playback {
  Playback({
    required this.from,
    required this.to,
    required this.stepsPerUnit,
    Duration Function()? elapsed,
  }) : assert(stepsPerUnit > 0),
       _elapsed = elapsed ?? (Stopwatch()..start()).elapsedFn;

  final int from;
  final int to;

  /// Steps in one unit of the axis, which one second of playback crosses.
  final int stepsPerUnit;

  final Duration Function() _elapsed;
  int _last = -1;

  /// The step due now, between [from] and [to].
  int get step {
    final crossed =
        _elapsed().inMicroseconds *
        stepsPerUnit ~/
        Duration.microsecondsPerSecond;
    final direction = to < from ? -1 : 1;
    final due = from + direction * crossed;
    return direction > 0 ? (due < to ? due : to) : (due > to ? due : to);
  }

  /// The step to read next, or `null` while the step due is the one last read. Reading [to]
  /// ends playback.
  int? next() {
    final due = step;
    if (due == _last) return null;
    return _last = due;
  }

  /// Whether [to] has been read.
  bool get finished => _last == to;
}

extension on Stopwatch {
  Duration Function() get elapsedFn =>
      () => elapsed;
}
