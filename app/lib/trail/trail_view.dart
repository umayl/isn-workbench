import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../contracts/workbench.dart';
import 'trail_graph.dart';
import 'trail_impact.dart';

/// Glyph that tells node kinds apart without colour.
String trailGlyph(TrailKind kind) => switch (kind) {
  TrailKind.initial => '○',
  TrailKind.modelEdit => '●',
  TrailKind.revertingEdit => '↶',
  TrailKind.observation => '◇',
};

String trailKindName(TrailKind kind) => switch (kind) {
  TrailKind.initial => 'Start',
  TrailKind.modelEdit => 'Model edit',
  TrailKind.revertingEdit => 'Undo (model edit)',
  TrailKind.observation => 'Observation',
};

/// "◇ 06 View: ◠ Orbit": glyph, two-digit append number, the node's words.
String trailNodeTitle(TrailGraph graph, TrailNode node) =>
    '${trailGlyph(node.kind)} ${graph.ordinal(node.id).toString().padLeft(2, '0')} '
    '${node.label}';

/// Where a node came from: its kind, model revision, view, coordinate, the
/// ranges it touched, what it reverts and pinned origins.
String trailProvenance(TrailGraph graph, TrailNode node) {
  final (:model, :view, :coordinate) = node.context;
  final parts = <String>[
    trailKindName(node.kind),
    'revision ${model.id}',
    view.label,
    'at ${coordinate.display}',
  ];
  if (node.reverts case final reverted?) {
    final target = graph.nodes[reverted];
    parts.add(
      target == null
          ? 'reverts $reverted'
          : 'reverts ${graph.ordinal(reverted).toString().padLeft(2, '0')} '
                '${target.label}',
    );
  }
  if (node.touched.isNotEmpty) {
    parts.add(
      'touched ${node.touched.map((r) => '${r.document} ${r.start}–${r.end}').join(', ')}',
    );
  }
  if (view.origin case final origin?) parts.add('view from ${_origin(origin)}');
  for (final artifact in model.imports) {
    parts.add('${artifact.destination.name} from ${_origin(artifact)}');
  }
  if (model.inputs.isNotEmpty) {
    parts.add(
      'inputs ${model.inputs.entries.map((e) => '${e.key} = ${e.value}').join(', ')}',
    );
  }
  return parts.join(' · ');
}

String _origin(ImportArtifact artifact) => switch (artifact.source) {
  PinnedRepositoryFile(
    :final owner,
    :final repository,
    :final path,
    :final sha,
  ) =>
    '$owner/$repository/$path@${sha.length > 7 ? sha.substring(0, 7) : sha}',
  LocalImportFile(:final name) => 'local copy of $name',
};

/// The trail: every decision in the study, reachable and returnable.
///
/// One quiet line at rest. Focus or pointing at a step shows its provenance
/// and what returning there would change; only Enter, double-click or
/// "Return here" commits, as a [ReturnToTrail] action.
///
/// Keys: ←/→ steps, Home/End ends, ↑/↓ other branches at a fork,
/// Enter/Space return, Esc back to the current step.
class TrailView extends StatefulWidget {
  const TrailView({
    super.key,
    required this.state,
    required this.onAction,
    this.reduceMotion,
    this.documentOf = revisionDocument,
    this.focusNode,
  });

  final WorkbenchState state;
  final ValueChanged<WorkbenchAction> onAction;

  /// Null follows the platform's reduce-motion setting.
  final bool? reduceMotion;
  final ModelDocument documentOf;
  final FocusNode? focusNode;

  @override
  State<TrailView> createState() => _TrailViewState();
}

enum _Place { current, earlier, ahead, aside }

const _draftId = '\u0000draft';

/// Height of the trail's line; the detail floats above it.
const trailLineHeight = 30.0;

