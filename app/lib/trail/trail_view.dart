import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart' show GestureBinding, PointerRemovedEvent;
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
    this.scrubPreview,
  });

  final WorkbenchState state;
  final ValueChanged<WorkbenchAction> onAction;

  /// Null follows the platform's reduce-motion setting.
  final bool? reduceMotion;
  final ModelDocument documentOf;
  final FocusNode? focusNode;

  /// A gesture in progress, not a recorded trail step.
  final ({String from, String to})? scrubPreview;

  @override
  State<TrailView> createState() => _TrailViewState();
}

enum _Place { current, earlier, ahead, aside }

const _draftId = '\u0000draft';

class _TrailViewState extends State<TrailView>
    with SingleTickerProviderStateMixin {
  final _prefer = <TrailId, TrailId>{};
  TrailId? _anchor;
  final _keys = <TrailId, GlobalKey>{};
  final _pendingTaps = <TrailId, FocusNode?>{};
  final _scroll = ScrollController();
  final _trailTarget = GlobalKey();
  final _previewKey = GlobalKey();
  final _detailCardKey = GlobalKey();
  final _detailActionKey = GlobalKey();
  final _link = LayerLink();
  final _portal = OverlayPortalController();
  late final AnimationController _detailMotion;
  late final CurvedAnimation _detailProgress;
  late final Animation<Offset> _detailOffset;
  FocusNode? _ownFocus;
  TrailId? _focused;
  TrailId? _hovered;
  TrailId? _detailId;
  Timer? _detailLeave;
  TrailId? _transitId;
  bool _hasFocus = false;
  bool _detailHovered = false;
  bool _preferFocusedDetail = false;
  Offset? _pointerPosition;
  Offset? _previousPointerPosition;
  double? _detailAnchorX;
  int? _pointerDevice;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());
  TrailGraph get _graph => widget.state.trail;

  bool get _reduceMotion =>
      widget.reduceMotion ??
      MediaQuery.maybeDisableAnimationsOf(context) ??
      false;

  bool get _hasDraft =>
      widget.state.draft.source != widget.state.displayed.model.source;

  TrailId? get _pointerDetail =>
      _hovered ?? (_detailHovered ? _detailId : null);

  TrailId? get _detailTarget => _preferFocusedDetail && _hasFocus
      ? _focused
      : _pointerDetail ??
            (_detailLeave?.isActive == true || _transitId != null
                ? null
                : (_hasFocus ? _focused : null));

  @override
  void initState() {
    super.initState();
    _detailMotion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 120),
    );
    _detailProgress = CurvedAnimation(
      parent: _detailMotion,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _detailOffset = Tween<Offset>(
      begin: const Offset(0, 0.08),
      end: Offset.zero,
    ).animate(_detailProgress);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_trackPointer);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _portal.show();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_reduceMotion) return;
    if (_transitId == null) _detailId = _detailTarget;
    _detailMotion
      ..stop()
      ..value = _detailId == null ? 0 : 1;
  }

  @override
  void didUpdateWidget(TrailView old) {
    super.didUpdateWidget(old);
    final graph = _graph;
    final cursorChanged = old.state.trail.cursor != graph.cursor;
    bool visible(({String from, String to})? preview) =>
        preview != null && preview.from != preview.to;
    if (!visible(old.scrubPreview) && visible(widget.scrubPreview)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealContext(_previewKey.currentContext, alignment: 0),
      );
    } else if (visible(old.scrubPreview) && !visible(widget.scrubPreview)) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _reveal(graph.cursor),
      );
    }
    if (cursorChanged) {
      _pendingTaps.clear();
      _focused = graph.cursor;
      _anchor = null;
      _transitId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _reveal(graph.cursor);
        _retargetDetail(_detailTarget, force: true);
      });
    }
    if (_focused != null &&
        _focused != _draftId &&
        !graph.nodes.containsKey(_focused)) {
      _focused = graph.cursor;
    }
    if (_focused == _draftId && !_hasDraft) _focused = graph.cursor;
    if (!cursorChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_detailTarget != null ||
                (_detailLeave?.isActive != true && _transitId == null))) {
          _retargetDetail(_detailTarget);
        }
      });
    }
  }

  @override
  void dispose() {
    _ownFocus?.dispose();
    _scroll.dispose();
    _detailLeave?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_trackPointer);
    _detailProgress.dispose();
    _detailMotion.dispose();
    super.dispose();
  }

  void _setHovered(TrailId? id) {
    if (_hovered == id) return;
    setState(() => _hovered = id);
    _retargetPointerDetail();
  }

  void _setDetailHovered(bool hovered) {
    if (_detailHovered == hovered) return;
    setState(() {
      _detailHovered = hovered;
      if (hovered) _transitId = null;
    });
    _retargetPointerDetail();
  }

  void _retargetPointerDetail() {
    _detailLeave?.cancel();
    if (_transitId != null && !_detailHovered) return;
    final target = _preferFocusedDetail && _hasFocus
        ? _focused
        : _pointerDetail;
    if (target != null) {
      _retargetDetail(target);
      return;
    }
    if (_detailId == null) {
      _retargetDetail(_hasFocus ? _focused : null);
      return;
    }
    _detailLeave = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _retargetDetail(_detailTarget);
    });
  }

  void _trackPointer(PointerEvent event) {
    if (event is PointerRemovedEvent && event.device == _pointerDevice) {
      _pointerDevice = null;
      _pointerPosition = null;
      _previousPointerPosition = null;
      if (_transitId != null) {
        _transitId = null;
        _setHovered(null);
        _retargetPointerDetail();
      }
      return;
    }
    if (event is! PointerHoverEvent) return;
    final previous = _pointerPosition;
    _previousPointerPosition = previous;
    _pointerDevice = event.device;
    _pointerPosition = event.position;
    if (_hovered != null &&
        _transitId == null &&
        !_preferFocusedDetail &&
        _detailAnchorX != event.position.dx) {
      setState(() => _detailAnchorX = event.position.dx);
    }
    if (_preferFocusedDetail && event.delta != Offset.zero) {
      setState(() => _preferFocusedDetail = false);
      _retargetPointerDetail();
    }
    if (_transitId != null &&
        previous != null &&
        event.delta.distance >= 1 &&
        !_headingForDetail(previous, event.position)) {
      final transit = _transitId!;
      _transitId = null;
      final render = _keys[transit]?.currentContext?.findRenderObject();
      if (render is RenderBox &&
          render.hasSize &&
          (render.localToGlobal(Offset.zero) & render.size).contains(
            event.position,
          )) {
        _setHovered(transit);
      } else {
        _retargetDetail(_hasFocus ? _focused : null);
      }
    }
    if (previous == null ||
        _detailLeave?.isActive != true ||
        _pointerDetail != null) {
      return;
    }
    final delta = _detailDistanceChange(previous, event.position);
    if (delta == null) return;
    if (delta < -0.5) {
      _retargetPointerDetail();
    } else if (delta > 0.5) {
      _retargetDetail(_hasFocus ? _focused : null);
    }
  }

  double? _detailDistanceChange(Offset from, Offset to) {
    final render = _detailCardKey.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    final rect = render.localToGlobal(Offset.zero) & render.size;
    double distance(Offset point) {
      final x = point.dx.clamp(rect.left, rect.right);
      final y = point.dy.clamp(rect.top, rect.bottom);
      return (point - Offset(x, y)).distance;
    }

    return distance(to) - distance(from);
  }

  bool _headingForDetail(Offset from, Offset to) {
    final delta = _detailDistanceChange(from, to);
    if (delta == null || delta >= -0.5) return false;
    final target =
        _detailActionKey.currentContext?.findRenderObject() ??
        _detailCardKey.currentContext?.findRenderObject();
    if (target is! RenderBox || !target.hasSize) return false;
    final center = target.localToGlobal(target.size.center(Offset.zero));
    final move = to - from;
    final toward = center - from;
    return move.dx * toward.dx + move.dy * toward.dy > 0;
  }

  Offset _pointerOrigin(PointerEvent event) {
    if (event.delta != Offset.zero) return event.position - event.delta;
    if (_pointerPosition != null && _pointerPosition != event.position) {
      return _pointerPosition!;
    }
    return _previousPointerPosition ?? event.position;
  }

  void _transitThrough(TrailId id) {
    _transitId = id;
    _detailLeave?.cancel();
  }

  void _enterStop(TrailId id, PointerEnterEvent event) {
    if ((_transitId != null ||
            _detailLeave?.isActive == true ||
            (_hovered != null && _hovered != id)) &&
        _headingForDetail(_pointerOrigin(event), event.position)) {
      _transitThrough(id);
      return;
    }
    _transitId = null;
    _detailAnchorX = event.position.dx;
    _setHovered(id);
  }

  void _retargetDetail(TrailId? target, {bool force = false}) {
    _detailLeave?.cancel();
    final changed = _detailId != target;
    if (target == null) {
      if (_detailId == null ||
          _detailMotion.status == AnimationStatus.reverse) {
        return;
      }
      if (_reduceMotion) {
        _detailMotion
          ..stop()
          ..value = 0;
        setState(() => _detailId = null);
        return;
      }
      _detailMotion.reverse().whenCompleteOrCancel(() {
        if (!mounted ||
            _detailTarget != null ||
            _detailMotion.status != AnimationStatus.dismissed) {
          return;
        }
        setState(() => _detailId = null);
      });
      return;
    }

    if (changed) setState(() => _detailId = target);
    if (_reduceMotion) {
      _detailMotion
        ..stop()
        ..value = 1;
      return;
    }
    if (_detailMotion.status == AnimationStatus.dismissed ||
        _detailMotion.status == AnimationStatus.reverse) {
      _detailMotion.forward();
    } else if ((changed || force) &&
        _detailMotion.status == AnimationStatus.completed) {
      _detailMotion.forward(from: 0.82);
    }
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
    setState(() {
      _focused = id;
      _preferFocusedDetail = true;
      _transitId = null;
      _detailAnchorX = null;
    });
    _reveal(id);
    _retargetDetail(id);
  }

  void _reveal(TrailId id) {
    _revealContext(_keys[id]?.currentContext);
  }

  void _revealContext(BuildContext? target, {double alignment = 0.5}) {
    if (target == null || !mounted) return;
    Scrollable.ensureVisible(
      target,
      alignment: alignment,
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

  void _focusBranch(TrailNode node) {
    final parent = node.parent;
    if (parent == null) return;
    setState(() {
      _prefer[parent] = node.id;
      _anchor = _graph.isAncestor(node.id, _graph.cursor) ? null : node.id;
      _focused = node.id;
      _preferFocusedDetail = true;
      _transitId = null;
      _detailAnchorX = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reveal(node.id);
      _retargetDetail(node.id);
    });
  }

  void _preview(TrailId id, TrailNode? branch) {
    _focus.requestFocus();
    if (branch == null) {
      _focusOn(id);
    } else {
      _focusBranch(branch);
    }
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
    final lineHeight = (MediaQuery.textScalerOf(context).scale(12) * 1.4)
        .ceilToDouble();
    final headerHeight = math.max(44.0, lineHeight * 2);
    final markerSize = math.max(
      18.0,
      MediaQuery.textScalerOf(context).scale(11) * 1.3,
    );
    final rowHeight = math.max(lineHeight, markerSize);
    final baseline =
        (headerHeight - lineHeight - rowHeight) / 2 +
        lineHeight +
        rowHeight / 2;
    final ordinalMeasure = TextPainter(
      text: TextSpan(
        text: graph.nodes.length.toString().padLeft(2, '0'),
        style: base.copyWith(fontStyle: FontStyle.italic),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final ordinalGutter = math.max(
      0.0,
      ordinalMeasure.width +
          MediaQuery.textScalerOf(context).scale(4) -
          markerSize / 2,
    );
    final children = <Widget>[SizedBox(width: ordinalGutter)];
    for (final (index, node) in line.indexed) {
      final place = _placeOf(node.id);
      if (index > 0) {
        children.add(
          _Connector(
            color: scheme.secondary,
            height: headerHeight,
            baseline: baseline,
          ),
        );
      }
      final next = index + 1 < line.length ? line[index + 1].id : null;
      final alternatives = graph
          .childrenOf(node.id)
          .where((child) => child.id != next)
          .toList();
      children.add(
        IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _stop(
                    node.id,
                    node.label,
                    glyph: trailGlyph(node.kind),
                    ordinal: graph.ordinal(node.id).toString().padLeft(2, '0'),
                    semantics: _semantics(node, place),
                    current: place == _Place.current,
                    ahead: place == _Place.ahead || place == _Place.aside,
                    height: headerHeight,
                    base: base,
                    scheme: scheme,
                  ),
                  Expanded(
                    child: _Connector(
                      color: scheme.secondary,
                      height: headerHeight,
                      baseline: baseline,
                      width: 0,
                    ),
                  ),
                ],
              ),
              if (alternatives.isNotEmpty)
                _branches(alternatives, headerHeight - baseline, base, scheme),
            ],
          ),
        ),
      );
      if (node.id == graph.cursor) {
        if (_hasDraft) {
          children.add(
            _Connector(
              color: scheme.secondary,
              height: headerHeight,
              baseline: baseline,
              dashed: true,
            ),
          );
          children.add(
            _stop(
              _draftId,
              _draftTitle(),
              glyph: '✎',
              semantics: 'Draft, not on the trail yet. ${_draftTitle()}',
              current: false,
              ahead: false,
              draft: true,
              height: headerHeight,
              base: base,
              scheme: scheme,
            ),
          );
        }
        final preview = widget.scrubPreview;
        children.add(
          _ScrubTrace(
            key: _previewKey,
            preview: preview != null && preview.from != preview.to
                ? preview
                : null,
            reduceMotion: _reduceMotion,
            height: headerHeight,
            baseline: baseline,
            markerSize: markerSize,
            base: base,
            color: scheme.secondary,
          ),
        );
      }
    }
    final preview = widget.scrubPreview;
    if (line.length == 1 &&
        !_hasDraft &&
        (preview == null || preview.from == preview.to)) {
      children.add(
        _Connector(
          color: scheme.secondary,
          height: headerHeight,
          baseline: baseline,
          width: 24,
        ),
      );
    }
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      onFocusChange: (focused) {
        setState(() {
          _hasFocus = focused;
          if (focused) _focused ??= graph.cursor;
        });
        _retargetDetail(_detailTarget);
      },
      child: Semantics(
        container: true,
        label: 'Trail, ${graph.nodes.length} steps',
        hint: 'Left and right move between steps; up and down switch branches; Enter returns',
        child: DefaultTextStyle(
          style: base,
          child: LayoutBuilder(
            builder: (context, constraints) => CompositedTransformTarget(
              key: _trailTarget,
              link: _link,
              child: OverlayPortal(
                controller: _portal,
                // The detail floats above the line, so showing it never
                // shifts the layout around the trail.
                overlayChildBuilder: (_) {
                  final id = _detailId;
                  if (id == null) return const SizedBox.shrink();
                  final width = constraints.maxWidth.isFinite
                      ? math.min(
                          constraints.maxWidth,
                          MediaQuery.textScalerOf(context).scale(12) * 35,
                        )
                      : 480.0;
                  final target =
                      _trailTarget.currentContext?.findRenderObject()
                          as RenderBox?;
                  final stop =
                      _keys[id]?.currentContext?.findRenderObject()
                          as RenderBox?;
                  final targetLeft = target?.localToGlobal(Offset.zero).dx ?? 0;
                  final anchor =
                      _detailAnchorX ??
                      (stop != null && stop.hasSize
                          ? stop.localToGlobal(Offset.zero).dx +
                                math.max(
                                      18.0,
                                      MediaQuery.textScalerOf(context)
                                              .scale(11) *
                                          1.3,
                                    ) /
                                    2
                          : targetLeft);
                  final viewportWidth = MediaQuery.sizeOf(context).width;
                  final maxLeft = math.max(0.0, viewportWidth - width);
                  final left = (anchor - width / 2).clamp(0.0, maxLeft);
                  return CompositedTransformFollower(
                    link: _link,
                    targetAnchor: Alignment.topLeft,
                    followerAnchor: Alignment.bottomLeft,
                    offset: Offset(left - targetLeft, 0),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: SizedBox(
                        width: width,
                        child: DefaultTextStyle(
                          style: base,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: math.max(
                                0,
                                (_trailTarget.currentContext?.findRenderObject()
                                            as RenderBox?)
                                        ?.localToGlobal(Offset.zero)
                                        .dy ??
                                    MediaQuery.sizeOf(context).height,
                              ),
                            ),
                            child: MouseRegion(
                              key: _detailCardKey,
                              onEnter: (_) => _setDetailHovered(true),
                              onExit: (_) => _setDetailHovered(false),
                              child: ExcludeSemantics(
                                excluding: _detailId == null,
                                child: IgnorePointer(
                                  ignoring: _detailId == null,
                                  child: FadeTransition(
                                    opacity: _detailProgress,
                                    alwaysIncludeSemantics: true,
                                    child: SlideTransition(
                                      position: _detailOffset,
                                      child: SingleChildScrollView(
                                        child: _detail(
                                          _detailId!,
                                          base,
                                          scheme,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: children,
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
      0 => 'Draft',
      1 => 'Draft · 1 error',
      _ => 'Draft · $errors errors',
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
    required String glyph,
    String? ordinal,
    required String semantics,
    required bool current,
    required bool ahead,
    bool draft = false,
    TrailNode? branch,
    required double height,
    required TextStyle base,
    required ColorScheme scheme,
  }) {
    final focused = _hasFocus && _focused == id;
    final hovered = _hovered == id;
    final markerSize = math.max(
      18.0,
      MediaQuery.textScalerOf(context).scale(11) * 1.3,
    );
    final ink = current || draft || focused || hovered
        ? scheme.onSurface
        : scheme.secondary;
    final key = _keys.putIfAbsent(id, GlobalKey.new);
    final label = AnimatedDefaultTextStyle(
      duration: _reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      style: base.copyWith(
        color: draft && widget.state.draft.diagnostics.isNotEmpty
            ? scheme.error
            : ink,
        decoration: focused ? TextDecoration.underline : null,
        decorationColor: scheme.onSurface,
        fontStyle: ahead ? FontStyle.italic : null,
      ),
      child: Text(title, maxLines: 1),
    );
    final numberStyle = base.copyWith(color: ink, fontStyle: FontStyle.italic);
    final numberMeasure = TextPainter(
      text: TextSpan(text: ordinal ?? '', style: numberStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final numberText = Text(ordinal ?? '', style: numberStyle);
    final number = branch == null
        ? Transform.translate(
            offset: Offset(
              markerSize / 2 -
                  MediaQuery.textScalerOf(context).scale(4) -
                  numberMeasure.width,
              math.max(
                        (MediaQuery.textScalerOf(context).scale(12) * 1.4)
                            .ceilToDouble(),
                        markerSize,
                      ) /
                      2 -
                  MediaQuery.textScalerOf(context).scale(14),
            ),
            child: numberText,
          )
        : numberText;
    final marker = TweenAnimationBuilder<double>(
      tween: Tween(end: current || focused || hovered ? 1 : 0),
      duration: _reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (context, amount, child) => CustomPaint(
        foregroundPainter: _CurrentRing(ink, amount),
        child: child,
      ),
      child: CustomPaint(
        painter: _TrailMarker(glyph, ink),
        child: SizedBox(
          width: markerSize,
          height: markerSize,
          child: glyph == '↶' || glyph == '✎'
              ? Center(
                  child: Text(
                    glyph,
                    style: base.copyWith(color: ink, fontSize: 11),
                  ),
                )
              : null,
        ),
      ),
    );
    final content = branch == null
        ? Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              number,
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [marker, const SizedBox(width: 4), label],
              ),
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              marker,
              const SizedBox(width: 4),
              number,
              const SizedBox(width: 5),
              label,
            ],
          );
    return MouseRegion(
      key: key,
      cursor: SystemMouseCursors.click,
      onEnter: (event) => _enterStop(id, event),
      onHover: (event) {
        if (_transitId != id) return;
        if (event.delta.distance >= 1 &&
            !_headingForDetail(_pointerOrigin(event), event.position)) {
          _transitId = null;
          _setHovered(id);
        }
      },
      onExit: (event) {
        if (_transitId == id) {
          _setHovered(_hovered == id ? null : _hovered);
          return;
        }
        if (_hovered == id &&
            _headingForDetail(_pointerOrigin(event), event.position)) {
          _transitThrough(id);
        }
        _setHovered(_hovered == id ? null : _hovered);
      },
      child: Listener(
        onPointerDown: (_) {
          _pendingTaps.removeWhere((pendingId, _) => pendingId != id);
          _pendingTaps[id] = FocusManager.instance.primaryFocus;
        },
        onPointerUp: (_) {
          if (_pendingTaps.containsKey(id)) {
            _pendingTaps[id] = FocusManager.instance.primaryFocus;
          }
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
            _preview(id, branch);
          },
          onTapCancel: () => _pendingTaps.remove(id),
          onDoubleTap: () => _return(id),
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            button: !current && !draft,
            selected: current,
            focused: focused,
            label: semantics,
            hint: current || draft
                ? null
                : 'Activate to preview; use Return here or Enter to return',
            onTap: current || draft ? null : () => _preview(id, branch),
            child: Stack(
              children: [
                ExcludeSemantics(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 44),
                    child: SizedBox(height: height, child: content),
                  ),
                ),
                // Flutter Web scales leaf text to its semantic bounds. Leave
                // room for line-box rounding inside the full-size button.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: height / 2,
                  child: Semantics(container: true, label: title),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _branches(
    List<TrailNode> nodes,
    double startAbove,
    TextStyle base,
    ColorScheme scheme,
  ) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final markerSize = math.max(18.0, scaler.scale(11) * 1.3);
    double textWidth(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      return painter.width;
    }

    final widths = <double>[
      for (final node in nodes)
        math.max(
          44,
          markerSize +
              4 +
              textWidth(
                _graph.ordinal(node.id).toString().padLeft(2, '0'),
                base.copyWith(fontStyle: FontStyle.italic),
              ) +
              5 +
              textWidth(
                node.label,
                base.copyWith(fontStyle: FontStyle.italic),
              ) +
              16,
        ),
    ];
    final height = math.max(44.0, scaler.scale(12) * 1.4);
    var offset = 28.0;
    final ends = <double>[];
    for (final width in widths) {
      ends.add(offset + markerSize / 2);
      offset += width;
    }
    return SizedBox(
      width: offset,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: TweenAnimationBuilder<double>(
              key: ValueKey(
                nodes.map((node) => '${node.id.length}:${node.id}').join(),
              ),
              tween: Tween(begin: 0, end: 1),
              duration: _reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              builder: (context, amount, _) => CustomPaint(
                painter: _BranchLines(
                  scheme.secondary,
                  startAbove,
                  height / 2,
                  markerSize / 2,
                  ends,
                  amount,
                ),
              ),
            ),
          ),
          Row(
            children: [
              const SizedBox(width: 28),
              for (final (index, node) in nodes.indexed)
                SizedBox(
                  width: widths[index],
                  child: _stop(
                    node.id,
                    node.label,
                    glyph: trailGlyph(node.kind),
                    ordinal: _graph.ordinal(node.id).toString().padLeft(2, '0'),
                    semantics: _semantics(node, _placeOf(node.id)),
                    current: node.id == _graph.cursor,
                    ahead: true,
                    branch: node,
                    height: height,
                    base: base,
                    scheme: scheme,
                  ),
                ),
            ],
          ),
        ],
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(impact, style: base.copyWith(color: scheme.onSurface)),
            Text(what, style: base),
            if (canReturn)
              TextButton(
                key: _detailActionKey,
                onPressed: () => _return(id),
                style:
                    TextButton.styleFrom(
                      foregroundColor: scheme.onSurface,
                      overlayColor: Colors.transparent,
                      visualDensity: VisualDensity.compact,
                    ).copyWith(
                      textStyle: WidgetStateProperty.resolveWith((states) {
                        final active =
                            states.contains(WidgetState.hovered) ||
                            states.contains(WidgetState.focused) ||
                            states.contains(WidgetState.pressed);
                        return base.copyWith(
                          decoration: active ? TextDecoration.underline : null,
                        );
                      }),
                    ),
                child: const Text('Return here ⏎'),
              ),
          ],
        ),
      ),
    );
  }
}

class _ScrubTrace extends StatefulWidget {
  const _ScrubTrace({
    super.key,
    required this.preview,
    required this.reduceMotion,
    required this.height,
    required this.baseline,
    required this.markerSize,
    required this.base,
    required this.color,
  });

  final ({String from, String to})? preview;
  final bool reduceMotion;
  final double height;
  final double baseline;
  final double markerSize;
  final TextStyle base;
  final Color color;

  @override
  State<_ScrubTrace> createState() => _ScrubTraceState();
}

class _ScrubTraceState extends State<_ScrubTrace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  late final Animation<double> _progress;
  ({String from, String to})? _shown;

  @override
  void initState() {
    super.initState();
    _shown = widget.preview;
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 120),
      value: widget.reduceMotion && widget.preview != null ? 1 : 0,
    );
    _progress = CurvedAnimation(parent: _motion, curve: Curves.easeOutCubic);
    if (!widget.reduceMotion && widget.preview != null) _motion.forward();
  }

  @override
  void didUpdateWidget(_ScrubTrace old) {
    super.didUpdateWidget(old);
    if (widget.preview case final preview?) _shown = preview;
    final visible = widget.preview != null;
    if (widget.reduceMotion) {
      _motion
        ..stop()
        ..value = visible ? 1 : 0;
    } else if (old.preview == null && visible) {
      _motion.forward();
    } else if (old.preview != null && !visible) {
      _motion.reverse();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    if (shown == null) return const SizedBox.shrink();
    return ExcludeSemantics(
      excluding: widget.preview == null,
      child: Semantics(
        excludeSemantics: true,
        label: widget.preview == null
            ? null
            : 'Scrubbing from ${shown.from} to '
                  '${shown.to}, provisional, not a trail step',
        child: SizeTransition(
          axis: Axis.horizontal,
          axisAlignment: -1,
          sizeFactor: _progress,
          child: FadeTransition(
            opacity: _progress,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Connector(
                  color: widget.color,
                  height: widget.height,
                  baseline: widget.baseline,
                  dashed: true,
                ),
                SizedBox(
                  height: widget.height,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('', style: widget.base),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CustomPaint(
                            painter: _TrailMarker('◇', widget.color),
                            size: Size.square(widget.markerSize),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'scrubbing ${shown.from} → ${shown.to}',
                            style: widget.base.copyWith(
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Connector extends StatelessWidget {
  const _Connector({
    required this.color,
    required this.height,
    required this.baseline,
    this.dashed = false,
    this.width = 48,
  });

  final Color color;
  final bool dashed;
  final double height;
  final double baseline;
  final double width;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: width,
      height: height,
      child: CustomPaint(painter: _LinePainter(color, baseline, dashed)),
    ),
  );
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.color, this.y, this.dashed);
  final Color color;
  final double y;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.5)
      ..strokeWidth = 0.7;
    if (!dashed) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      return;
    }
    for (var x = 0.0; x < size.width; x += 6) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(x + 3, size.width), y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.color != color || old.y != y || old.dashed != dashed;
}

class _CurrentRing extends CustomPainter {
  const _CurrentRing(this.color, this.amount);
  final Color color;
  final double amount;

  @override
  void paint(Canvas canvas, Size size) {
    if (amount == 0) return;
    canvas.drawCircle(
      size.center(Offset.zero),
      size.shortestSide * (0.33 + 0.12 * amount),
      Paint()
        ..color = color.withValues(alpha: amount)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
  }

  @override
  bool shouldRepaint(_CurrentRing old) =>
      old.color != color || old.amount != amount;
}

class _TrailMarker extends CustomPainter {
  const _TrailMarker(this.glyph, this.color);

  final String glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final scale = size.shortestSide / 18;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.9 * scale;
    switch (glyph) {
      case '○':
        canvas.drawCircle(
          center,
          4.8 * scale,
          paint..style = PaintingStyle.stroke,
        );
      case '●':
        canvas.drawCircle(center, 3.8 * scale, paint);
      case '◇':
        final radius = 4.8 * scale;
        final diamond = Path()
          ..moveTo(center.dx, center.dy - radius)
          ..lineTo(center.dx + radius, center.dy)
          ..lineTo(center.dx, center.dy + radius)
          ..lineTo(center.dx - radius, center.dy)
          ..close();
        canvas.drawPath(diamond, paint..style = PaintingStyle.stroke);
    }
  }

  @override
  bool shouldRepaint(_TrailMarker old) =>
      old.glyph != glyph || old.color != color;
}

class _BranchLines extends CustomPainter {
  const _BranchLines(
    this.color,
    this.startAbove,
    this.endY,
    this.startX,
    this.ends,
    this.amount,
  );
  final Color color;
  final double startAbove;
  final double endY;
  final double startX;
  final List<double> ends;
  final double amount;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;
    for (final end in ends) {
      final path = Path()
        ..moveTo(startX, -startAbove)
        ..cubicTo(startX, endY * 0.65, end - 14, endY, end, endY);
      final metric = path.computeMetrics().first;
      canvas.drawPath(metric.extractPath(0, metric.length * amount), paint);
    }
  }

  @override
  bool shouldRepaint(_BranchLines old) =>
      old.color != color ||
      old.startAbove != startAbove ||
      old.endY != endY ||
      old.startX != startX ||
      old.amount != amount ||
      !listEquals(old.ends, ends);
}
