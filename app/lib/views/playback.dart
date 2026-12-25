/// Playback of the active view: play, pause, rate and scrub, all moving one coordinate.
///
/// Playback moves the selected coordinate along a proven extent at an explicitly chosen rate and
/// sends it as [ScrubTo], the same action the scrubber sends, so every view drawing the study
/// follows it and switching views keeps it. The coordinate advances in hundredths of the axis's
/// unit, written as exact decimals; the extent's own ends are sent with their exact keys.
library;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../contracts/workbench.dart';
import '../preferences/keymap.dart';
import '../preferences/keymap_flutter.dart';
import '../preferences/preferences_scope.dart';

/// The rates a user can pick, in axis units per second. There is no default: the caller passes
/// the one the user selected.
const playbackRates = <double>[0.25, 0.5, 1, 2, 4];

/// The coordinate `hundredths / 100`, as an exact decimal key.
AxisCoordinate hundredths(int hundredths) {
  final sign = hundredths < 0 ? '-' : '';
  final magnitude = hundredths.abs();
  final whole = magnitude ~/ 100;
  final part = magnitude % 100;
  final key = part == 0
      ? '$sign$whole'
      : '$sign$whole.${part.toString().padLeft(2, '0').replaceFirst(RegExp(r'0$'), '')}';
  return (key: key, display: key, number: hundredths / 100);
}

/// Moves a coordinate along [extent] while playing, sending each new one to [onScrub].
final class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required TickerProvider vsync,
    required this.extent,
    required AxisCoordinate at,
    required double rate,
    required this.onScrub,
  }) : assert(playbackRates.contains(rate)),
       _rate = rate {
    _at = at;
    _ticker = vsync.createTicker(_tick);
  }

  /// The proven extent playback runs over. Playback is unavailable when an end has no number.
  final AxisExtent extent;
  final void Function(ScrubTo action) onScrub;
  late final Ticker _ticker;
  late AxisCoordinate _at;
  double _rate;
  Duration _last = Duration.zero;
  double _position = 0;

  /// The coordinate playback last sent or was synced to.
  AxisCoordinate get at => _at;
  double get rate => _rate;
  bool get playing => _ticker.isActive;

  double? get _start => extent.start.number;
  double? get _end => extent.end.number;

  /// Whether the extent's ends are numbers playback can move between.
  bool get available =>
      _start != null && _end != null && _start!.isFinite && _end! > _start!;

  bool get atEnd => _at.key == extent.end.key || (_at.number ?? 0) >= _end!;

  /// Starts playing from [at], or from the start when already at the end.
  void play() {
    if (!available || playing) return;
    if (atEnd) _send(extent.start, ScrubPhase.start);
    _position = _at.number ?? _start!;
    _last = Duration.zero;
    _ticker.start();
    notifyListeners();
  }

  /// Stops, announcing the coordinate reached.
  void pause() {
    if (!playing) return;
    _ticker.stop();
    _send(_at, ScrubPhase.end);
    notifyListeners();
  }

  /// Stops without announcing, because the user has taken the coordinate.
  void hold() {
    if (!playing) return;
    _ticker.stop();
    notifyListeners();
  }

  void toggle() => playing ? pause() : play();

  set rate(double rate) {
    assert(playbackRates.contains(rate));
    _rate = rate;
    notifyListeners();
  }

  /// Follows a coordinate the user selected elsewhere, such as the scrubber, without sending it
  /// back. Playing continues from it.
  void sync(AxisCoordinate coordinate) {
    if (coordinate.key == _at.key) return;
    _at = coordinate;
    _position = coordinate.number ?? _position;
    notifyListeners();
  }

  /// Reduced motion's discrete step: [width] axis units forward, ending at the extent's end.
  void step(double width) {
    if (!available) return;
    _advance(((_at.number ?? _start!) + width), ScrubPhase.keyboard);
  }

  void _tick(Duration elapsed) {
    final seconds = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    _position += seconds * _rate;
    _advance(_position, ScrubPhase.move);
    if (atEnd) {
      _ticker.stop();
      _send(_at, ScrubPhase.end);
      notifyListeners();
    }
  }

  void _advance(double to, ScrubPhase phase) {
    if (to >= _end!) {
      if (_at.key != extent.end.key) _send(extent.end, phase);
      return;
    }
    final next = hundredths((to * 100).floor());
    if (next.key != _at.key) _send(next, phase);
  }

  void _send(AxisCoordinate coordinate, ScrubPhase phase) {
    _at = coordinate;
    onScrub(ScrubTo(coordinate, phase));
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// Play/pause, rate and a scrubber for [controller]. With [reduceMotion], the play button is a
/// discrete **Step coordinate** by [stepWidth].
class PlaybackBar extends StatelessWidget {
  const PlaybackBar({
    super.key,
    required this.controller,
    required this.reduceMotion,
    required this.stepWidth,
  });

  final PlaybackController controller;
  final bool reduceMotion;
  final double stepWidth;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final extent = controller.extent;
      final available = controller.available;
      final start = extent.start.number ?? 0;
      final end = extent.end.number ?? 1;
      final units = extent.units == null ? '' : ' ${extent.units}';
      return PlaybackShortcuts(
        controller: controller,
        scope: CommandScope.scrubber,
        reduceMotion: reduceMotion,
        stepWidth: stepWidth,
        child: Row(
          children: [
            TextButton(
              onPressed: !available
                  ? null
                  : reduceMotion
                  ? (controller.atEnd ? null : () => controller.step(stepWidth))
                  : controller.toggle,
              child: Text(
                reduceMotion
                    ? 'Step coordinate'
                    : controller.playing
                    ? 'Pause'
                    : 'Play',
              ),
            ),
            if (!reduceMotion)
              DropdownButton<double>(
                value: controller.rate,
                underline: const SizedBox.shrink(),
                items: [
                  for (final rate in playbackRates)
                    DropdownMenuItem(
                      value: rate,
                      child: Text(
                        '${hundredths((rate * 100).round()).key}$units/s',
                      ),
                    ),
                ],
                onChanged: (rate) {
                  if (rate != null) controller.rate = rate;
                },
              ),
            Expanded(
              child: Semantics(
                label: 'Coordinate',
                value: controller.at.display,
                child: Slider(
                  min: start,
                  max: end,
                  value: (controller.at.number ?? start).clamp(start, end),
                  onChangeStart: available
                      ? (value) => _scrub(value, ScrubPhase.start)
                      : null,
                  onChanged: available
                      ? (value) => _scrub(value, ScrubPhase.move)
                      : null,
                  onChangeEnd: available
                      ? (value) => _scrub(value, ScrubPhase.end)
                      : null,
                ),
              ),
            ),
            Text(controller.at.display),
          ],
        ),
      );
    },
  );

  void _scrub(double value, ScrubPhase phase) {
    final extent = controller.extent;
    final coordinate = value >= extent.end.number!
        ? extent.end
        : value <= extent.start.number!
        ? extent.start
        : hundredths((value * 100).round());
    controller.hold();
    controller.sync(coordinate);
    controller.onScrub(ScrubTo(coordinate, phase));
  }
}

