import 'dart:async';

import '../contracts/workbench.dart';
import '../intake/intake_service.dart';
import '../trail/trail_graph.dart' show sameContent, sameModel;

final class WorkbenchController implements WorkbenchSession {
  WorkbenchController._(
    this._engine,
    this._store,
    this._editPause,
    this._trail,
    this._displayed,
    this._intake,
  ) : _selected = _displayed.coordinate,
      _draft = (
        base: _displayed.model.id,
        generation: 0,
        source: _displayed.model.source,
        diagnostics: const [],
      ),
      _revision = _trail.nodes.values
          .map((node) => node.context.model.id)
          .reduce((a, b) => a > b ? a : b);

  static Future<WorkbenchController> open({
    required StudyEngine engine,
    required TrailStore trail,
    required TrailContext initial,
    IntakeService? intake,
    String initialLabel = 'Opened study',
    Duration editPause = const Duration(milliseconds: 250),
  }) async {
    final study = initial.model.study;
    var graph = await trail.restore(study);
    if (graph == null) {
      final root = (
        id: '1',
        parent: null,
        kind: TrailKind.initial,
        context: initial,
        reverts: null,
        label: initialLabel,
        touched: const <SourceRange>[],
      );
      await trail.append(study, root);
      graph = (cursor: root.id, nodes: Map.unmodifiable({root.id: root}));
    } else {
      graph = (cursor: graph.cursor, nodes: Map.unmodifiable(graph.nodes));
    }
    final context = graph.nodes[graph.cursor]!.context;
    final controller = WorkbenchController._(
      engine,
      trail,
      editPause,
      graph,
      context,
      intake,
    );
    controller._frame = await controller._read(context);
    return controller;
  }

  final StudyEngine _engine;
  final TrailStore _store;
  final Duration _editPause;
  final IntakeService? _intake;
  final _changes = StreamController<WorkbenchState>.broadcast();
  Future<void> _writes = Future.value();
  TrailGraph _trail;
  TrailContext _displayed;
  AxisCoordinate _selected;
  Draft _draft;
  ReadFrame? _frame;
  ViewState? _preview;
  ReadFrame? _previewFrame;
  OrbitOffer? _orbitOffer;
  Set<SourceRange>? _affected;
  int _revision;
  int _ticket = 0;
  int _scrub = 0;
  bool _closed = false;

  @override
  WorkbenchState get state => (
    displayed: _displayed,
    draft: _draft,
    selected: _selected,
    frame: _frame,
    trail: _trail,
    staleMarks: _staleMarks(),
    preview: _preview,
    orbitOffer: _orbitOffer,
  );

  ReadFrame? get previewFrame => _previewFrame;

  void offerOrbitBindings(OrbitOffer offer) {
    if (offer.revision != _displayed.model.id) return;
    _orbitOffer = offer;
    _emit();
  }

  @override
  Stream<WorkbenchState> get changes => _changes.stream;

  @override
  Future<void> dispatch(WorkbenchAction action) {
    if (_closed) return Future.error(StateError('Closed workbench'));
    return switch (action) {
      EditSource(:final source) => _edit(source),
      ScrubTo(:final coordinate) => _scrubTo(coordinate),
      UndoModelEdit() => _write(_undo),
      ReturnToTrail(:final node) => _write(() => _returnTo(node)),
      InspectReading(:final label, :final touched) => _write(
        () =>
            _append(TrailKind.observation, _displayed, label, touched: touched),
      ),
      PreviewView(:final view) => _write(() => _previewView(view)),
      ChooseView(:final view) => _write(() => _chooseView(view)),
      AcceptOrbitBindings(:final offer) => _write(() => _acceptOrbit(offer)),
      ApplyImport(:final preview) => _write(() => _applyImport(preview)),
      ApplySolver(:final preview) => _write(() => _applySolver(preview)),
    };
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _writes;
    await _changes.close();
  }

  /// Apply a preview only while the context whose readings were shown is current.
  Future<void> applyImportAt(ImportPreview preview, TrailContext expected) =>
      _write(() => _applyImport(preview, expected: expected));

  bool _isCurrent(TrailContext context) =>
      sameModel(context.model, _displayed.model) &&
      context.view == _displayed.view &&
      context.coordinate.key == _selected.key;

  Set<String> _staleMarks() {
    final affected = _affected;
    if (affected == null || affected.isEmpty) return const {};
    return Set.unmodifiable({
      for (final mark in _frame?.marks ?? const <SceneMark>[])
        if (mark.provenance.dependencies?.any(
              (range) => affected.any(
                (edit) =>
                    edit.document == range.document &&
                    edit.start < range.end &&
                    range.start < edit.end,
              ),
            ) ??
            false)
          mark.id,
    });
  }

  void _emit() {
    if (!_closed) _changes.add(state);
  }

  Future<void> _write(Future<void> Function() work) {
    final done = _writes.then((_) {
      if (!_closed) return work();
    });
    _writes = done.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return done;
  }

