import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show PointMode;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../contracts/workbench.dart';
import '../orbit_theme.dart';
import '../preferences/keymap.dart';
import '../preferences/keymap_flutter.dart';
import '../preferences/preferences_scope.dart';
import '../preferences/settings_schema.dart';
import '../views/canvas_navigation.dart';
import 'gap_slip.dart';
import 'orbit_reading_button.dart';
import 'scope_arc.dart';

enum CoordinateAdjustment { decrease, increase, pageDown, pageUp, first, last }

class OrbitInstrument extends StatefulWidget {
  const OrbitInstrument({
    super.key,
    required this.palette,
    required this.frame,
    required this.paths,
    this.floorExtensions = const [],
    required this.gaps,
    this.hiddenGuide = const {},
    required this.traceCoordinates,
    required this.guideReading,
    this.scopes = const [],
    required this.staleMarks,
    required this.onInspect,
    this.onReadAcrossEdits,
    this.readingFocusNode,
    required this.onViews,
    required this.onPlayback,
    required this.onScrub,
    this.onInspectGuide,
    this.onOpenSource,
    this.onAdjust,
    this.coordinateLabel,
    this.increasedCoordinateLabel,
    this.decreasedCoordinateLabel,
    this.focusNode,
    this.showReading = true,
  });

  final OrbitTheme palette;
  final ReadFrame? frame;
  final List<List<SceneMark?>> paths;
  final List<List<SceneMark?>> floorExtensions;
  final Set<int> gaps;
  final Set<int> hiddenGuide;
  final List<AxisCoordinate> traceCoordinates;
  final String? guideReading;
  final List<ScopeArc> scopes;
  final Set<String> staleMarks;
  final VoidCallback onInspect;
  final void Function(String stream, ReadFrame frame)? onReadAcrossEdits;
  final FocusNode? readingFocusNode;
  final void Function(BuildContext, Offset?) onViews;
  final VoidCallback onPlayback;
  final void Function(double, ScrubPhase)? onScrub;
  final ValueChanged<String>? onInspectGuide;
  final VoidCallback? onOpenSource;
  final ValueChanged<CoordinateAdjustment>? onAdjust;
  final String? coordinateLabel;
  final String? increasedCoordinateLabel;
  final String? decreasedCoordinateLabel;
  final FocusNode? focusNode;
  final bool showReading;

  @override
  State<OrbitInstrument> createState() => _OrbitInstrumentState();
}

