import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../canvas/falling_ball.dart';
import '../canvas/orbit_instrument.dart';
import '../canvas/orbit_reading_button.dart';
import '../contracts/workbench.dart';
import '../history/history.dart';
import '../history/history_panel.dart';
import '../orbit_theme.dart';
import '../preferences/preferences_scope.dart';
import '../preferences/preferences_store.dart';
import '../preferences/settings_schema.dart';
import '../preferences/settings/settings_window.dart';
import '../preferences/workbench_theme.dart';
import '../region_scroll.dart';
import '../study/engine.dart';
import '../trail/trail_graph.dart';
import '../trail/trail_view.dart';
import 'site_example.dart';
import 'coordinate_display.dart';
import 'dot_field.dart';
import 'orbit_glyph.dart';
import 'source_workspace.dart';
import 'tool_ports.dart';
import 'trace_failure.dart';
import 'workbench_controller.dart';
import '../views/playback.dart';
import '../views/registry.dart';
import '../views/thumbnail.dart';
import '../views/view_editor.dart';
import '../views/view_menu.dart';

AxisCoordinate coordinateAt(int step) {
  final value = step / 100;
  final text = value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return (key: text, display: text, number: value);
}

const bundledReadingQueries = {
  'height': 'height({coordinate})',
  'seen': 'seen({coordinate})',
};

HistoryQuery historyQueryForReading(
  String stream,
  TrailContext shown, {
  String? siteReadingQuery,
}) => HistoryQuery(
  stream: stream,
  cursor: shown.coordinate,
  view: shown.view,
  expression: siteReadingQuery ?? bundledReadingQueries[stream],
  requireStream: siteReadingQuery == null,
);

class WorkbenchScreen extends StatefulWidget {
  const WorkbenchScreen({
    super.key,
    required this.palette,
    required this.preferences,
    required this.intake,
    required this.trail,
    this.module,
  });

  final OrbitTheme palette;
  final PreferencesStore preferences;
  final IntakeService intake;
  final TrailStore trail;
  final String? module;

  @override
  State<WorkbenchScreen> createState() => _WorkbenchScreenState();
}

enum _StudyCommand { source, views, intake, search, undo, returnToExample }