  Future<ReadFrame> _read(TrailContext context) async {
    final request = (ticket: ++_ticket, context: context);
    final result = await _engine.read(request);
    if (result.request != request) throw StateError('Mismatched read frame');
    return result;
  }

  Future<void> _scrubTo(AxisCoordinate coordinate) async {
    final scrub = ++_scrub;
    final previous = _displayed;
    _selected = coordinate;
    _emit();
    final context = (
      model: previous.model,
      view: previous.view,
      coordinate: coordinate,
    );
    bool superseded() =>
        _closed ||
        scrub != _scrub ||
        _displayed.model != previous.model ||
        _displayed.view != previous.view;
    try {
      final result = await _read(context);
      if (superseded()) return;
      _displayed = context;
      _frame = result;
      _emit();
    } catch (_) {
      if (!superseded()) rethrow;
    }
  }

  Future<void> _previewView(ViewState? view) async {
    _preview = view;
    _previewFrame = null;
    if (view == null) _orbitOffer = null;
    _emit();
    if (view == null) return;
    final context = (
      model: _displayed.model,
      view: view,
      coordinate: _selected,
    );
    _previewFrame = await _read(context);
    _emit();
    final intake = _intake;
    if (intake == null || _preview != view) return;
    final offer = await intake.offerOrbit(context, seen: [_previewFrame!]);
    if (_closed || _preview != view || _displayed.model != context.model) {
      return;
    }
    _orbitOffer = offer != null && offer.view == view.id ? offer : null;
    _emit();
  }

  Future<void> _applyImport(
    ImportPreview preview, {
    TrailContext? expected,
  }) async {
    final base = _displayed.model;
    if (expected != null && !_isCurrent(expected)) {
      throw StateError('The preview is stale; preview it again');
    }
    if (_draft.source != base.source) {
      throw StateError(
        'Finish or discard the source draft before applying an import',
      );
    }
    if (preview.base != base.id) {
      throw StateError(
        preview.base == null
            ? 'This import does not change the study'
            : 'This import was previewed for another revision',
      );
    }
    if (_hasErrors(preview.diagnostics)) {
      throw StateError('This import has errors');
    }
    final artifact = preview.artifact;
    final name = _documentName(artifact.source);
    if (artifact.destination == ImportDestination.view) {
      await _chooseView((
        id: name,
        label: name,
        source: artifact.content,
        query: _displayed.view.query,
        origin: artifact,
        spread: null,
        acceptedBindings: null,
      ));
      return;
    }
    final imports = CoreIntakeService.appliedImports(base, preview);
    if (identical(imports, base.imports) ||
        (imports.length == base.imports.length &&
            imports.asMap().entries.every(
              (entry) => identical(entry.value, base.imports[entry.key]),
            ))) {
      throw StateError('This exact import is already in the study');
    }
    final cursor = _trail.cursor;
    await _publishModel(
      (
        study: base.study,
        id: ++_revision,
        source: base.source,
        inputs: base.inputs,
        imports: imports,
      ),
      TrailKind.modelEdit,
      'Imported $name',
      _draft.generation,
      requireCurrent: expected == null ? null : () => _isCurrent(expected),
    );
    if (_trail.cursor == cursor) {
      throw StateError('The draft changed before the import could be applied');
    }
  }

  Future<void> _applySolver(SolverPreview preview) async {
    final base = _displayed.model;
    final original = preview.request.context;
    if (!_isCurrent(original) || _draft.source != base.source) {
      throw StateError(
        'The study, view, coordinate or draft changed; preview again',
      );
    }
    if (_hasErrors(preview.diagnostics)) {
      throw StateError('This solver preview has errors');
    }
    if (sameContent(base, preview.after.request.context.model)) {
      throw StateError('This solver would not change the study');
    }
    final cursor = _trail.cursor;
    await _publishModel(
      (
        study: base.study,
        id: ++_revision,
        source: preview.proposedSource,
        inputs: base.inputs,
        imports: preview.after.request.context.model.imports,
      ),
      TrailKind.modelEdit,
      'Solved with ${_documentName(preview.request.solver.source)}',
      _draft.generation,
      requireCurrent: () => _isCurrent(original),
    );
    if (_trail.cursor == cursor) {
      throw StateError('The draft changed before the solver could be applied');
    }
  }

  static String _documentName(ImportSource source) => switch (source) {
    PinnedRepositoryFile(:final path) => path.split('/').last,
    LocalImportFile(:final name) => name,
  };

  Future<void> _chooseView(ViewState view) async {
    if (view == _displayed.view) {
      await _previewView(null);
      return;
    }
    ++_scrub;
    final context = (
      model: _displayed.model,
      view: view,
      coordinate: _selected,
    );
    final result = await _read(context);
    await _append(TrailKind.observation, context, view.label, notify: false);
    _displayed = context;
    _frame = result;
    _preview = null;
    _previewFrame = null;
    _orbitOffer = null;
    _emit();
  }