class _OrbitInstrumentState extends State<OrbitInstrument>
    with SingleTickerProviderStateMixin {
  late FocusNode _focus;
  late bool _ownsFocus;
  final _gapButtonFocus = FocusNode(debugLabel: 'Inspect gap');
  final _gapFocus = FocusNode(debugLabel: 'Gap details');
  double _zoom = 1;
  Offset _zoomOffset = Offset.zero;
  bool _gapOpen = false;
  double? _scrubStart;
  double? _scrubCurrent;
  double? _scrubPointerStart;
  bool _scrubActive = false;
  late final AnimationController _scrubFade;

  @override
  void initState() {
    super.initState();
    _ownsFocus = widget.focusNode == null;
    _focus = widget.focusNode ?? FocusNode(debugLabel: 'Canvas');
    _scrubFade =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 280),
        )..addStatusListener((status) {
          if (status == AnimationStatus.dismissed && !_scrubActive && mounted) {
            setState(() {
              _scrubStart = null;
              _scrubCurrent = null;
            });
          }
        });
  }

  @override
  void dispose() {
    if (_ownsFocus) _focus.dispose();
    _scrubFade.dispose();
    _gapButtonFocus.dispose();
    _gapFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(OrbitInstrument oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      if (_ownsFocus) _focus.dispose();
      _ownsFocus = widget.focusNode == null;
      _focus = widget.focusNode ?? FocusNode(debugLabel: 'Canvas');
    }
    if (oldWidget.frame?.request.context.view.id !=
        widget.frame?.request.context.view.id) {
      _zoom = 1;
      _zoomOffset = Offset.zero;
      _gapOpen = false;
    }
    if (widget.frame?.readings[widget.guideReading]?.kind != ReadingKind.gap ||
        oldWidget.frame?.request.context.model.id !=
            widget.frame?.request.context.model.id ||
        oldWidget.guideReading != widget.guideReading) {
      _gapOpen = false;
    }
  }

  void _zoomBy(double factor, {Offset? focal, Offset? cameraCenter}) {
    final next = (_zoom * factor).clamp(1.0, 8.0);
    if (next == _zoom) return;
    setState(() {
      if (focal != null && cameraCenter != null) {
        _zoomOffset += (cameraCenter - focal) * (next / _zoom - 1);
      }
      _zoom = next;
    });
  }

  void _fit() => setState(() {
    _zoom = 1;
    _zoomOffset = Offset.zero;
  });

  void _openGap() {
    if (!_gapOpen) widget.onInspectGuide?.call(widget.guideReading!);
    setState(() => _gapOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _gapOpen) _gapFocus.requestFocus();
    });
  }

  void _closeGap({bool restoreFocus = true}) {
    setState(() => _gapOpen = false);
    if (restoreFocus) _gapButtonFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final preferences = PreferencesScope.maybeOf(context);
    final keymap = preferences?.keymap ?? Keymap(currentKeymapPlatform());
    final zoomStep = preferences?.value(Settings.zoomStep) ?? 1.25;
    final zoomToPointer = preferences?.value(Settings.zoomToPointer) ?? true;
    return Shortcuts(
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.digit0): const ZoomFitIntent(),
        const SingleActivator(LogicalKeyboardKey.numpad0):
            const ZoomFitIntent(),
        ...shortcutsFor(keymap, const {
          'canvas.zoomIn': ZoomInIntent(),
          'canvas.zoomOut': ZoomOutIntent(),
        }, scope: CommandScope.canvas),
        if (keymap.bindings('canvas.zoomIn').any((chord) => chord.id == 'Plus'))
          const SingleActivator(LogicalKeyboardKey.numpadAdd):
              const ZoomInIntent(),
        if (keymap
            .bindings('canvas.zoomOut')
            .any((chord) => chord.id == 'Minus'))
          const SingleActivator(LogicalKeyboardKey.numpadSubtract):
              const ZoomOutIntent(),
      },
      child: Actions(
        actions: {
          ZoomInIntent: CallbackAction<ZoomInIntent>(
            onInvoke: (_) => _zoomBy(zoomStep),
          ),
          ZoomOutIntent: CallbackAction<ZoomOutIntent>(
            onInvoke: (_) => _zoomBy(1 / zoomStep),
          ),
          ZoomFitIntent: CallbackAction<ZoomFitIntent>(onInvoke: (_) => _fit()),
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
                widget.onViews(context, null),
            const SingleActivator(LogicalKeyboardKey.f10, shift: true): () =>
                widget.onViews(context, null),
            if (_gapOpen)
              const SingleActivator(LogicalKeyboardKey.escape): _closeGap,
            if (widget.onAdjust != null) ...{
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                  widget.onAdjust!(CoordinateAdjustment.decrease),
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  widget.onAdjust!(CoordinateAdjustment.decrease),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  widget.onAdjust!(CoordinateAdjustment.increase),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  widget.onAdjust!(CoordinateAdjustment.increase),
              const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                  widget.onAdjust!(CoordinateAdjustment.pageDown),
              const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                  widget.onAdjust!(CoordinateAdjustment.pageUp),
              const SingleActivator(LogicalKeyboardKey.home): () =>
                  widget.onAdjust!(CoordinateAdjustment.first),
              const SingleActivator(LogicalKeyboardKey.end): () =>
                  widget.onAdjust!(CoordinateAdjustment.last),
            },
          },
          child: Focus(
            focusNode: _focus,
            onKeyEvent: (_, event) {
              if (!_focus.hasPrimaryFocus || event is! KeyDownEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.enter) {
                widget.onInspect();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.space) {
                widget.onPlayback();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            onFocusChange: (_) => setState(() {}),
            child: LayoutBuilder(
              builder: (context, box) {
                final size = box.biggest;
                final frame = widget.frame;
                final paths = widget.paths;
                final lanes = frame?.request.context.view.id == 'lanes';
                final desktopOrbit =
                    size.width >= 900 &&
                    size.height >= 600 &&
                    frame?.request.context.view.id == 'orbit';
                final marks = frame?.marks ?? const <SceneMark>[];
                final camera = _Camera.fit(
                  size,
                  paths.expand((path) => path),
                  marks,
                  zoom: _zoom,
                  offset: _zoomOffset,
                  proportional: !lanes,
                  desktopOrbit: desktopOrbit,
                );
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
                final gapSlipTop = guide == null
                    ? 0.0
                    : (guide.dy + (desktopOrbit ? 100 : 42))
                          .clamp(8.0, math.max(8.0, size.height - 160))
                          .toDouble();
                Offset? cursorEnd;
                Offset? cursorStart;
                if (selected != null && floor != null && guide != null) {
                  final direction = floor - guide;
                  if (direction.distance > 0.001) {
                    final unit = direction / direction.distance;
                    cursorStart = guide - unit * 14;
                    var length = math.max(
                      desktopOrbit ? 200.0 : 100.0,
                      (selected - floor).distance + 24,
                    );
                    if (desktopOrbit) {
                      double edgeDistance(
                        double origin,
                        double delta,
                        double extent,
                      ) {
                        if (delta > .001) return (extent - 8 - origin) / delta;
                        if (delta < -.001) return (8 - origin) / delta;
                        return double.infinity;
                      }

                      length = math.max(
                        0,
                        math.min(
                          length,
                          math.min(
                            edgeDistance(floor.dx, unit.dx, size.width),
                            edgeDistance(floor.dy, unit.dy, size.height),
                          ),
                        ),
                      );
                    }
                    cursorEnd = floor + unit * length;
                  }
                }
                final labelAnchor = cursorEnd ?? selected;
                final maxNoteLeft = math.max(12.0, size.width - 180);
                final noteLeft = labelAnchor == null
                    ? 12.0
                    : (desktopOrbit && labelAnchor.dx + 8 > maxNoteLeft
                              ? labelAnchor.dx - 248
                              : labelAnchor.dx + 8)
                          .clamp(12.0, maxNoteLeft);
                final noteTop = labelAnchor == null
                    ? 36.0
                    : (labelAnchor.dy - 22).clamp(
                        4.0,
                        math.max(4.0, size.height - 80),
                      );
                double? coordinateAtPoint(Offset point, {required bool near}) =>
                    _coordinateAtPoint(
                      paths.firstOrNull,
                      widget.traceCoordinates,
                      camera,
                      point,
                      maxDistance: near ? 28 : double.infinity,
                    );
                void startScrub(Offset point, {required bool drag}) {
                  if (widget.onScrub == null) return;
                  final value = coordinateAtPoint(point, near: !drag);
                  final start = frame?.request.context.coordinate.number;
                  if (value == null || start == null || !start.isFinite) return;
                  _focus.requestFocus();
                  _scrubFade.stop();
                  _scrubFade.value = 1;
                  setState(() {
                    _scrubActive = true;
                    _scrubStart = start;
                    _scrubCurrent = drag ? start : value;
                    _scrubPointerStart = drag ? value : null;
                  });
                  widget.onScrub!(_scrubCurrent!, ScrubPhase.start);
                }

                void moveScrub(Offset point) {
                  if (!_scrubActive ||
                      _scrubStart == null ||
                      _scrubPointerStart == null ||
                      widget.onScrub == null) {
                    return;
                  }
                  final value = coordinateAtPoint(point, near: false);
                  if (value == null) return;
                  final values = widget.traceCoordinates
                      .map((coordinate) => coordinate.number)
                      .whereType<double>()
                      .where((number) => number.isFinite);
                  if (values.isEmpty) return;
                  final low = values.reduce(math.min);
                  final high = values.reduce(math.max);
                  final next = (_scrubStart! + value - _scrubPointerStart!)
                      .clamp(low, high);
                  setState(() => _scrubCurrent = next);
                  widget.onScrub!(next, ScrubPhase.move);
                }

                void finishScrub({bool cancel = false}) {
                  final value = cancel ? _scrubStart : _scrubCurrent;
                  if (!_scrubActive ||
                      value == null ||
                      widget.onScrub == null) {
                    return;
                  }
                  widget.onScrub!(value, ScrubPhase.end);
                  setState(() {
                    _scrubActive = false;
                    _scrubPointerStart = null;
                  });
                  if (cancel ||
                      MediaQuery.disableAnimationsOf(context) ||
                      preferences?.current.reduceMotion == true) {
                    _scrubFade.value = 0;
                  } else {
                    _scrubFade.reverse();
                  }
                }

                return Semantics(
                  container: true,
                  value: 'Zoom ${(_zoom * 100).round()} percent',
                  hint: 'Mouse wheel to zoom; use canvas zoom actions or keyboard shortcuts to zoom and fit.',
                  customSemanticsActions: {
                    const CustomSemanticsAction(label: 'Zoom in'): () =>
                        _zoomBy(zoomStep),
                    const CustomSemanticsAction(label: 'Zoom out'): () =>
                        _zoomBy(1 / zoomStep),
                    const CustomSemanticsAction(label: 'Fit canvas'): _fit,
                  },
                  label: [
                    'VISN canvas',
                    if (widget.gaps.isNotEmpty && widget.guideReading != null)
                      '${widget.guideReading} has sampled gaps',
                    if (desktopOrbit && widget.floorExtensions.isNotEmpty) 'Floor continued from sampled view outside playback range',
                    if (widget.scopes.isNotEmpty)
                      '${widget.scopes.length} supported authored scopes, lines '
                          '${widget.scopes.map((scope) => scope.line).join(', ')}; '
                          'winning portions are sampled',
                    if (widget.scopes.length > 8) 'first 8 scopes drawn',
                  ].join(', '),
                  child: Listener(
                    onPointerCancel: (_) => finishScrub(cancel: true),
                    onPointerSignal: (event) {
                      if (event is! PointerScrollEvent ||
                          event.kind != PointerDeviceKind.mouse ||
                          !event.scrollDelta.dy.isFinite ||
                          event.scrollDelta.dy == 0 ||
                          event.scrollDelta.dy.abs() <
                              event.scrollDelta.dx.abs() ||
                          HardwareKeyboard.instance.isControlPressed ||
                          HardwareKeyboard.instance.isMetaPressed ||
                          HardwareKeyboard.instance.isAltPressed ||
                          HardwareKeyboard.instance.isShiftPressed ||
                          _scrubActive) {
                        return;
                      }
                      final scrollable = Scrollable.maybeOf(context);
                      if (scrollable != null &&
                          scrollable.position.hasContentDimensions &&
                          scrollable.position.maxScrollExtent >
                              scrollable.position.minScrollExtent) {
                        return;
                      }
                      GestureBinding.instance.pointerSignalResolver.register(
                        event,
                        (_) {
                          _zoomBy(
                            math.exp(-event.scrollDelta.dy / 240),
                            focal: zoomToPointer ? event.localPosition : null,
                            cameraCenter: camera.center,
                          );
                        },
                      );
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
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
                        startScrub(event.localPosition, drag: false);
                        finishScrub();
                      },
                      onPanStart: widget.onScrub == null
                          ? null
                          : (event) =>
                                startScrub(event.localPosition, drag: true),
                      onPanUpdate: widget.onScrub == null
                          ? null
                          : (event) => moveScrub(event.localPosition),
                      onPanEnd: widget.onScrub == null
                          ? null
                          : (_) => finishScrub(),
                      onPanCancel: widget.onScrub == null
                          ? null
                          : () => finishScrub(cancel: true),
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
                                  floorExtensions: desktopOrbit
                                      ? widget.floorExtensions
                                      : const [],
                                  gaps: widget.gaps,
                                  hiddenGuide: widget.hiddenGuide,
                                  marks: marks,
                                  staleMarks: widget.staleMarks,
                                  focused: _focus.hasPrimaryFocus,
                                  coordinates: widget.traceCoordinates,
                                  guideReading: widget.guideReading,
                                  scopes: widget.scopes,
                                  guideIsGap:
                                      frame
                                          ?.readings[widget.guideReading]
                                          ?.kind ==
                                      ReadingKind.gap,
                                  cursorStart: cursorStart,
                                  cursorEnd: cursorEnd,
                                  scrubStart: _scrubStart,
                                  scrubCurrent: _scrubCurrent,
                                  scrubOpacity: _scrubFade,
                                  compact: !widget.showReading,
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
                                  floorExtensions: desktopOrbit
                                      ? widget.floorExtensions
                                      : const [],
                                  gaps: widget.gaps,
                                  hiddenGuide: widget.hiddenGuide,
                                  marks: marks,
                                  staleMarks: widget.staleMarks,
                                  focused: _focus.hasPrimaryFocus,
                                  coordinates: widget.traceCoordinates,
                                  guideReading: widget.guideReading,
                                  scopes: widget.scopes,
                                  guideIsGap:
                                      frame
                                          ?.readings[widget.guideReading]
                                          ?.kind ==
                                      ReadingKind.gap,
                                  cursorStart: cursorStart,
                                  cursorEnd: cursorEnd,
                                  scrubStart: _scrubStart,
                                  scrubCurrent: _scrubCurrent,
                                  scrubOpacity: _scrubFade,
                                  compact: !widget.showReading,
                                  staticLayer: false,
                                ),
                              ),
                            ),
                          ),
                          if (widget.showReading &&
                              frame?.readings.isNotEmpty == true)
                            Positioned(
                              left: noteLeft.toDouble(),
                              top: noteTop.toDouble(),
                              width: math.min(
                                240,
                                math.max(0, size.width - noteLeft),
                              ),
                              child: OrbitReadingButton(
                                palette: widget.palette,
                                frame: frame,
                                onInspect: widget.onInspect,
                                onReadAcrossEdits: widget.onReadAcrossEdits,
                                focusNode: widget.readingFocusNode,
                                desktop: desktopOrbit,
                              ),
                            ),
                          if (widget.onAdjust != null)
                            Positioned.fill(
                              child: Semantics(
                                container: true,
                                label: 'Scrub t, in seconds',
                                value: widget.coordinateLabel,
                                increasedValue: widget.increasedCoordinateLabel,
                                decreasedValue: widget.decreasedCoordinateLabel,
                                slider: true,
                                onIncrease: () => widget.onAdjust!(
                                  CoordinateAdjustment.increase,
                                ),
                                onDecrease: () => widget.onAdjust!(
                                  CoordinateAdjustment.decrease,
                                ),
                                child: const IgnorePointer(
                                  child: SizedBox.expand(),
                                ),
                              ),
                            ),
                          if (guide != null && widget.guideReading != null)
                            if (frame?.readings[widget.guideReading]
                                case final secondary?
                                when (secondary.kind == ReadingKind.value &&
                                        secondary.from != null) ||
                                    secondary.kind == ReadingKind.gap)
                              Positioned.fromRect(
                                rect: _guideLabelRect(
                                  size: size,
                                  guide: guide,
                                  text:
                                      '${widget.guideReading}  ${secondary.kind == ReadingKind.gap ? 'no value' : secondary.display}',
                                  style: DefaultTextStyle.of(context).style
                                      .merge(
                                        TextStyle(
                                          fontFamily:
                                              widget.palette.notationFont,
                                          fontSize: 11,
                                        ),
                                      ),
                                  textScaler: MediaQuery.textScalerOf(context),
                                  paths: paths,
                                  camera: camera,
                                  cursorStart: cursorStart,
                                  cursorEnd: cursorEnd,
                                  avoidPlot: !widget.showReading,
                                  minTarget: secondary.kind == ReadingKind.gap,
                                ),
                                child: secondary.kind == ReadingKind.gap
                                    ? TextButton(
                                        focusNode: _gapButtonFocus,
                                        onPressed: _openGap,
                                        style:
                                            unboxedActionStyle(
                                              widget.palette,
                                            ).copyWith(
                                              padding:
                                                  const WidgetStatePropertyAll(
                                                    EdgeInsets.zero,
                                                  ),
                                              minimumSize:
                                                  const WidgetStatePropertyAll(
                                                    Size(44, 44),
                                                  ),
                                              alignment: Alignment.topLeft,
                                            ),
                                        child: Semantics(
                                          label:
                                              'Inspect ${widget.guideReading} gap at '
                                              '${frame!.request.context.coordinate.display}',
                                          excludeSemantics: true,
                                          child: Text(
                                            '${widget.guideReading}  no value',
                                            style: TextStyle(
                                              fontFamily:
                                                  widget.palette.notationFont,
                                              fontSize: 11,
                                              color: widget.palette.gap,
                                            ),
                                          ),
                                        ),
                                      )
                                    : IgnorePointer(
                                        child: Text(
                                          '${widget.guideReading}  ${secondary.display}',
                                          style: TextStyle(
                                            fontFamily:
                                                widget.palette.notationFont,
                                            fontSize: 11,
                                            color: widget.palette.secondary,
                                          ),
                                        ),
                                      ),
                              ),
                          if (_gapOpen &&
                              desktopOrbit &&
                              guide != null &&
                              widget.guideReading != null &&
                              frame?.readings[widget.guideReading]?.kind ==
                                  ReadingKind.gap &&
                              guide.dx >= 0 &&
                              guide.dx < size.width &&
                              gapSlipTop > guide.dy + 24)
                            Positioned(
                              left: guide.dx,
                              top: guide.dy + 24,
                              width: 1,
                              height: gapSlipTop - guide.dy - 24,
                              child: IgnorePointer(
                                child: ColoredBox(color: widget.palette.gap),
                              ),
                            ),
                          if (_gapOpen &&
                              guide != null &&
                              widget.guideReading != null &&
                              frame?.readings[widget.guideReading]?.kind ==
                                  ReadingKind.gap &&
                              size.width > 24 &&
                              size.height > 24)
                            Positioned(
                              left: (guide.dx - 240).clamp(
                                8.0,
                                math.max(8.0, size.width - 368),
                              ),
                              top: gapSlipTop,
                              width: math.min(360, size.width - 16),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: math.max(0, size.height - 16),
                                ),
                                child: Listener(
                                  onPointerSignal: (event) {
                                    if (event is PointerScrollEvent) {
                                      GestureBinding
                                          .instance
                                          .pointerSignalResolver
                                          .register(event, (_) {});
                                    }
                                  },
                                  child: SingleChildScrollView(
                                    child: Focus(
                                      focusNode: _gapFocus,
                                      child: GapSlip(
                                        palette: widget.palette,
                                        stream: widget.guideReading!,
                                        coordinate: frame!
                                            .request
                                            .context
                                            .coordinate
                                            .display,
                                        compact: !widget.showReading,
                                        onClose: _closeGap,
                                        onOpenSource:
                                            widget.onOpenSource == null
                                            ? null
                                            : () {
                                                _closeGap(restoreFocus: false);
                                                widget.onOpenSource!();
                                              },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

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

final class _Camera {
  _Camera(this.center, this.worldCenter, this.xScale, this.yScale);

  factory _Camera.fit(
    Size size,
    Iterable<SceneMark?> path,
    Iterable<SceneMark> marks, {
    required double zoom,
    required Offset offset,
    required bool proportional,
    required bool desktopOrbit,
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
    final left = math.min(24.0, size.width * .05);
    final right = math.min(28.0, size.width * .05);
    final top = math.min(30.0, size.height * .1);
    final bottom = math.min(48.0, size.height * .16);
    final plot = Rect.fromLTWH(
      left,
      top,
      math.max(1, size.width - left - right),
      math.max(1, size.height - top - bottom),
    );
    final x = plot.width / math.max(1, bounds.width);
    final y = plot.height / math.max(1, bounds.height);
    final equal = math.min(x, y);
    final compositionScale = desktopOrbit ? .98 : 1.0;
    final center = desktopOrbit
        ? plot.center.translate(-size.width * .07, size.height * .01)
        : plot.center;
    return _Camera(
      center + offset,
      bounds.center,
      (proportional ? equal : x) * zoom * compositionScale,
      (proportional ? equal : y) * zoom * compositionScale,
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
  _OrbitPainter({
    required this.palette,
    required this.camera,
    required this.paths,
    required this.floorExtensions,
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
    required this.scrubStart,
    required this.scrubCurrent,
    required this.scrubOpacity,
    required this.compact,
    required this.staticLayer,
  }) : super(repaint: staticLayer ? null : scrubOpacity);

  final OrbitTheme palette;
  final _Camera camera;
  final List<List<SceneMark?>> paths;
  final List<List<SceneMark?>> floorExtensions;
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
  final double? scrubStart;
  final double? scrubCurrent;
  final Animation<double> scrubOpacity;
  final bool compact;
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
    for (final extension in floorExtensions) {
      final line = Path();
      var connected = false;
      for (final mark in extension) {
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
      canvas.drawPath(
        line,
        Paint()
          ..strokeWidth = palette.hairline
          ..color = palette.floor
          ..style = PaintingStyle.stroke,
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
        final placedLabels = <Rect>[];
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
              point - unit * (18 + measure.height) + tangent * side * clearance,
              point + unit * (18 + measure.height) - tangent * side * clearance,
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
      final traceInk = palette.ink.withValues(alpha: .5 * scrubOpacity.value);
      canvas.drawPath(
        path,
        Paint()
          ..color = traceInk
          ..strokeWidth = palette.hairline * 2
          ..style = PaintingStyle.stroke,
      );
      final first = _pointAt(paths.first, coordinates, scrubStart, camera);
      final last = _pointAt(paths.first, coordinates, scrubCurrent, camera);
      final marker = Paint()
        ..color = traceInk
        ..strokeWidth = palette.hairline
        ..style = PaintingStyle.stroke;
      if (first != null) canvas.drawCircle(first, 3, marker);
      for (final fraction in const [.25, .5, .75]) {
        final at = scrubStart! + (scrubCurrent! - scrubStart!) * fraction;
        final point = _pointAt(paths.first, coordinates, at, camera);
        if (point != null) canvas.drawCircle(point, 1.5, marker);
      }
      if (last != null) {
        marker.style = PaintingStyle.fill;
        canvas.drawCircle(last, 2.5, marker);
      }
    }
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
          oldDelegate.floorExtensions != floorExtensions ||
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
        oldDelegate.cursorEnd != cursorEnd ||
        oldDelegate.scrubStart != scrubStart ||
        oldDelegate.scrubCurrent != scrubCurrent;
  }
}