class _TrailViewState extends State<TrailView> {
  final _prefer = <TrailId, TrailId>{};
  TrailId? _anchor;
  final _keys = <TrailId, GlobalKey>{};
  final _pendingTaps = <TrailId, FocusNode?>{};
  final _scroll = ScrollController();
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  FocusNode? _ownFocus;
  TrailId? _focused;
  TrailId? _hovered;
  bool _hasFocus = false;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());
  TrailGraph get _graph => widget.state.trail;

  bool get _reduceMotion =>
      widget.reduceMotion ??
      MediaQuery.maybeDisableAnimationsOf(context) ??
      false;

  bool get _hasDraft =>
      widget.state.draft.source != widget.state.displayed.model.source;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _portal.show();
    });
  }

  @override
  void didUpdateWidget(TrailView old) {
    super.didUpdateWidget(old);
    final graph = _graph;
    if (old.state.trail.cursor != graph.cursor) {
      _pendingTaps.clear();
      _focused = graph.cursor;
      _anchor = null;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _reveal(graph.cursor),
      );
    }
    if (_focused != null &&
        _focused != _draftId &&
        !graph.nodes.containsKey(_focused)) {
      _focused = graph.cursor;
    }
    if (_focused == _draftId && !_hasDraft) _focused = graph.cursor;
  }

  @override
  void dispose() {
    _ownFocus?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The line through the cursor, or through a branch chosen with ↑/↓.
  List<TrailNode> get _line {
    final anchor = _anchor;
    return _graph.line(
      anchor != null && _graph.nodes.containsKey(anchor)
          ? anchor
          : _graph.cursor,
      prefer: _prefer,
    );
  }

  _Place _placeOf(TrailId id) {
    final graph = _graph;
    if (id == graph.cursor) return _Place.current;
    if (graph.isAncestor(id, graph.cursor)) return _Place.earlier;
    if (graph.isAncestor(graph.cursor, id)) return _Place.ahead;
    return _Place.aside;
  }

  /// The line as shown: steps, with the draft placed right after the cursor.
  List<TrailId> get _stops {
    final ids = [for (final node in _line) node.id];
    final at = ids.indexOf(_graph.cursor);
    if (_hasDraft && at >= 0) ids.insert(at + 1, _draftId);
    return ids;
  }

  void _move(int by) {
    final stops = _stops;
    final at = stops.indexOf(_focused ?? _graph.cursor);
    final next = (at + by).clamp(0, stops.length - 1);
    _focusOn(stops[next]);
  }

  void _focusOn(TrailId id) {
    setState(() => _focused = id);
    _reveal(id);
  }

  void _reveal(TrailId id) {
    final target = _keys[id]?.currentContext;
    if (target == null || !mounted) return;
    Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: _reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
    );
  }

  /// ↑/↓ at a node with siblings shows the previous or next branch.
  void _switchBranch(int by) {
    final id = _focused;
    if (id == null || id == _draftId) return;
    final parent = _graph.nodes[id]?.parent;
    if (parent == null) return;
    final siblings = _graph.childrenOf(parent);
    if (siblings.length < 2) return;
    final at = siblings.indexWhere((node) => node.id == id);
    final next = siblings[(at + by) % siblings.length];
    setState(() {
      _prefer[parent] = next.id;
      _anchor = _graph.isAncestor(next.id, _graph.cursor) ? null : next.id;
    });
    _focusOn(next.id);
  }

  void _return(TrailId id) {
    if (id == _draftId || id == _graph.cursor) return;
    // A single tap is deferred while Flutter waits for a possible double tap.
    _pendingTaps.clear();
    widget.onAction(ReturnToTrail(id));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _move(-1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _move(1);
    } else if (key == LogicalKeyboardKey.home) {
      _focusOn(_stops.first);
    } else if (key == LogicalKeyboardKey.end) {
      _focusOn(_stops.last);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _switchBranch(-1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _switchBranch(1);
    } else if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.space)) {
      _return(_focused ?? _graph.cursor);
    } else if (event is KeyDownEvent && key == LogicalKeyboardKey.escape) {
      if (_focused == _graph.cursor || _focused == null) {
        return KeyEventResult.ignored;
      }
      setState(() => _anchor = null);
      _focusOn(_graph.cursor);
    } else {
      return KeyEventResult.ignored;
    }
    _pendingTaps.clear();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style.copyWith(
      fontSize: 12,
      height: 1.4,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: scheme.secondary,
    );
    final graph = _graph;
    final line = _line;
    var separated = false;
    final detailId = _hovered ?? (_hasFocus ? _focused : null);
    final children = <Widget>[];
    for (final (index, node) in line.indexed) {
      final place = _placeOf(node.id);
      if (!separated && (place == _Place.ahead || place == _Place.aside)) {
        separated = true;
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              place == _Place.ahead ? '│ ahead' : '│ other branch',
              style: base,
            ),
          ),
        );
      } else if (index > 0) {
        children.add(_Connector(color: scheme.secondary));
      }
      children.add(
        _stop(
          node.id,
          trailNodeTitle(graph, node),
          semantics: _semantics(node, place),
          current: place == _Place.current,
          ahead: place == _Place.ahead || place == _Place.aside,
          base: base,
          scheme: scheme,
        ),
      );
      final siblings = node.parent == null
          ? const <TrailNode>[]
          : graph.childrenOf(node.parent!);
      if (siblings.length > 1) {
        final at = siblings.indexWhere((s) => s.id == node.id) + 1;
        children.add(
          Tooltip(
            message: 'Branch $at of ${siblings.length} · ↑/↓ to switch',
            child: GestureDetector(
              onTap: () {
                _focused = node.id;
                _switchBranch(1);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text('⑂ $at/${siblings.length}', style: base),
              ),
            ),
          ),
        );
      }
      if (node.id == graph.cursor) {
        if (_hasDraft) {
          children.add(_Connector(color: scheme.secondary, dashed: true));
          children.add(
            _stop(
              _draftId,
              _draftTitle(),
              semantics: 'Draft, not on the trail yet. ${_draftTitle()}',
              current: false,
              ahead: false,
              draft: true,
              base: base,
              scheme: scheme,
            ),
          );
        }
      }
    }
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      onFocusChange: (focused) => setState(() {
        _hasFocus = focused;
        if (focused) _focused ??= graph.cursor;
      }),
      child: Semantics(
        container: true,
        label: 'Trail, ${graph.nodes.length} steps',
        hint: 'Left and right move between steps; up and down switch branches; Enter returns',
        child: DefaultTextStyle(
          style: base,
          child: LayoutBuilder(
            builder: (context, constraints) => CompositedTransformTarget(
              link: _link,
              child: OverlayPortal(
                controller: _portal,
                // The detail floats above the line, so showing it never
                // shifts the layout around the trail.
                overlayChildBuilder: (_) => detailId == null
                    ? const SizedBox.shrink()
                    : CompositedTransformFollower(
                        link: _link,
                        targetAnchor: Alignment.topLeft,
                        followerAnchor: Alignment.bottomLeft,
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: SizedBox(
                            width: constraints.maxWidth.isFinite
                                ? constraints.maxWidth
                                : 480,
                            child: DefaultTextStyle(
                              style: base,
                              child: _detail(detailId, base, scheme),
                            ),
                          ),
                        ),
                      ),
                child: SizedBox(
                  height: trailLineHeight,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    child: Row(children: children),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _draftTitle() {
    final errors = widget.state.draft.diagnostics
        .where((d) => d.severity == DiagnosticSeverity.error)
        .length;
    return switch (errors) {
      0 => '✎ Draft',
      1 => '✎ Draft · 1 error',
      _ => '✎ Draft · $errors errors',
    };
  }

  String _semantics(TrailNode node, _Place place) {
    final where = switch (place) {
      _Place.current => 'current step',
      _Place.earlier => 'earlier step',
      _Place.ahead => 'ahead of the current step',
      _Place.aside => 'on another branch',
    };
    return 'Step ${_graph.ordinal(node.id)}, ${trailKindName(node.kind)}: '
        '${node.label}, $where';
  }

  Widget _stop(
    TrailId id,
    String title, {
    required String semantics,
    required bool current,
    required bool ahead,
    bool draft = false,
    required TextStyle base,
    required ColorScheme scheme,
  }) {
    final focused = _hasFocus && _focused == id;
    final ink = current || draft ? scheme.onSurface : scheme.secondary;
    final key = _keys.putIfAbsent(id, GlobalKey.new);
    return MouseRegion(
      key: key,
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = id),
      onExit: (_) =>
          setState(() => _hovered = _hovered == id ? null : _hovered),
      child: Listener(
        onPointerDown: (_) {
          _pendingTaps.removeWhere((pendingId, _) => pendingId != id);
          _pendingTaps[id] = FocusManager.instance.primaryFocus;
        },
        onPointerCancel: (_) => _pendingTaps.remove(id),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!_pendingTaps.containsKey(id)) return;
            final beforeTap = _pendingTaps.remove(id);
            final focused = FocusManager.instance.primaryFocus;
            if (focused != beforeTap && !_focus.hasFocus) {
              return;
            }
            _focus.requestFocus();
            _focusOn(id);
          },
          onTapCancel: () => _pendingTaps.remove(id),
          onDoubleTap: () => _return(id),
          child: Semantics(
            button: !current && !draft,
            selected: current,
            focused: focused,
            label: semantics,
            onTap: current || draft ? null : () => _return(id),
            excludeSemantics: true,
            child: Container(
              constraints: const BoxConstraints(minHeight: 26),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: current
                    ? scheme.onSurface.withValues(alpha: 0.08)
                    : null,
                border: Border.all(
                  color: focused ? scheme.onSurface : const Color(0x00000000),
                  width: 1,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                title,
                maxLines: 1,
                style: base.copyWith(
                  color: draft && widget.state.draft.diagnostics.isNotEmpty
                      ? scheme.error
                      : ink,
                  decoration: current ? TextDecoration.underline : null,
                  decorationColor: scheme.onSurface,
                  fontStyle: ahead ? FontStyle.italic : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _detail(TrailId id, TextStyle base, ColorScheme scheme) {
    final state = widget.state;
    final graph = _graph;
    final String what;
    final String impact;
    if (id == _draftId) {
      what = 'Draft from revision ${state.draft.base}, not on the trail';
      impact = state.draft.diagnostics.isNotEmpty
          ? 'Showing revision ${state.displayed.model.id} until it reads'
          : 'If it reads: ${draftImpact(state.draft, displayed: state.displayed, frame: state.frame, documentOf: widget.documentOf).describe()}';
    } else {
      final node = graph.nodes[id];
      if (node == null) return const SizedBox.shrink();
      what = trailProvenance(graph, node);
      if (id == graph.cursor) {
        final undo = graph.undoTarget;
        impact = undo == null
            ? 'Current step · nothing to undo'
            : 'Current step · Undo adds a step reverting '
                  '${graph.ordinal(undo.id).toString().padLeft(2, '0')} ${undo.label}';
      } else {
        final change = returnImpact(
          graph,
          id,
          displayed: state.displayed,
          frame: state.frame,
          documentOf: widget.documentOf,
        );
        final kept = change.laterSteps;
        impact =
            'Return here: ${change.describe()}'
            '${kept == 0 ? '' : ' · ${kept == 1 ? '1 later step stays' : '$kept later steps stay'}'}';
      }
    }
    final canReturn = id != _draftId && id != graph.cursor;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border.all(color: scheme.secondary.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(impact, style: base.copyWith(color: scheme.onSurface)),
                  Text(what, style: base),
                ],
              ),
            ),
            if (canReturn)
              TextButton(
                onPressed: () => _return(id),
                style: TextButton.styleFrom(
                  foregroundColor: scheme.onSurface,
                  textStyle: base,
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Return here ⏎'),
              ),
          ],
        ),
      ),
    );
  }
}

class _Connector extends StatelessWidget {
  const _Connector({required this.color, this.dashed = false});

  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Text(dashed ? '┄' : '─', style: TextStyle(color: color)),
  );
}