  Future<void> _acceptOrbit(String id) async {
    final offer = _orbitOffer;
    final view = _preview;
    if (offer == null ||
        view == null ||
        offer.id != id ||
        offer.view != view.id ||
        offer.revision != _displayed.model.id) {
      throw StateError('This Orbit offer is no longer current');
    }
    await _chooseView((
      id: view.id,
      label: view.label,
      source: view.source,
      query: view.query,
      origin: view.origin,
      spread: null,
      acceptedBindings: offer,
    ));
  }

  Future<void> _edit(String source) async {
    final generation = _draft.generation + 1;
    _draft = (
      base: _displayed.model.id,
      generation: generation,
      source: source,
      diagnostics: const [],
    );
    _affected = null;
    _emit();
    await Future<void>.delayed(_editPause);
    if (_closed || generation != _draft.generation) return;
    await _write(() async {
      if (generation != _draft.generation) return;
      final base = _displayed.model;
      final draft = (
        base: base.id,
        generation: generation,
        source: source,
        diagnostics: const <StudyDiagnostic>[],
      );
      final check = await _engine.validate(base, draft);
      if (_closed ||
          generation != _draft.generation ||
          generation != check.generation) {
        return;
      }
      if (_hasErrors(check.diagnostics)) {
        _draft = (
          base: base.id,
          generation: generation,
          source: source,
          diagnostics: List.unmodifiable(check.diagnostics),
        );
        _affected = check.affected;
        _emit();
      } else if (source != base.source) {
        final model = (
          study: base.study,
          id: ++_revision,
          source: source,
          inputs: base.inputs,
          imports: base.imports,
        );
        await _publishModel(
          model,
          TrailKind.modelEdit,
          'Edited source',
          generation,
        );
      }
    });
  }

  bool _hasErrors(List<StudyDiagnostic> diagnostics) =>
      diagnostics.any((d) => d.severity == DiagnosticSeverity.error);

  Future<void> _publishModel(
    ModelRevision model,
    TrailKind kind,
    String label,
    int generation, {
    TrailId? reverts,
    bool Function()? requireCurrent,
  }) async {
    while (!_closed && generation == _draft.generation) {
      final context = (
        model: model,
        view: _displayed.view,
        coordinate: _selected,
      );
      final ReadFrame result;
      try {
        result = await _read(context);
      } catch (_) {
        if (_closed || generation != _draft.generation) return;
        if (context.coordinate.key != _selected.key) continue;
        if (requireCurrent != null && !requireCurrent()) {
          throw StateError('The preview is stale; preview it again');
        }
        rethrow;
      }
      if (_closed || generation != _draft.generation) return;
      if (context.coordinate.key != _selected.key) continue;
      await _append(kind, context, label, reverts: reverts, notify: false);
      _displayed = context;
      _frame = result;
      _preview = null;
      _previewFrame = null;
      _orbitOffer = null;
      if (generation == _draft.generation) _restoreDraft(model);
      _emit();
      if (_selected.key != context.coordinate.key) await _scrubTo(_selected);
      return;
    }
  }

  Future<void> _undo() async {
    final reverted = <TrailId>{};
    for (TrailId? id = _trail.cursor; id != null;) {
      final node = _trail.nodes[id]!;
      id = node.parent;
      if (node.reverts case final target?) reverted.add(target);
      if (node.kind != TrailKind.modelEdit || reverted.contains(node.id)) {
        continue;
      }
      final before = _trail.nodes[node.parent]!.context.model;
      final model = (
        study: before.study,
        id: ++_revision,
        source: before.source,
        inputs: before.inputs,
        imports: before.imports,
      );
      await _publishModel(
        model,
        TrailKind.revertingEdit,
        'Undid ${node.label.toLowerCase()}',
        _draft.generation,
        reverts: node.id,
      );
      return;
    }
  }

  Future<void> _returnTo(TrailId id) async {
    final node = _trail.nodes[id];
    if (node == null) {
      throw ArgumentError.value(id, 'node', 'Unknown trail node');
    }
    ++_scrub;
    final result = await _read(node.context);
    await _store.moveCursor(node.context.model.study, id);
    ++_scrub;
    _trail = (cursor: id, nodes: _trail.nodes);
    _selected = node.context.coordinate;
    _displayed = node.context;
    _frame = result;
    _preview = null;
    _previewFrame = null;
    _orbitOffer = null;
    _restoreDraft(node.context.model);
    _emit();
  }

  void _restoreDraft(ModelRevision model) {
    _draft = (
      base: model.id,
      generation: _draft.generation + 1,
      source: model.source,
      diagnostics: const [],
    );
    _affected = null;
  }

  Future<void> _append(
    TrailKind kind,
    TrailContext context,
    String label, {
    TrailId? reverts,
    List<SourceRange> touched = const [],
    bool notify = true,
  }) async {
    final node = (
      id: '${_trail.nodes.length + 1}',
      parent: _trail.cursor,
      kind: kind,
      context: context,
      reverts: reverts,
      label: label,
      touched: List<SourceRange>.unmodifiable(touched),
    );
    await _store.append(context.model.study, node);
    _trail = (
      cursor: node.id,
      nodes: Map.unmodifiable({..._trail.nodes, node.id: node}),
    );
    if (notify) _emit();
  }
}
