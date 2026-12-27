import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:isn_core/isn_core.dart';

import '../canvas/falling_ball.dart';
import '../canvas/orbit_instrument.dart';
import '../contracts/workbench.dart';
import '../orbit_theme.dart';
import '../preferences/preferences_scope.dart';
import '../preferences/preferences_store.dart';
import '../preferences/settings_schema.dart';
import '../preferences/settings/settings_window.dart';
import '../preferences/workbench_theme.dart';
import '../region_scroll.dart';
import '../study/engine.dart';
import '../intake/intake_issue.dart';
import '../trail/share_files.dart';
import '../trail/share_identity.dart';
import '../trail/share_import.dart';
import '../trail/share_link.dart';
import '../trail/share_menu.dart';
import '../trail/share_system.dart';
import '../trail/trail_document.dart';
import '../trail/trail_graph.dart';
import '../trail/trail_store.dart';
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

enum _StudyCommand {
  source,
  views,
  intake,
  openTrail,
  share,
  search,
  undo,
  returnToExample,
}

class _WorkbenchScreenState extends State<WorkbenchScreen>
    with SingleTickerProviderStateMixin {
  static const _lastStep = 300;
  static final _traceCoordinates = List<AxisCoordinate>.unmodifiable([
    for (var step = 0; step <= _lastStep; step += 5) coordinateAt(step),
  ]);
  static const InstrumentTrace _emptyTrace = (
    paths: [],
    gaps: <int>{},
    hiddenGuide: <int>{},
    scopes: [],
  );

  final _slider = FocusNode(debugLabel: 'Scrubber');
  final _editor = FocusNode(debugLabel: 'Source');
  final _sourceEpoch = ValueNotifier<int>(0);
  final _studyControl = FocusNode(debugLabel: 'Study menu');
  final _viewAnchor = GlobalKey();
  ShellBridgeEngine? _engine;
  WorkbenchController? _controller;
  StreamSubscription<WorkbenchState>? _subscription;
  ExampleLink? _exampleLink;
  SiteStudy? _siteStudy;
  SharedTrail? _sharedStudy;
  PlaybackController? _player;
  double _rate = 1;
  Future<IsnStudyEngine>? _thumbEngine;
  int _thumbTicket = 0;
  late final _thumbnails = ThumbnailReader(_readThumbnail);
  bool _dragging = false;
  int _announced = 225;
  int _traceTicket = 0;
  (RevisionId, String)? _traceKey;
  InstrumentTrace _traceResult = _emptyTrace;
  String? _problem;
  String? _notice;
  bool _opening = true;
  bool _openedTrail = false;
  bool _rawTrail = false;
  OpenedTrailResume? _lastResume;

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

  Future<void> _open({
    SharedTrail? imported,
    bool remember = true,
    bool asRaw = false,
  }) async {
    setState(() {
      _opening = true;
      _problem = null;
    });
    ShellBridgeEngine? pending;
    WorkbenchController? pendingController;
    try {
      final address = Uri.base;
      final shared = imported ?? readShareLink(address);
      final saved = imported == null ? resumeOpenedTrail() : null;
      final resume =
          imported == null &&
              shared == null &&
              address.fragment.isEmpty &&
              !address.queryParameters.containsKey('snapshot') &&
              (saved?.resumeAsShared ?? false)
          ? saved
          : null;
      final example = shared == null && resume == null
          ? ExampleLink.fromUri(address)
          : null;
      final site = shared == null && resume == null
          ? await SiteStudy.load(address)
          : null;
      if (!mounted) return;
      SharedTrail? opening;
      if (resume != null) {
        final graph = await widget.trail.restore(resume.study);
        if (graph == null || !graph.nodes.containsKey(graph.cursor)) {
          throw StateError('The opened trail is no longer available.');
        }
        final context = graph.nodes[graph.cursor]!.context;
        opening = (
          scope: ShareScope.trail,
          study: resume.study,
          graph: graph,
          active: (
            model: context.model,
            view: context.view,
            coordinate: graph.cursor == resume.cursor
                ? resume.coordinate
                : context.coordinate,
          ),
          readingQuery: resume.readingQuery,
          alsoRead: resume.alsoRead,
          queries: resume.queries,
        );
      }
      if (shared != null) {
        final store = widget.trail;
        if (store is! PersistentTrailStore) {
          throw StateError('This trail store cannot open a shared study.');
        }
        final identity = sharedStudyIdentity(
          imported == null
              ? address.fragment
              : 'file:${DateTime.now().microsecondsSinceEpoch}',
        );
        opening = rehomeSharedTrail(shared, identity);
        final restored = await store.restore(identity);
        if (restored == null) {
          await store.installNew(identity, opening.graph);
        } else if (!sameBaseline(restored, opening.graph.root!.context)) {
          throw StateError('The saved study does not match this share.');
        }
      }
      pending = await ShellBridgeEngine.open(
        widget.module,
        readingQuery: opening?.readingQuery ?? site?.readingQuery ?? 'height',
        alsoRead:
            opening?.alsoRead ?? (site == null ? const ['seen'] : const []),
        queries:
            opening?.queries ??
            (site == null
                ? const {
                    'height': 'height({coordinate})',
                    'seen': 'seen({coordinate})',
                  }
                : const {}),
      );
      if (!mounted) {
        await pending.close();
        return;
      }
      var initial =
          opening?.graph.root?.context ?? site?.initial ?? initialStudy;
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
        initialLabel: opening != null
            ? 'Opened shared study'
            : site == null
            ? 'Opened study'
            : 'Opened ${site.title} @ ${site.revision.substring(0, 12)}',
      );
      pendingController = controller;
      if (opening != null &&
          controller.state.trail.cursor == opening.graph.cursor &&
          sameModel(controller.state.displayed.model, opening.active.model)) {
        await controller.dispatch(
          ScrubTo(opening.active.coordinate, ScrubPhase.end),
        );
      }
      if (saved != null &&
          saved.study == controller.state.displayed.model.study) {
        if (saved.draftSource != null &&
            (saved.cursor != controller.state.trail.cursor ||
                saved.draftBase != controller.state.displayed.model.id)) {
          throw StateError(
            'The autosaved draft belongs to a different revision; it remains in session storage.',
          );
        }
        if (saved.cursor == controller.state.trail.cursor) {
          await controller.dispatch(ScrubTo(saved.coordinate, ScrubPhase.end));
        }
        if (saved.draftSource != null &&
            saved.draftSource != controller.state.draft.source) {
          await controller.dispatch(EditSource(saved.draftSource!));
        }
      }
      if (!mounted) {
        await controller.close();
        await pending.close();
        return;
      }
      if (remember && imported != null && opening != null) {
        rememberOpenedTrail((
          study: opening.study,
          cursor: opening.graph.cursor,
          coordinate: opening.active.coordinate,
          readingQuery: opening.readingQuery,
          alsoRead: opening.alsoRead,
          queries: opening.queries,
          draftSource: null,
          draftBase: null,
          rawMode: asRaw,
          resumeAsShared: true,
        ), clearAddress: true);
      }
      await _subscription?.cancel();
      await _controller?.close();
      await _engine?.close();
      if (!mounted) {
        await controller.close();
        await pending.close();
        return;
      }
      _engine = pending;
      pendingController = null;
      _subscription = controller.changes.listen(_update);
      setState(() {
        _controller = controller;
        _siteStudy = site;
        _sharedStudy = opening;
        if (imported == null) {
          _openedTrail = resume != null;
          _rawTrail = resume?.rawMode ?? false;
        } else {
          _openedTrail = true;
          _rawTrail = asRaw;
        }
        _exampleLink = example;
        _opening = false;
        _traceKey = null;
      });
      _sourceEpoch.value++;
      _lastResume = null;
      _update(controller.state);
    } on Object catch (error) {
      await pendingController?.close();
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
    String? saveProblem;
    final shared = _sharedStudy;
    if (!_opening) {
      final value = (
        study: updated.displayed.model.study,
        cursor: updated.trail.cursor,
        coordinate: updated.selected,
        readingQuery:
            shared?.readingQuery ?? _siteStudy?.readingQuery ?? 'height',
        alsoRead:
            shared?.alsoRead ??
            (_siteStudy == null ? const ['seen'] : const <String>[]),
        queries:
            shared?.queries ??
            (_siteStudy == null
                ? const {
                    'height': 'height({coordinate})',
                    'seen': 'seen({coordinate})',
                  }
                : const <String, String>{}),
        draftSource: updated.draft.source == updated.displayed.model.source
            ? null
            : updated.draft.source,
        draftBase: updated.draft.source == updated.displayed.model.source
            ? null
            : updated.draft.base,
        rawMode: _rawTrail,
        resumeAsShared: shared != null,
      );
      if (value != _lastResume) {
        try {
          rememberOpenedTrail(value);
          _lastResume = value;
        } on Object catch (error) {
          saveProblem =
              'Could not autosave the draft. Save program to keep it. $error';
        }
      }
    }
    final context =
        (_controller?.previewFrame ?? updated.frame)?.request.context;
    if (context != null) {
      final key = (context.model.id, context.view.id);
      if (_traceKey != key) {
        _traceKey = key;
        _traceResult = _emptyTrace;
        unawaited(_trace(context));
      }
    }
    _player?.sync(updated.selected);
    setState(() {
      if (saveProblem != null) _problem = saveProblem;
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
      if (mounted && ticket == _traceTicket) {
        setState(() => _traceResult = result);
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
    _sourceEpoch.dispose();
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
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          alt: true,
          shift: true,
        ): () =>
            _share(),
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
                      return Padding(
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
                              child: _chrome(!side),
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
                            if (_notice case final notice?)
                              Semantics(
                                liveRegion: true,
                                child: TextButton(
                                  onPressed: () =>
                                      setState(() => _notice = null),
                                  child: Text(notice, maxLines: 2),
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

  Widget _chrome(bool compact) {
    final study = MenuAnchor(
      childFocusNode: _studyControl,
      menuChildren: [
        _menu('ISN source', _StudyCommand.source),
        _menu('Draw this differently', _StudyCommand.views),
        _menu('Import…', _StudyCommand.intake),
        _menu('Open trail…', _StudyCommand.openTrail),
        _menu('Share…', _StudyCommand.share),
        _menu('Search actions', _StudyCommand.search),
        _menu('Undo model edit', _StudyCommand.undo),
        if (_exampleLink != null)
          _menu('Return to example', _StudyCommand.returnToExample),
      ],
      builder: (context, menu, child) => TextButton(
        focusNode: _studyControl,
        onPressed: menu.isOpen ? menu.close : menu.open,
        child: Semantics(
          label:
              'Study: ${_siteStudy?.title ?? (_sharedStudy == null ? 'Falling ball' : 'Shared study')}',
          excludeSemantics: true,
          child: Text(
            '${_siteStudy?.title ?? (_sharedStudy == null ? 'Falling ball' : 'Shared study')} ▾',
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        ),
      ),
    );
    final settings = TextButton(
      onPressed: _settings,
      child: const Text('Settings'),
    );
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
      case _StudyCommand.openTrail:
        unawaited(_openTrail());
      case _StudyCommand.share:
        _share();
      case _StudyCommand.search:
        _search();
      case _StudyCommand.undo:
        _stop();
        unawaited(_send(const UndoModelEdit()));
      case _StudyCommand.returnToExample:
        _exampleLink?.goBack();
    }
  }

  Future<void> _openTrail() async {
    try {
      final file = await openIsnFile();
      if (file == null) return;
      if (!file.name.toLowerCase().endsWith('.trail.isn')) {
        throw const FormatException('Choose a .trail.isn file.');
      }
      final core = await IsnCore.open(module: widget.module);
      final SharedTrail shared;
      final warnings = <TrailDocumentWarning>[];
      try {
        shared = await readTrailDocument(
          file.text,
          respondThrough(core),
          onWarning: warnings.add,
        );
      } finally {
        await core.close();
      }
      if (mounted) {
        final previous = _controller;
        await _open(imported: shared);
        if (mounted && _controller != previous) {
          setState(() {
            _openedTrail = true;
            _rawTrail = false;
            if (warnings.isNotEmpty) {
              _notice = warnings
                  .map((warning) => 'Line ${warning.line}: ${warning.message}')
                  .join('\n');
            }
          });
          _sourceEpoch.value++;
        }
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _problem = 'Could not open the trail. $error');
      }
    }
  }

  Future<void> _toggleTrailSource() async {
    final state = _state;
    if (state == null || _opening) return;
    try {
      final core = await IsnCore.open(module: widget.module);
      final SharedTrail shared;
      final warnings = <TrailDocumentWarning>[];
      try {
        if (_rawTrail) {
          shared = await readTrailDocument(
            state.draft.source,
            respondThrough(core),
            onWarning: warnings.add,
          );
        } else {
          if (state.draft.source != state.displayed.model.source) {
            throw const TrailDocumentException(
              'Save or resolve the current draft before editing the trail as ISN.',
            );
          }
          final source = _sharedStudy;
          if (source == null) {
            throw const TrailDocumentException('No opened trail is available.');
          }
          final active =
              (_controller?.previewFrame ?? state.frame)?.request.context ??
              state.displayed;
          final document = await writeTrailDocument(
            shared: (
              scope: ShareScope.trail,
              study: active.model.study,
              graph: state.trail,
              active: active,
              readingQuery: source.readingQuery,
              alsoRead: source.alsoRead,
              queries: source.queries,
            ),
            draftSource: state.draft.source,
            respond: respondThrough(core),
          );
          final model = active.model;
          final view = active.view;
          final TrailContext raw = (
            model: (
              study: model.study,
              id: model.id,
              source: document.text,
              inputs: const <String, String>{},
              imports: const <ImportArtifact>[],
            ),
            view: (
              id: view.id,
              label: view.label,
              source: view.source,
              query: view.query,
              spread: view.spread,
              origin: view.origin,
              acceptedBindings: null,
            ),
            coordinate: active.coordinate,
          );
          final TrailNode root = (
            id: '1',
            parent: null,
            kind: TrailKind.initial,
            context: raw,
            reverts: null,
            label: 'Opened trail as ISN',
            touched: const [],
          );
          shared = (
            scope: ShareScope.trail,
            study: model.study,
            graph: (cursor: root.id, nodes: {root.id: root}),
            active: raw,
            readingQuery: source.readingQuery,
            alsoRead: source.alsoRead,
            queries: source.queries,
          );
        }
      } finally {
        await core.close();
      }
      if (!mounted) return;
      final current = _state;
      if (current == null ||
          current.trail != state.trail ||
          current.draft.generation != state.draft.generation ||
          current.selected != state.selected ||
          current.preview != state.preview) {
        throw const TrailDocumentException(
          'The study changed while opening; try again.',
        );
      }
      final previous = _controller;
      final enteringRaw = !_rawTrail;
      await _open(imported: shared, asRaw: enteringRaw);
      if (mounted && _controller != previous) {
        setState(() {
          if (warnings.isNotEmpty) {
            _notice = warnings
                .map((warning) => 'Line ${warning.line}: ${warning.message}')
                .join('\n');
          }
        });
        _sourceEpoch.value++;
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _problem = 'Could not switch trail mode. $error');
        _sourceEpoch.value++;
      }
    }
  }

  Future<void> _share([Offset? point]) async {
    final state = _state;
    if (state == null) return;
    final previewTicket = _controller?.previewFrame?.request.ticket;
    final box = _studyControl.context?.findRenderObject() as RenderBox?;
    final position =
        point ?? box?.localToGlobal(Offset(0, box.size.height)) ?? Offset.zero;
    final choice = await showTrailShareMenu(
      context: context,
      position: position,
      palette: _palette,
      hasDraft: state.draft.source != state.displayed.model.source,
      hasImports: state.displayed.model.imports.isNotEmpty,
      canSystemShare: canSystemShare,
    );
    if (choice == null || !mounted) return;
    try {
      final current = _state;
      if (current == null ||
          current.trail != state.trail ||
          current.draft.generation != state.draft.generation ||
          _controller?.previewFrame?.request.ticket != previewTicket ||
          current.frame?.request.ticket != state.frame?.request.ticket) {
        throw const ShareLinkException(
          'The study changed while Share was open. Open Share again.',
        );
      }
      String? notice;
      final title =
          _siteStudy?.title ??
          (_sharedStudy == null ? 'falling-ball' : 'shared-study');
      final name = title.trim().replaceAll(RegExp(r'[^\w-]+'), '-');
      final stem = name.isEmpty ? 'study' : name;
      if (choice == ShareAction.program) {
        notice = await saveIsnFile('$stem.isn', state.draft.source);
      } else {
        final active =
            (_controller?.previewFrame ?? state.frame)?.request.context ??
            state.displayed;
        final readingQuery =
            _sharedStudy?.readingQuery ?? _siteStudy?.readingQuery ?? 'height';
        final alsoRead =
            _sharedStudy?.alsoRead ??
            (_siteStudy == null ? const ['seen'] : const <String>[]);
        final queries =
            _sharedStudy?.queries ??
            (_siteStudy == null
                ? const {
                    'height': 'height({coordinate})',
                    'seen': 'seen({coordinate})',
                  }
                : const <String, String>{});
        final shared = (
          scope: ShareScope.trail,
          study: active.model.study,
          graph: state.trail,
          active: active,
          readingQuery: readingQuery,
          alsoRead: alsoRead,
          queries: queries,
        );
        if (choice == ShareAction.trailFile) {
          final core = await IsnCore.open(module: widget.module);
          final TrailDocument document;
          try {
            document = await writeTrailDocument(
              shared: shared,
              draftSource: state.draft.source,
              respond: respondThrough(core),
            );
          } finally {
            await core.close();
          }
          notice = await saveIsnFile('$stem.trail.isn', document.text);
        } else {
          if (!kIsWeb ||
              !Uri.base.hasScheme ||
              (Uri.base.scheme != 'http' && Uri.base.scheme != 'https')) {
            throw const ShareLinkException(
              'Sharing links is available from the web workbench.',
            );
          }
          final url = createShareLink(
            base: Uri.base,
            study: shared.study,
            graph: shared.graph,
            active: shared.active,
            scope: choice == ShareAction.moment || choice == ShareAction.system
                ? ShareScope.moment
                : ShareScope.trail,
            readingQuery: shared.readingQuery,
            alsoRead: shared.alsoRead,
            queries: shared.queries,
          );
          if (choice == ShareAction.system) {
            if (await systemShare(url)) notice = 'Share sheet opened';
          } else {
            await Clipboard.setData(ClipboardData(text: url.toString()));
            notice = 'Link copied';
          }
        }
      }
      if (mounted && notice != null) {
        setState(() {
          _notice = notice;
          _problem = null;
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _notice = null;
          _problem = 'Could not share. $error';
        });
      }
    }
  }

  Widget _source(
    WorkbenchState state, {
    FocusNode? focusNode,
    double typographyScale = 1,
  }) => SourceWorkspace(
    state: state,
    palette: _palette,
    focusNode: focusNode ?? _editor,
    typographyScale: typographyScale,
    module: widget.module,
    onEdit: (source) => unawaited(_send(EditSource(source))),
    onUndo: () => _command(_StudyCommand.undo),
    headerAction: !_openedTrail
        ? null
        : TextButton(
            onPressed: _opening ? null : () => unawaited(_toggleTrailSource()),
            style: TextButton.styleFrom(
              foregroundColor: _palette.secondary,
              textStyle: TextStyle(fontFamily: _palette.uiFont, fontSize: 13),
            ),
            child: Text(_rawTrail ? 'Back to trail' : 'Edit as ISN'),
          ),
    message: focusNode != null && _rawTrail ? _problem : null,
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
                    child: ValueListenableBuilder<int>(
                      valueListenable: _sourceEpoch,
                      builder: (context, _, _) {
                        final current = _controller ?? controller;
                        return StreamBuilder(
                          key: ObjectKey(current),
                          stream: current.changes,
                          initialData: current.state,
                          builder: (context, snapshot) =>
                              _source(snapshot.data!, focusNode: focus),
                        );
                      },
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
      final digit = math
          .min(target, math.min(box.maxWidth * 0.38, box.maxHeight * 0.3))
          .clamp(34.0, 480.0);
      final weight = theme.number('regions.coordinate.weight');
      final compact =
          box.maxWidth < 580 || MediaQuery.textScalerOf(context).scale(15) > 20;
      final overlayCoordinate =
          stageScale != null &&
          bounded &&
          (_controller?.previewFrame ?? state.frame)?.request.context.view.id ==
              'orbit';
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
          Padding(
            padding: EdgeInsets.only(
              top: body,
              left: leftInset,
              right: rightInset,
            ),
            child: compact
                ? Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      axisLabel,
                      TextButton(
                        key: _viewAnchor,
                        onPressed: () => _viewMenu(context, null),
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
          if (!overlayCoordinate)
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
            child: overlayCoordinate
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
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(children: controls),
              _scrubber(step),
            ],
          )
        : Row(
            children: [
              ...controls,
              Expanded(child: _scrubber(step)),
            ],
          );
  }

  Widget _canvas(WorkbenchState state, bool bounded) => ColoredBox(
    color: _palette.ground,
    child: OrbitInstrument(
      palette: _palette,
      frame: _controller?.previewFrame ?? state.frame,
      paths: _traceResult.paths,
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
      onInspect: () => unawaited(
        _send(
          InspectReading('Inspected ${_siteStudy?.readingQuery ?? 'height'}'),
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

  Widget _trail(WorkbenchState state) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onSecondaryTapDown: (details) => _share(details.globalPosition),
    onLongPressStart: (details) => _share(details.globalPosition),
    child: TrailView(
      state: state,
      reduceMotion: _reduceMotion,
      onAction: (action) {
        if (action is ReturnToTrail) setState(_stop);
        unawaited(_send(action));
      },
    ),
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
              ('Open trail…', _StudyCommand.openTrail),
              ('Share…', _StudyCommand.share),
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