/// The play command: play or pause, or step with reduced motion. [PlaybackShortcuts] handles it
/// for its subtree; the canvas navigator invokes it for a tap of Space.
class PlayIntent extends Intent {
  const PlayIntent();
}

/// The keymap's play command for [scope] (Space by default) while focus is inside [child]: play
/// or pause, or with [reduceMotion] a step of [stepWidth]. Wrap the canvas with
/// [CommandScope.canvas]; [PlaybackBar] wraps itself with [CommandScope.scrubber]. A focused text
/// field keeps the key, so typing a space in the editor never plays.
class PlaybackShortcuts extends StatelessWidget {
  const PlaybackShortcuts({
    super.key,
    required this.controller,
    required this.scope,
    required this.reduceMotion,
    required this.stepWidth,
    required this.child,
    this.keymap,
  });

  final PlaybackController controller;
  final CommandScope scope;
  final bool reduceMotion;
  final double stepWidth;
  final Widget child;

  /// The bindings to use; by default the preferences' keymap, or the catalogue's defaults.
  final Keymap? keymap;

  static const commands = {
    CommandScope.canvas: 'canvas.play',
    CommandScope.scrubber: 'scrubber.play',
  };

  @override
  Widget build(BuildContext context) {
    final bindings =
        keymap ??
        PreferencesScope.maybeOf(context)?.keymap ??
        Keymap(desktopPlatform);
    return Shortcuts(
      shortcuts: shortcutsFor(bindings, {
        commands[scope]!: const PlayIntent(),
      }, scope: scope),
      child: Actions(actions: {PlayIntent: _PlayAction(this)}, child: child),
    );
  }
}

class _PlayAction extends Action<PlayIntent> {
  _PlayAction(this.shortcuts);

  final PlaybackShortcuts shortcuts;

  @override
  bool isEnabled(PlayIntent intent) {
    final focused = FocusManager.instance.primaryFocus?.context;
    final typing =
        focused != null &&
        (focused.widget is EditableText ||
            focused.findAncestorWidgetOfExactType<EditableText>() != null);
    return shortcuts.controller.available && !typing;
  }

  @override
  Object? invoke(PlayIntent intent) {
    final controller = shortcuts.controller;
    if (shortcuts.reduceMotion) {
      if (!controller.atEnd) controller.step(shortcuts.stepWidth);
    } else {
      controller.toggle();
    }
    return null;
  }
}
