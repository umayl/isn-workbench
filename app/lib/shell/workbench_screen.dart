import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../canvas/falling_ball.dart';
import '../canvas/orbit_instrument.dart';
import '../contracts/workbench.dart';
import '../orbit_theme.dart';
import '../preferences/preferences_store.dart';
import '../preferences/settings/settings_window.dart';
import '../region_scroll.dart';
import '../study/engine.dart';
import '../trail/trail_graph.dart';
import '../trail/trail_view.dart';
import 'site_example.dart';
import 'source_workspace.dart';
import 'tool_ports.dart';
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

  final _slider = FocusNode(debugLabel: 'Scrubber');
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
  int _thumbTicket = 0;
  late final _thumbnails = ThumbnailReader(_readThumbnail);
  bool _dragging = false;
  int _announced = 225;
  int _traceTicket = 0;
  (RevisionId, String)? _traceKey;
  InstrumentTrace _traceResult = (paths: const [], gaps: const {});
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
        _traceResult = (paths: const [], gaps: const {});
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
        'orbit(orbit_floor, orbit_radius)',
        view.query,
        'orbit(seen, orbit_radius - orbit_lane)',
      ],
      'lanes' => ['lanes(lanes_floor, 0)', view.query, 'lanes(seen, -2)'],
      _ => <String>[],
    };
    if (!_bounded(context.model.source) || queries.isEmpty) {
      if (mounted) {
        setState(() => _traceResult = (paths: const [], gaps: const {}));
      }
      return;
    }
    try {
      final result = await _engine!.trace(context, queries, [
        for (var step = 0; step <= _lastStep; step += 5) coordinateAt(step),
      ]);
      if (mounted && ticket == _traceTicket) {
        setState(() => _traceResult = result);
      }
    } on Object catch (error) {
      if (mounted && ticket == _traceTicket) {
        setState(() {
          _traceResult = (paths: const [], gaps: const {});
          _problem = 'Could not draw the view trace. $error';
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

  @override
  void dispose() {
    ++_traceTicket;
    _player?.dispose();
    unawaited(_thumbEngine?.then((engine) => engine.close()));
    unawaited(_subscription?.cancel());
    unawaited(_controller?.close());
    unawaited(_engine?.close());
    _slider.dispose();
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
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final side =
                  box.maxWidth >= 980 &&
                  MediaQuery.textScalerOf(context).scale(15) <= 20;
              final margin = (box.maxWidth * 0.032).clamp(14.0, 58.0);
              return Padding(
                padding: EdgeInsets.fromLTRB(margin, 10, margin, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _chrome(),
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
                                    ? 'Opening the studyâ€¦'
                                    : 'Study unavailable',
                              ),
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: 7, child: _instrument(state)),
                                if (side) ...[
                                  SizedBox(width: margin),
                                  Expanded(flex: 3, child: _source(state)),
                                ],
                              ],
                            ),
                    ),
                    if (state != null) _trail(state),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _chrome() => Row(
    children: [
      MenuAnchor(
        childFocusNode: _studyControl,
        menuChildren: [
          _menu('ISN source', _StudyCommand.source),
          _menu('Draw this differently', _StudyCommand.views),
          _menu('Importâ€¦', _StudyCommand.intake),
          _menu('Search actions', _StudyCommand.search),
          _menu('Undo model edit', _StudyCommand.undo),
          if (_exampleLink != null)
            _menu('Return to example', _StudyCommand.returnToExample),
        ],
        builder: (context, menu, child) => TextButton(
          focusNode: _studyControl,
          onPressed: menu.isOpen ? menu.close : menu.open,
          child: Text(
            'Study: ${_siteStudy?.title ?? 'Falling ball'} â–¾',
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        ),
      ),
      const Spacer(),
      TextButton(onPressed: _settings, child: const Text('Settings')),
    ],
  );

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

  Widget _source(WorkbenchState state, {FocusNode? focusNode}) =>
      SourceWorkspace(
        state: state,
        palette: _palette,
        focusNode: focusNode ?? _editor,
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

  Widget _instrument(WorkbenchState state) => LayoutBuilder(
    builder: (context, box) {
      final shown =
          state.frame?.request.context.coordinate ?? state.displayed.coordinate;
      final bounded = _bounded(state.displayed.model.source);
      final step = _stepOf(state.selected);
      final body = box.maxHeight < 340 ? 10.0 : 16.0;
      final digit = math
          .min(box.maxWidth * 0.24, box.maxHeight * 0.23)
          .clamp(34.0, 186.0);
      final split = shown.display.split('.');
      final axisLabel = _siteStudy == null
          ? 'time, t, in seconds'
          : 'Coordinate, t';
      final displayUnit = _siteStudy == null ? ' seconds' : '';
      final diagnostic = state.frame?.diagnostics
          .where((entry) => entry.severity == DiagnosticSeverity.error)
          .firstOrNull;
      final previewNotice = state.preview == null
          ? null
          : 'Previewing ${state.preview!.label.replaceFirst('View: ', '')} Â· readings unchanged';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.only(top: body),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    axisLabel,
                    style: const TextStyle(fontStyle: FontStyle.italic),
                  ),
                ),
                TextButton(
                  key: _viewAnchor,
                  onPressed: () => _viewMenu(context, null),
                  child: Text('${state.displayed.view.label} â–¾'),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              container: true,
              label: 'Coordinate ${shown.display}$displayUnit',
              excludeSemantics: true,
              child: Text.rich(
                TextSpan(
                  text: split.first,
                  children: [
                    if (split.length > 1)
                      TextSpan(
                        text: '.${split.last}',
                        style: TextStyle(fontSize: digit * 0.64),
                      ),
                  ],
                ),
                style: TextStyle(
                  fontFamily: _palette.displayFont,
                  fontSize: digit,
                  height: 0.87,
                ),
              ),
            ),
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
                    child: const Text('Review proposed Orbit bindingsâ€¦'),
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
            child: OrbitInstrument(
              palette: _palette,
              frame: _controller?.previewFrame ?? state.frame,
              paths: _traceResult.paths,
              gaps: _traceResult.gaps,
              staleMarks: state.staleMarks,
              onInspect: () => unawaited(
                _send(
                  InspectReading(
                    'Inspected ${_siteStudy?.readingQuery ?? 'height'}',
                  ),
                ),
              ),
              onViews: _viewMenu,
              onPlayback: _playback,
              onScrub: (fraction) {
                if (bounded) {
                  _scrub((fraction * _lastStep).round(), ScrubPhase.keyboard);
                }
              },
            ),
          ),
          if (bounded)
            Row(
              children: [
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
                          child: Text(
                            '${hundredths((rate * 100).round()).key} s/s',
                          ),
                        ),
                    ],
                    onChanged: (rate) {
                      if (rate == null) return;
                      setState(() => _rate = rate);
                      _player?.rate = rate;
                    },
                  ),
                if (box.maxWidth >= 580)
                  Text(
                    _reduceMotion ? '0â€“3 s' : '0â€“3 s Â· up to 1 s/s',
                    style: TextStyle(color: _palette.secondary),
                  ),
                Expanded(child: _scrubber(step)),
              ],
            )
          else
            const Text('Playback needs an authored coordinate range.'),
        ],
      );
    },
  );

  Widget _scrubber(int step) => CallbackShortcuts(
    bindings: {
      for (final key in [
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowUp,
      ])
        SingleActivator(key): () => _scrub(step + 1, ScrubPhase.keyboard),
      for (final key in [
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowDown,
      ])
        SingleActivator(key): () => _scrub(step - 1, ScrubPhase.keyboard),
      const SingleActivator(LogicalKeyboardKey.pageUp): () =>
          _scrub(step + 30, ScrubPhase.keyboard),
      const SingleActivator(LogicalKeyboardKey.pageDown): () =>
          _scrub(step - 30, ScrubPhase.keyboard),
      const SingleActivator(LogicalKeyboardKey.home): () =>
          _scrub(0, ScrubPhase.keyboard),
      const SingleActivator(LogicalKeyboardKey.end): () =>
          _scrub(_lastStep, ScrubPhase.keyboard),
    },
    child: Slider(
      label: 'Scrub t, in seconds',
      focusNode: _slider,
      max: _lastStep.toDouble(),
      divisions: _lastStep,
      value: step.toDouble(),
      semanticFormatterCallback: (_) => '${coordinateAt(_announced).display} s',
      onChangeStart: (_) {
        _slider.requestFocus();
        _dragging = true;
        setState(_stop);
      },
      onChangeEnd: (_) {
        _dragging = false;
        setState(
          () => _announced = _stepOf(_state?.frame?.request.context.coordinate),
        );
      },
      onChanged: (value) => _scrub(
        value.round(),
        _dragging ? ScrubPhase.move : ScrubPhase.keyboard,
      ),
    ),
  );

  Widget _trail(WorkbenchState state) => TrailView(
    state: state,
    reduceMotion: _reduceMotion,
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
      _slider,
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
                        'Canvas: Space to play, +/âˆ’ to zoom, Shift+F10 for actions\n'
                        'Search actions: Ctrl/âŒ˜+K',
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
              ('Importâ€¦', _StudyCommand.intake),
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