class _WorkbenchScreenState extends State<WorkbenchScreen>
    with SingleTickerProviderStateMixin {
  static const _lastStep = 300;
  static final _traceCoordinates = List<AxisCoordinate>.unmodifiable([
    for (var step = 0; step <= _lastStep; step += 5) coordinateAt(step),
  ]);
  static final _floorExtensionCoordinates = List<AxisCoordinate>.unmodifiable([
    for (var step = -50; step <= 0; step += 5) coordinateAt(step),
    for (var step = _lastStep; step <= _lastStep + 50; step += 5)
      coordinateAt(step),
  ]);
  static const InstrumentTrace _emptyTrace = (
    paths: [],
    gaps: <int>{},
    hiddenGuide: <int>{},
    scopes: [],
  );

  final _canvasFocus = FocusNode(debugLabel: 'Canvas');
  final _readingFocus = FocusNode(debugLabel: 'Current reading');
  final _editor = FocusNode(debugLabel: 'Source');
  final _studyControl = FocusNode(debugLabel: 'Study menu');
  final _viewAnchor = GlobalKey();
  ShellBridgeEngine? _engine;
  WorkbenchController? _controller;
  StreamSubscription<WorkbenchState>? _subscription;
  ExampleLink? _exampleLink;
  SiteStudy? _siteStudy;
  PlaybackController? _player;
  double _rate = 1;
  Future<IsnStudyEngine>? _thumbEngine;
  Future<HistoryReplay>? _historyReplay;
  bool _historyOpen = false;
  int _thumbTicket = 0;
  late final _thumbnails = ThumbnailReader(_readThumbnail);
  bool _dragging = false;
  ({String from, String to})? _trailScrubPreview;
  int _announced = 225;
  int _traceTicket = 0;
  (RevisionId, String)? _traceKey;
  InstrumentTrace _traceResult = _emptyTrace;
  List<List<SceneMark?>> _floorExtensions = const [];
  String? _problem;
  bool _opening = true;

  OrbitTheme get _palette => widget.palette;
  WorkbenchState? get _state => _controller?.state;

  bool get _reduceMotion =>
      MediaQuery.disableAnimationsOf(context) ||
      widget.preferences.current.reduceMotion;

  int _stepOf(AxisCoordinate? coordinate) =>
      ((coordinate?.number ?? 0) * 100).round().clamp(0, _lastStep);

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    setState(() {
      _opening = true;
      _problem = null;
    });
    ShellBridgeEngine? pending;
    try {
      await _subscription?.cancel();
      await _controller?.close();
      await _engine?.close();
      if (!mounted) return;
      final address = Uri.base;
      _exampleLink = ExampleLink.fromUri(address);
      final site = await SiteStudy.load(address);
      if (!mounted) return;
      pending = await ShellBridgeEngine.open(
        widget.module,
        readingQuery: site?.readingQuery ?? 'height',
        alsoRead: site == null ? const ['seen'] : const [],
        queries: site == null ? bundledReadingQueries : const {},
      );
      if (!mounted) {
        await pending.close();
        return;
      }
      var initial = site?.initial ?? initialStudy;
      if (site != null) {
        final restored = await widget.trail.restore(initial.model.study);
        if (restored != null && !sameBaseline(restored, initial)) {
          final model = initial.model;
          initial = (
            model: (
              study: '${model.study}:${DateTime.now().microsecondsSinceEpoch}',
              id: model.id,
              source: model.source,
              inputs: model.inputs,
              imports: model.imports,
            ),
            view: initial.view,
            coordinate: initial.coordinate,
          );
        }
      }
      if (!mounted) {
        await pending.close();
        return;
      }
      final controller = await WorkbenchController.open(
        engine: pending,
        trail: widget.trail,
        initial: initial,
        intake: widget.intake,
        initialLabel: site == null
            ? 'Opened study'
            : 'Opened ${site.title} @ ${site.revision.substring(0, 12)}',
      );
      if (!mounted) {
        await controller.close();
        await pending.close();
        return;
      }
      _engine = pending;
      _subscription = controller.changes.listen(_update);
      setState(() {
        _controller = controller;
        _siteStudy = site;
        _opening = false;
        _traceKey = null;
      });
      _update(controller.state);
    } on Object catch (error) {
      await pending?.close();
      if (mounted) {
        setState(() {
          _opening = false;
          _problem = 'Could not open the study. $error';
        });
      }
    }
  }

  void _update(WorkbenchState updated) {
    if (!mounted) return;
    final context =
        (_controller?.previewFrame ?? updated.frame)?.request.context;
    if (context != null) {
      final key = (context.model.id, context.view.id);
      if (_traceKey != key) {
        _traceKey = key;
        _traceResult = _emptyTrace;
        _floorExtensions = const [];
        unawaited(_trace(context));
      }
    }
    _player?.sync(updated.selected);
    setState(() {
      if (!_dragging) {
        _announced = _stepOf(updated.frame?.request.context.coordinate);
      }
    });
  }

  Future<void> _trace(TrailContext context) async {
    final ticket = ++_traceTicket;
    final view = context.view;
    final queries = switch (view.id) {
      'orbit' => [
        'orbit_floor_view(orbit_radius, {coordinate})',
        view.query,
        'orbit_floor_view(orbit_radius - orbit_lane, {coordinate})',
      ],
      'lanes' => [
        'lanes_floor_view(0, {coordinate})',
        view.query,
        'lanes_floor_view(-2, {coordinate})',
      ],
      _ => <String>[],
    };
    if (!_bounded(context.model.source) || queries.isEmpty) {
      if (mounted) {
        setState(() => _traceResult = _emptyTrace);
      }
      return;
    }
    try {
      final result = await _engine!.trace(
        context,
        queries,
        _traceCoordinates,
        guideReading: 'seen',
        scopeReading: _siteStudy?.readingQuery ?? 'height',
      );
      var extensions = <List<SceneMark?>>[];
      if (view.id == 'orbit' && mounted && ticket == _traceTicket) {
        try {
          final extension = await _engine!.trace(context, [
            queries.first,
          ], _floorExtensionCoordinates);
          if (extension.paths.length == 1 &&
              extension.paths.single.length ==
                  _floorExtensionCoordinates.length) {
            final floor = extension.paths.single;
            final midpoint = floor.length ~/ 2;
            extensions = [floor.sublist(0, midpoint), floor.sublist(midpoint)];
          }
        } on Object catch (error) {
          debugPrint('Could not draw the extended floor: $error');
        }
      }
      if (mounted && ticket == _traceTicket) {
        setState(() {
          _traceResult = result;
          _floorExtensions = extensions;
        });
      }
    } on Object catch (error) {
      if (mounted && ticket == _traceTicket) {
        setState(() {
          _traceResult = _emptyTrace;
          _problem = traceFailureMessage(error);
        });
      }
    }
  }

  Future<void> _send(WorkbenchAction action) async {
    try {
      await _controller?.dispatch(action);
    } on SupersededRead {
      // Later input owns the read.
    } on Object catch (error) {
      if (mounted) setState(() => _problem = '$error');
    }
  }

  void _scrub(int step, ScrubPhase phase) {
    if (_opening || _state == null) return;
    final next = step.clamp(0, _lastStep);
    if (next != _stepOf(_state!.selected)) {
      unawaited(_send(ScrubTo(coordinateAt(next), phase)));
    }
  }

  void _scrubGesture(double coordinate, ScrubPhase phase) {
    if (phase == ScrubPhase.start) {
      _stop();
      _dragging = true;
    } else if (phase == ScrubPhase.end) {
      setState(() {
        _dragging = false;
        _announced = _stepOf(_state?.frame?.request.context.coordinate);
      });
    }
    final step = (coordinate * 100).round().clamp(0, _lastStep);
    _updateTrailScrub(coordinateAt(step), phase);
    _scrub(step, phase);
  }

  void _updateTrailScrub(AxisCoordinate coordinate, ScrubPhase phase) {
    if (!mounted) return;
    switch (phase) {
      case ScrubPhase.start:
        final from = _state?.frame?.request.context.coordinate.display;
        setState(() {
          _trailScrubPreview = from == null
              ? null
              : (from: from, to: coordinate.display);
        });
      case ScrubPhase.move:
        final preview = _trailScrubPreview;
        if (preview != null && preview.to != coordinate.display) {
          setState(() {
            _trailScrubPreview = (from: preview.from, to: coordinate.display);
          });
        }
      case ScrubPhase.end:
        if (_trailScrubPreview != null) {
          setState(() => _trailScrubPreview = null);
        }
      case ScrubPhase.keyboard:
        break;
    }
  }

  void _adjustCoordinate(CoordinateAdjustment adjustment) {
    _stop();
    final current = _stepOf(_state?.selected);
    final next = switch (adjustment) {
      CoordinateAdjustment.decrease => current - 1,
      CoordinateAdjustment.increase => current + 1,
      CoordinateAdjustment.pageDown => current - 30,
      CoordinateAdjustment.pageUp => current + 30,
      CoordinateAdjustment.first => 0,
      CoordinateAdjustment.last => _lastStep,
    };
    _scrub(next, ScrubPhase.keyboard);
  }

  void _stop() => _player?.hold();

  bool _bounded(String source) => _siteStudy == null && knownStudyRange(source);

  bool get _playing => _player?.playing ?? false;

  /// The falling ball's authored extent, 0? to 3? in seconds.
  AxisExtent _extent(ModelRevision model) {
    final start = model.source.indexOf('[0? ? 1?]');
    final end = model.source.indexOf('[3?]') + '[3?]'.length;
    return (
      start: coordinateAt(0),
      end: coordinateAt(_lastStep),
      startClosed: true,
      endClosed: true,
      units: 's',
      evidence: (
        document: '${model.study}:${model.id}',
        start: start,
        end: end,
      ),
    );
  }

  PlaybackController? _playerFor(WorkbenchState? state) {
    if (state == null || !_bounded(state.displayed.model.source)) return null;
    return _player ??=
        PlaybackController(
          vsync: this,
          extent: _extent(state.displayed.model),
          at: state.selected,
          rate: _rate,
          onScrub: (action) => unawaited(_send(action)),
        )..addListener(() {
          if (mounted) setState(() {});
        });
  }

  void _playback() {
    final player = _playerFor(_state);
    if (player == null) return;
    if (_reduceMotion) {
      player.step(1 / 100);
    } else {
      player.toggle();
    }
  }

  Future<ReadFrame> _readThumbnail(TrailContext context) async {
    // A second engine: the session's answers only its latest read, so
    // thumbnails sharing it would supersede the canvas frame.
    final engine = await (_thumbEngine ??= IsnStudyEngine.open(
      module: widget.module,
    ));
    return engine.read((ticket: ++_thumbTicket, context: context));
  }

  Future<void> _readAcrossEdits(String stream, ReadFrame frame) async {
    final state = _state;
    if (!mounted || state == null || _historyOpen) return;
    _historyOpen = true;
    setState(_stop);
    final site = _siteStudy;
    final query = historyQueryForReading(
      stream,
      frame.request.context,
      siteReadingQuery: site?.readingQuery,
    );
    final opening = _historyReplay ??= HistoryReplay.open(
      module: widget.module,
    );
    try {
      final HistoryReplay replay;
      try {
        replay = await opening;
      } on Object catch (error) {
        if (identical(_historyReplay, opening)) _historyReplay = null;
        if (mounted) {
          setState(() => _problem = 'Could not read across edits. $error');
        }
        return;
      }
      if (!mounted) return;
      await showReadAcrossEdits(
        context,
        replay: replay,
        trail: state.trail,
        query: query,
        reduceMotion: _reduceMotion,
        onAction: (action) => unawaited(_returnFromHistory(action)),
      );
    } finally {
      _historyOpen = false;
    }
  }

  Future<void> _returnFromHistory(WorkbenchAction action) async {
    final state = _state;
    if (state == null) return;
    if (action is ReturnToTrail &&
        state.draft.source != state.displayed.model.source) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard the current draft?'),
          content: const Text(
            'Returning to this step replaces the draft. It is not on the trail.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard draft and return'),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) return;
    }
    await _send(action);
  }

  @override
  void dispose() {
    ++_traceTicket;
    _player?.dispose();
    unawaited(_thumbEngine?.then((engine) => engine.close()));
    unawaited(
      _historyReplay?.then((replay) => replay.close(), onError: (_) {}),
    );
    unawaited(_subscription?.cancel());
    unawaited(_controller?.close());
    unawaited(_engine?.close());
    _canvasFocus.dispose();
    _readingFocus.dispose();
    _editor.dispose();
    _studyControl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return CallbackShortcuts(
      bindings: {
        if (state?.preview != null)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              unawaited(_send(const PreviewView(null))),
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            _settings,
        const SingleActivator(LogicalKeyboardKey.comma, meta: true): _settings,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _search,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _search,
        const SingleActivator(LogicalKeyboardKey.f6): _focusNext,
        const SingleActivator(LogicalKeyboardKey.f6, shift: true): () =>
            _focusNext(reverse: true),
      },
      child: FocusScope(
        autofocus: true,
        child: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: DotField(
                  color: _palette.grid,
                  radius: _palette.gridRadius,
                ),
              ),
              Positioned.fill(
                child: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final side =
                          box.maxWidth >= 980 &&
                          MediaQuery.textScalerOf(context).scale(15) <= 20;
                      final inlineView =
                          state != null &&
                          !side &&
                          box.maxWidth > box.maxHeight &&
                          MediaQuery.textScalerOf(context).scale(15) <= 20 &&
                          _bounded(state.displayed.model.source) &&
                          (_controller?.previewFrame ?? state.frame)
                                  ?.request
                                  .context
                                  .view
                                  .id ==
                              'orbit';
                      final scale = math
                          .min(box.maxWidth / 1600, box.maxHeight / 1000)
                          .clamp(0.65, 1.5);
                      final margin = (box.maxWidth * 0.036).clamp(14.0, 96.0);
                      final canvasLeft = side ? 28 * scale : margin;
                      final contentInset = margin - canvasLeft;
                      final rightMargin = side
                          ? (box.maxWidth * 28 / 1600).clamp(14.0, 48.0)
                          : margin;
                      final sourceWidth =
                          box.maxWidth * (1 - 1150 / 1600) -
                          rightMargin +
                          24 * scale;
                      final originalGap = math.max(0.0, margin - 24 * scale);
                      final canvasRightInset = side
                          ? math.min(24 * scale, originalGap)
                          : 0.0;
                      final sourceGap = originalGap - canvasRightInset;
                      final instrumentWidth =
                          box.maxWidth -
                          canvasLeft -
                          sourceGap -
                          rightMargin -
                          sourceWidth;
                      final content = Padding(
                        padding: EdgeInsets.fromLTRB(
                          canvasLeft,
                          side ? 20 * scale : 10,
                          rightMargin,
                          8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: EdgeInsets.only(left: contentInset),
                              child: _chrome(!side, inlineView ? state : null),
                            ),
                            if (_problem case final problem?)
                              Semantics(
                                liveRegion: true,
                                child: TextButton(
                                  onPressed: _controller == null
                                      ? () => unawaited(_open())
                                      : () => setState(() => _problem = null),
                                  child: Text(problem, maxLines: 2),
                                ),
                              ),
                            Expanded(
                              child: state == null
                                  ? Center(
                                      child: Text(
                                        _opening
                                            ? 'Opening the study…'
                                            : 'Study unavailable',
                                      ),
                                    )
                                  : Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: _instrument(
                                            state,
                                            side ? scale : null,
                                            leftInset: contentInset,
                                            rightInset: canvasRightInset,
                                            inlineView: inlineView,
                                          ),
                                        ),
                                        if (side) ...[
                                          SizedBox(width: sourceGap),
                                          SizedBox(
                                            width: sourceWidth,
                                            child: Padding(
                                              padding: EdgeInsets.only(
                                                top: 65 * scale,
                                              ),
                                              child: _source(
                                                state,
                                                typographyScale: scale,
                                                unwrapped: true,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                            ),
                            if (state != null)
                              Padding(
                                padding: EdgeInsets.only(
                                  left: side ? contentInset + 40 * scale : 0,
                                ),
                                child: _trail(state),
                              ),
                            if (state != null && side)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Padding(
                                  padding: EdgeInsets.only(left: contentInset),
                                  child: SizedBox(
                                    width:
                                        instrumentWidth -
                                        contentInset -
                                        canvasRightInset,
                                    child: _transport(state, compact: false),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                      final minimumHeight = MediaQuery.textScalerOf(context)
                          .scale(kMinInteractiveDimension * 6);
                      if (box.maxHeight >= minimumHeight) return content;
                      return SingleChildScrollView(
                        child: SizedBox(height: minimumHeight, child: content),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chrome(bool compact, WorkbenchState? inlineView) {
    final chromeButtonStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 4),
    );
    final study = MenuAnchor(
      childFocusNode: _studyControl,
      menuChildren: [
        _menu('ISN source', _StudyCommand.source),
        _menu('Draw this differently', _StudyCommand.views),
        _menu('Import…', _StudyCommand.intake),
        _menu('Search actions', _StudyCommand.search),
        _menu('Undo model edit', _StudyCommand.undo),
        if (_exampleLink != null)
          _menu('Return to example', _StudyCommand.returnToExample),
      ],
      builder: (context, menu, child) => TextButton(
        focusNode: _studyControl,
        style: chromeButtonStyle,
        onPressed: menu.isOpen ? menu.close : menu.open,
        child: Semantics(
          label: 'Study: ${_siteStudy?.title ?? 'Falling ball'}',
          excludeSemantics: true,
          child: Text(
            '${_siteStudy?.title ?? 'Falling ball'} ▾',
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        ),
      ),
    );
    final settings = TextButton(
      onPressed: _settings,
      style: chromeButtonStyle,
      child: const Text('Settings'),
    );
    if (inlineView != null) {
      return LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: box.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                study,
                TextButton(
                  key: _viewAnchor,
                  onPressed: () => _viewMenu(context, null),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  child: _viewButtonLabel(inlineView.displayed.view.label),
                ),
                settings,
              ],
            ),
          ),
        ),
      );
    }
    return compact
        ? Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [study, settings],
          )
        : Row(children: [study, const Spacer(), settings]);
  }

  MenuItemButton _menu(String text, _StudyCommand command) => MenuItemButton(
    onPressed: _state == null && command != _StudyCommand.returnToExample
        ? null
        : () => _command(command),
    child: Text(text),
  );

  void _command(_StudyCommand command) {
    switch (command) {
      case _StudyCommand.source:
        _showSource();
      case _StudyCommand.views:
        _viewMenu(context, null);
      case _StudyCommand.intake:
        _intake();
      case _StudyCommand.search:
        _search();
      case _StudyCommand.undo:
        _stop();
        unawaited(_send(const UndoModelEdit()));
      case _StudyCommand.returnToExample:
        _exampleLink?.goBack();
    }
  }

  Widget _source(
    WorkbenchState state, {
    FocusNode? focusNode,
    double typographyScale = 1,
    bool unwrapped = false,
  }) => SourceWorkspace(
    state: state,
    palette: _palette,
    focusNode: focusNode ?? _editor,
    typographyScale: typographyScale,
    unwrapped: unwrapped,
    onEdit: (source) => unawaited(_send(EditSource(source))),
    onUndo: () => _command(_StudyCommand.undo),
  );

  void _showSource() {
    final controller = _controller;
    if (controller == null) return;
    if (_editor.context != null) {
      _editor.requestFocus();
      return;
    }
    final focus = FocusNode(debugLabel: 'Source dialog');
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: SizedBox(
            width: 580,
            height: MediaQuery.sizeOf(context).height * 0.8,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Expanded(
                    child: StreamBuilder(
                      stream: controller.changes,
                      initialData: controller.state,
                      builder: (context, snapshot) =>
                          _source(snapshot.data!, focusNode: focus),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ).whenComplete(focus.dispose),
    );
  }

  Widget _instrument(
    WorkbenchState state,
    double? stageScale, {
    required double leftInset,
    required double rightInset,
    required bool inlineView,
  }) => LayoutBuilder(
    builder: (context, box) {
      final shown =
          state.frame?.request.context.coordinate ?? state.displayed.coordinate;
      final bounded = _bounded(state.displayed.model.source);
      final body = stageScale == null
          ? (box.maxHeight < 340 ? 10.0 : 16.0)
          : 32 * stageScale;
      final theme =
          Theme.of(context).extension<WorkbenchTheme>() ?? _palette.workbench;
      final preferenceScale =
          PreferencesScope.maybeOf(context)?.value(Settings.coordinateScale) ??
          1.0;
      final target =
          theme.number('regions.coordinate.size') *
          (stageScale ?? 1) *
          preferenceScale;
      final textScale = MediaQuery.textScalerOf(context).scale(1);
      final digit = math
          .min(
            target,
            math.min(box.maxWidth * 0.38, box.maxHeight * 0.3) / textScale,
          )
          .clamp(34.0, 480.0);
      final weight = theme.number('regions.coordinate.weight');
      final compact =
          box.maxWidth < 580 || MediaQuery.textScalerOf(context).scale(15) > 20;
      final overlayCoordinate =
          stageScale != null &&
          bounded &&
          (_controller?.previewFrame ?? state.frame)?.request.context.view.id ==
              'orbit';
      final besideCoordinate = inlineView;
      final displayUnit = _siteStudy == null ? ' seconds' : '';
      final diagnostic = state.frame?.diagnostics
          .where((entry) => entry.severity == DiagnosticSeverity.error)
          .firstOrNull;
      final previewNotice = state.preview == null
          ? null
          : 'Previewing ${state.preview!.label.replaceFirst('View: ', '')} · readings unchanged';
      final axisLabel = Text.rich(
        TextSpan(
          children: _siteStudy == null
              ? [
                  const TextSpan(text: 'time, '),
                  TextSpan(
                    text: 't',
                    style: TextStyle(
                      fontFamily: theme.font('global.font.notation'),
                    ),
                  ),
                  const TextSpan(text: ', in seconds'),
                ]
              : [const TextSpan(text: 'Coordinate, t')],
        ),
        style: TextStyle(
          color: theme.colour('regions.coordinate.label'),
          fontFamily: theme.font('global.font.ui'),
          fontStyle: FontStyle.italic,
          fontSize: 14 * (stageScale ?? 1),
        ),
      );
      final coordinate = CoordinateDisplay(
        value: shown.display,
        unit: displayUnit,
        style: TextStyle(
          color: theme.colour('regions.coordinate.ink'),
          fontFamily: theme.font('global.font.display'),
          fontSize: digit,
          fontWeight:
              FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)],
          height: 0.87,
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!besideCoordinate)
            Padding(
              padding: EdgeInsets.only(
                top: body,
                left: leftInset,
                right: rightInset,
              ),
              child: compact
                  ? Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: MediaQuery.textScalerOf(context).scale(4),
                      children: [
                        axisLabel,
                        TextButton(
                          key: _viewAnchor,
                          onPressed: () => _viewMenu(context, null),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                          ),
                          child: _viewButtonLabel(state.displayed.view.label),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: axisLabel),
                        TextButton(
                          key: _viewAnchor,
                          onPressed: () => _viewMenu(context, null),
                          child: _viewButtonLabel(state.displayed.view.label),
                        ),
                      ],
                    ),
            ),
          if (!overlayCoordinate && !besideCoordinate)
            Padding(
              padding: EdgeInsets.only(left: leftInset, right: rightInset),
              child: coordinate,
            ),
          if (state.preview case final view?)
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    excludeSemantics: true,
                    label: previewNotice,
                    child: Text(previewNotice!),
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(_send(const PreviewView(null))),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed:
                      _controller?.previewFrame == null ||
                          state.orbitOffer != null
                      ? null
                      : () => unawaited(_send(ChooseView(view))),
                  child: const Text('Use for this study'),
                ),
                if (state.orbitOffer case final offer?)
                  TextButton(
                    onPressed: () => _inspectOrbitOffer(offer),
                    child: const Text('Review proposed Orbit bindings…'),
                  ),
              ],
            ),
          if (diagnostic != null && state.draft.diagnostics.isEmpty)
            Semantics(
              liveRegion: true,
              child: Text(
                diagnostic.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _palette.issue),
              ),
            ),
          Expanded(
            child: besideCoordinate
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: box.maxWidth * .36,
                        child: Padding(
                          padding: EdgeInsets.only(left: leftInset, top: body),
                          child: LayoutBuilder(
                            builder: (context, region) {
                              final reading = OrbitReadingButton(
                                palette: _palette,
                                frame: _controller?.previewFrame ?? state.frame,
                                onInspect: _inspectReading,
                                onReadAcrossEdits: (stream, frame) =>
                                    unawaited(_readAcrossEdits(stream, frame)),
                                focusNode: _readingFocus,
                              );
                              return SingleChildScrollView(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    minHeight: region.maxHeight,
                                  ),
                                  child: IntrinsicHeight(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        axisLabel,
                                        Expanded(
                                          child: ConstrainedBox(
                                            constraints: BoxConstraints(
                                              minHeight: digit * 0.65,
                                            ),
                                            child: SizedBox(
                                              width: region.maxWidth,
                                              child: FittedBox(
                                                alignment: Alignment.topLeft,
                                                fit: BoxFit.scaleDown,
                                                child: coordinate,
                                              ),
                                            ),
                                          ),
                                        ),
                                        reading,
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      Expanded(
                        child: _canvas(state, bounded, showReading: false),
                      ),
                    ],
                  )
                : overlayCoordinate
                ? Stack(
                    children: [
                      Positioned.fill(child: _canvas(state, bounded)),
                      Positioned(
                        left: leftInset,
                        right: rightInset,
                        top: 18 * stageScale,
                        child: IgnorePointer(child: coordinate),
                      ),
                    ],
                  )
                : _canvas(state, bounded),
          ),
          if (stageScale == null) _transport(state, compact: compact),
        ],
      );
    },
  );

  Widget _viewButtonLabel(String label) {
    if (!label.contains('◠')) return Text('$label ▾');
    final parts = label.split('◠');
    if (parts.length != 2) return Text('$label ▾');
    if (MediaQuery.textScalerOf(context).scale(15) > 20) {
      return Text('${parts[0].trimRight()} ${parts[1].trimLeft()} ▾');
    }
    return Builder(
      builder: (context) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        return Semantics(
          label: '${parts[0].trimRight()} ${parts[1].trimLeft()}',
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(parts[0].trimRight()),
              SizedBox(width: 4 * scale),
              SizedBox(
                width: 10 * scale,
                height: 6 * scale,
                child: CustomPaint(
                  painter: OrbitGlyph(
                    DefaultTextStyle.of(context).style.color ?? _palette.ink,
                    scale,
                  ),
                ),
              ),
              SizedBox(width: 4 * scale),
              Text(parts[1].trimLeft()),
              SizedBox(width: 4 * scale),
              const Text('▾'),
            ],
          ),
        );
      },
    );
  }

  Widget _transport(WorkbenchState state, {required bool compact}) {
    if (!_bounded(state.displayed.model.source)) {
      return const Text('Playback needs an authored coordinate range.');
    }

    final step = _stepOf(state.selected);
    final controls = <Widget>[
      TextButton(
        onPressed: step < _lastStep || _playing ? _playback : null,
        child: Text(
          _reduceMotion
              ? 'Step coordinate'
              : _playing
              ? 'Pause'
              : 'Play',
        ),
      ),
      if (!_reduceMotion)
        DropdownButton<double>(
          value: _rate,
          underline: const SizedBox.shrink(),
          items: [
            for (final rate in playbackRates)
              DropdownMenuItem(
                value: rate,
                child: Text('${hundredths((rate * 100).round()).key} s/s'),
              ),
          ],
          onChanged: (rate) {
            if (rate == null) return;
            setState(() => _rate = rate);
            _player?.rate = rate;
          },
        ),
      if (!compact)
        Text(
          _reduceMotion ? '0–3 s' : '0–3 s · up to 1 s/s',
          style: TextStyle(color: _palette.secondary),
        ),
    ];
    return compact ? Wrap(children: controls) : Row(children: controls);
  }

  void _inspectReading() => unawaited(
    _send(InspectReading('Inspected ${_siteStudy?.readingQuery ?? 'height'}')),
  );

  Widget _canvas(
    WorkbenchState state,
    bool bounded, {
    bool showReading = true,
  }) => ColoredBox(
    color: _palette.ground,
    child: OrbitInstrument(
      palette: _palette,
      frame: _controller?.previewFrame ?? state.frame,
      paths: _traceResult.paths,
      floorExtensions: _floorExtensions,
      gaps: _traceResult.gaps,
      hiddenGuide: _traceResult.hiddenGuide,
      traceCoordinates: _traceCoordinates,
      guideReading: 'seen',
      scopes:
          (_controller?.previewFrame ?? state.frame)?.request.context.view.id ==
              'orbit'
          ? _traceResult.scopes
          : const [],
      staleMarks: state.staleMarks,
      onInspect: _inspectReading,
      onInspectGuide: (stream) =>
          unawaited(_send(InspectReading('Inspected $stream gap'))),
      onOpenSource: _showSource,
      onReadAcrossEdits: (stream, frame) =>
          unawaited(_readAcrossEdits(stream, frame)),
      readingFocusNode: _readingFocus,
      showReading: showReading,
      focusNode: _canvasFocus,
      coordinateLabel: '${coordinateAt(_announced).display} s',
      increasedCoordinateLabel:
          '${coordinateAt((_announced + 1).clamp(0, _lastStep)).display} s',
      decreasedCoordinateLabel:
          '${coordinateAt((_announced - 1).clamp(0, _lastStep)).display} s',
      onAdjust: bounded ? _adjustCoordinate : null,
      onViews: _viewMenu,
      onPlayback: _playback,
      onScrub: bounded ? _scrubGesture : null,
    ),
  );

  Widget _trail(WorkbenchState state) => TrailView(
    state: state,
    reduceMotion: _reduceMotion,
    scrubPreview: _trailScrubPreview,
    onAction: (action) {
      if (action is ReturnToTrail) setState(_stop);
      unawaited(_send(action));
    },
  );

  void _viewMenu(BuildContext context, Offset? global) {
    final state = _state;
    if (state == null) return;
    final anchor = _viewAnchor.currentContext?.findRenderObject() as RenderBox?;
    final point =
        global ??
        anchor?.localToGlobal(Offset(0, anchor.size.height)) ??
        Offset.zero;
    final displayed = state.displayed;
    setState(_stop);
    unawaited(
      showDrawDifferently(
        context: context,
        position: point,
        displayed: displayed,
        views: availableViews(
          model: displayed.model,
          stream: _siteStudy?.readingQuery ?? 'height',
          positionInput: _siteStudy == null,
          readingQuery: _siteStudy?.readingQuery,
          authored: _siteStudy?.views ?? builtInViews,
          current: displayed.view,
        ),
        thumbnails: _thumbnails,
        trace: _bounded(displayed.model.source)
            ? [
                for (var step = 0; step <= _lastStep; step += 30)
                  coordinateAt(step),
              ]
            : const [],
        onPreview: (view) => unawaited(_send(PreviewView(view))),
      ).then((choice) async {
        if (!mounted) return;
        switch (choice) {
          case final ViewState view:
            await _send(ChooseView(view));
          case ViewMenuCommand.edit:
            final current = _state?.displayed ?? displayed;
            final edited = await showViewEditor(
              context: this.context,
              displayed: current,
              read: _readThumbnail,
            );
            if (edited != null && mounted) _preview(edited);
        }
      }),
    );
  }

  void _preview(ViewState view) {
    if (_state?.displayed.view == view) return;
    setState(_stop);
    unawaited(_send(PreviewView(view)));
  }

  void _inspectOrbitOffer(OrbitOffer offer) {
    unawaited(
      showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Proposed Orbit bindings'),
          content: RegionScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('These inputs are not part of the current view.'),
                for (final binding in offer.bindings)
                  ListTile(
                    title: Text('${binding.name}: ${binding.expression}'),
                    subtitle: Text(binding.rationale),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Accept bindings'),
            ),
          ],
        ),
      ).then((accepted) {
        if (accepted == true && mounted) {
          unawaited(_send(AcceptOrbitBindings(offer.id)));
        }
      }),
    );
  }

  void _focusNext({bool reverse = false}) {
    if (_editor.hasFocus) return;
    final nodes = [
      _studyControl,
      if (_editor.context != null) _editor,
      _canvasFocus,
    ];
    final index = nodes.indexWhere((node) => node.hasFocus);
    nodes[(index + (reverse ? -1 : 1)) % nodes.length].requestFocus();
  }

  void _settings() {
    setState(_stop);
    if (widget.preferences case final LocalPreferencesStore store) {
      unawaited(showSettingsWindow(context, store));
      return;
    }
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => StreamBuilder(
          stream: widget.preferences.changes,
          initialData: widget.preferences.current,
          builder: (context, snapshot) {
            final preferences = snapshot.data!;
            final systemReduced = View.of(context)
                .platformDispatcher
                .accessibilityFeatures
                .disableAnimations;
            final scheme = preferences.theme is BuiltInTheme
                ? (preferences.theme as BuiltInTheme).scheme
                : BuiltInScheme.dark;
            return AlertDialog(
              title: const Text('Settings'),
              content: SizedBox(
                width: 440,
                child: RegionScroll(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Theme'),
                      SegmentedButton<BuiltInScheme>(
                        segments: const [
                          ButtonSegment(
                            value: BuiltInScheme.light,
                            label: Text('Light'),
                          ),
                          ButtonSegment(
                            value: BuiltInScheme.dark,
                            label: Text('Dark'),
                          ),
                        ],
                        selected: {scheme},
                        onSelectionChanged: (value) => unawaited(
                          widget.preferences.save((
                            theme: BuiltInTheme(value.single),
                            reduceMotion: preferences.reduceMotion,
                            commandBindings: preferences.commandBindings,
                          )),
                        ),
                      ),
                      SwitchListTile(
                        title: const Text('Reduce motion'),
                        value: preferences.reduceMotion || systemReduced,
                        onChanged: systemReduced
                            ? null
                            : (value) => unawaited(
                                widget.preferences.save((
                                  theme: preferences.theme,
                                  reduceMotion: value,
                                  commandBindings: preferences.commandBindings,
                                )),
                              ),
                      ),
                      const Text('Keyboard'),
                      const Text(
                        'Scrub: arrows, Page Up/Down, Home/End\n'
                        'Canvas: Space to play, +/− to zoom, Shift+F10 for actions\n'
                        'Search actions: Ctrl/⌘+K',
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _search() {
    if (_state == null) return;
    unawaited(
      showDialog<_StudyCommand>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Search actions'),
          children: [
            for (final (label, command) in [
              ('ISN source', _StudyCommand.source),
              ('Draw this differently', _StudyCommand.views),
              ('Undo model edit', _StudyCommand.undo),
              ('Import…', _StudyCommand.intake),
            ])
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, command),
                child: Text(label),
              ),
          ],
        ),
      ).then((command) {
        if (command != null && mounted) _command(command);
      }),
    );
  }

  void _intake({ImportDestination destination = ImportDestination.data}) {
    final state = _state;
    if (state == null) return;
    final input = TextEditingController();
    var target = destination;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('Import'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButton<ImportDestination>(
                  value: target,
                  items: [
                    for (final item in ImportDestination.values)
                      DropdownMenuItem(value: item, child: Text(item.name)),
                  ],
                  onChanged: (item) => update(() => target = item!),
                ),
                TextField(
                  controller: input,
                  decoration: const InputDecoration(labelText: 'GitHub link'),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () async {
                  try {
                    final preview = await widget.intake.previewImport((
                      destination: target,
                      repositoryLink: Uri.tryParse(input.text),
                      localFile: null,
                      target: null,
                    ), state.displayed);
                    final error = preview.diagnostics
                        .where((d) => d.severity == DiagnosticSeverity.error)
                        .firstOrNull;
                    if (error != null) {
                      if (mounted) setState(() => _problem = error.message);
                    } else if (preview.base != null) {
                      await _send(ApplyImport(preview));
                    }
                  } on Object catch (error) {
                    if (mounted) setState(() => _problem = '$error');
                  }
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('Preview'),
              ),
            ],
          ),
        ),
      ).whenComplete(input.dispose),
    );
  }
}
