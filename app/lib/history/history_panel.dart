/// The "Read across edits" panel: one value of the study, read under the program as it was at
/// each step of the trail's current branch, with where it changed.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../contracts/workbench.dart';
import '../preferences/workbench_theme.dart';
import 'history.dart';

/// The command's name, the same in the context menu and the panel's heading.
const readAcrossEditsLabel = 'Read across edits';

/// Step k on the ₜ axis, as the panel writes it.
String stepName(int index) => '$indexₜ';

/// Opens the panel at the right edge, beside the work rather than over the canvas. Escape or a
/// click outside closes it; returning to a step closes it too.
Future<void> showReadAcrossEdits(
  BuildContext context, {
  required HistoryReplay replay,
  required TrailGraph trail,
  required HistoryQuery query,
  required void Function(WorkbenchAction action) onAction,
  bool reduceMotion = false,
}) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Close $readAcrossEditsLabel',
  barrierColor: Colors.transparent,
  transitionDuration: reduceMotion
      ? Duration.zero
      : const Duration(milliseconds: 160),
  pageBuilder: (dialogContext, _, _) => Align(
    alignment: Alignment.centerRight,
    child: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(
              440,
              MediaQuery.sizeOf(dialogContext).width - 24,
            ),
          ),
          child: ReadAcrossEditsPanel(
            replay: replay,
            trail: trail,
            query: query,
            onClose: () => Navigator.of(dialogContext).pop(),
            onAction: (action) {
              Navigator.of(dialogContext).pop();
              onAction(action);
            },
          ),
        ),
      ),
    ),
  ),
  transitionBuilder: (_, animation, _, child) => reduceMotion
      ? child
      : FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: SlideTransition(
            position: Tween(begin: const Offset(0.04, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(parent: animation, curve: Curves.easeOut),
                ),
            child: child,
          ),
        ),
);

/// Makes [child] (a value in the readout or inspector) offer "Read across edits" on right
/// click, long press, Shift+F10 or the context-menu key.
class ReadAcrossEditsTarget extends StatelessWidget {
  const ReadAcrossEditsTarget({
    super.key,
    required this.stream,
    required this.onRead,
    required this.child,
  });

  /// The stream [child] shows, named for screen readers.
  final String stream;

  /// Opens the panel for [stream].
  final VoidCallback onRead;

  final Widget child;

  Future<void> _menu(BuildContext context, Offset? at) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final point = at ?? box.localToGlobal(Offset(0, box.size.height));
    final choice = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromSize(
        Rect.fromPoints(point, point),
        overlay.size,
      ),
      items: const [
        PopupMenuItem(value: true, child: Text(readAcrossEditsLabel)),
      ],
    );
    if (choice == true) onRead();
  }

  @override
  Widget build(BuildContext context) => Builder(
    builder: (context) => CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f10, shift: true): () =>
            unawaited(_menu(context, null)),
        const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
            unawaited(_menu(context, null)),
      },
      child: Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(label: '$readAcrossEditsLabel: $stream'):
              onRead,
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: (details) =>
              unawaited(_menu(context, details.globalPosition)),
          onLongPressStart: (details) =>
              unawaited(_menu(context, details.globalPosition)),
          child: child,
        ),
      ),
    ),
  );
}

/// The panel's content. [onAction] receives [ReturnToTrail] for a chosen step.
class ReadAcrossEditsPanel extends StatefulWidget {
  const ReadAcrossEditsPanel({
    super.key,
    required this.replay,
    required this.trail,
    required this.query,
    required this.onAction,
    this.onClose,
  });

  final HistoryReplay replay;
  final TrailGraph trail;
  final HistoryQuery query;
  final void Function(WorkbenchAction action) onAction;
  final VoidCallback? onClose;

  @override
  State<ReadAcrossEditsPanel> createState() => _ReadAcrossEditsPanelState();
}

class _ReadAcrossEditsPanelState extends State<ReadAcrossEditsPanel> {
  late final List<HistoryStep> _steps = HistoryReplay.steps(widget.trail);
  late final int _current = math.max(
    0,
    HistoryReplay.cursorStep(widget.trail, _steps),
  );
  late final List<HistoryReading?> _readings = List.filled(_steps.length, null);
  late int _selected = _current;
  HistorySearch? _search;
  List<HistoryChange>? _every;
  bool _listing = false;
  final _open = <int>{};
  final _plotFocus = FocusNode(debugLabel: 'history plot');

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  @override
  void dispose() {
    _plotFocus.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final search = await widget.replay.findChange(
      _steps,
      _current,
      widget.query,
    );
    if (!mounted) return;
    setState(() => _search = search);
    await widget.replay.readAll(
      _steps,
      widget.query,
      onRead: (index, reading) {
        if (mounted) setState(() => _readings[index] = reading);
      },
    );
  }

  Future<void> _listEvery() async {
    setState(() => _listing = true);
    final every = await widget.replay.everyChange(_steps, widget.query);
    if (mounted) setState(() => _every = every);
  }

  void _select(int index) =>
      setState(() => _selected = index.clamp(0, _steps.length - 1));

  void _returnTo(HistoryStep step) =>
      widget.onAction(ReturnToTrail(step.node.id));

  @override
  Widget build(BuildContext context) {
    final colours = _Colours.of(context);
    final text = Theme.of(context).textTheme;
    final HistoryQuery(:stream, :cursor) = widget.query;
    return Material(
      color: colours.panel,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colours.edge, width: colours.hairline),
        borderRadius: BorderRadius.circular(colours.radius),
      ),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              widget.onClose?.call(),
        },
        child: FocusScope(
          autofocus: true,
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: '$readAcrossEditsLabel: $stream',
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          readAcrossEditsLabel.toUpperCase(),
                          style: text.labelSmall?.copyWith(
                            color: colours.secondary,
                            letterSpacing: 1.4,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  Divider(height: 1, thickness: colours.hairline),
                  const SizedBox(height: 12),
                  Semantics(
                    header: true,
                    child: Text(
                      stream,
                      style: TextStyle(
                        fontFamily: colours.notationFont,
                        fontSize: 20,
                        color: colours.ink,
                      ),
                    ),
                  ),
                  Text(
                    'read at the cursor, ${cursor.display}, under the program '
                    'of each step on this branch',
                    style: text.bodySmall?.copyWith(color: colours.secondary),
                  ),
                  const SizedBox(height: 16),
                  _plot(colours),
                  const SizedBox(height: 8),
                  _selection(colours, text),
                  const SizedBox(height: 20),
                  ..._changes(colours, text),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _plot(_Colours colours) {
    final step = _steps[_selected];
    final reading = _readings[_selected];
    final changes = <int>[
      for (var i = 1; i < _readings.length; i++)
        if (_readings[i] case final r? when _readings[i - 1] != null)
          if (!r.same(_readings[i - 1]!)) i,
    ];
    final missing = _readings.where((r) => r != null && !r.hasReading).length;
    final pending = _readings.where((r) => r == null).length;
    return Focus(
      focusNode: _plotFocus,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        switch (event.logicalKey) {
          case LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown:
            _select(_selected - 1);
          case LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp:
            _select(_selected + 1);
          case LogicalKeyboardKey.home:
            _select(0);
          case LogicalKeyboardKey.end:
            _select(_steps.length - 1);
          case LogicalKeyboardKey.enter || LogicalKeyboardKey.space
              when _selected != _current:
            _returnTo(step);
          default:
            return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return Semantics(
            label:
                '${widget.query.stream} across ${_steps.length} steps: '
                '${changes.length} ${changes.length == 1 ? 'change' : 'changes'}'
                '${missing == 0 ? '' : ', $missing without a reading'}'
                '${pending == 0 ? '' : ', $pending still reading'}',
            value: _describe(step, reading),
            hint: 'Arrow keys choose a step; Enter returns to it',
            increasedValue: _selected + 1 < _steps.length
                ? _describe(_steps[_selected + 1], _readings[_selected + 1])
                : null,
            decreasedValue: _selected > 0
                ? _describe(_steps[_selected - 1], _readings[_selected - 1])
                : null,
            onIncrease: _selected + 1 < _steps.length
                ? () => _select(_selected + 1)
                : null,
            onDecrease: _selected > 0 ? () => _select(_selected - 1) : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) {
                _plotFocus.requestFocus();
                final width = context.size?.width ?? 1;
                _select(
                  _HistoryPainter.stepAt(
                    details.localPosition.dx,
                    width,
                    _steps.length,
                  ),
                );
              },
              child: Container(
                width: double.infinity,
                height: 132,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: focused ? colours.focus : Colors.transparent,
                    width: colours.hairline,
                  ),
                  borderRadius: BorderRadius.circular(colours.radius),
                ),
                child: CustomPaint(
                  painter: _HistoryPainter(
                    readings: _readings,
                    selected: _selected,
                    current: _current,
                    colours: colours,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  String _describe(HistoryStep step, HistoryReading? reading) =>
      'Step ${stepName(step.index)}, ${step.node.label}: '
      '${reading == null
          ? 'reading'
          : reading.hasReading
          ? reading.display
          : 'no reading'}'
      '${reading?.approximate ?? false ? ', approximate' : ''}'
      '${step.index == _current ? ', the current step' : ''}';

  Widget _selection(_Colours colours, TextTheme text) {
    final step = _steps[_selected];
    final reading = _readings[_selected];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${stepName(step.index)} · ${step.node.label}'
                  '${_selected == _current ? ' · now' : ''}',
                  style: text.bodySmall?.copyWith(color: colours.secondary),
                ),
                Text(
                  reading == null
                      ? 'reading…'
                      : reading.hasReading
                      ? reading.display +
                            (reading.approximate ? '  (approximate)' : '')
                      : 'no reading — ${reading.why}',
                  style: TextStyle(
                    fontFamily: reading?.hasReading ?? false
                        ? colours.notationFont
                        : null,
                    color: reading?.hasReading ?? true
                        ? colours.ink
                        : colours.gap,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_selected != _current)
          TextButton(
            onPressed: () => _returnTo(step),
            child: Text('Return to ${stepName(step.index)}'),
          ),
      ],
    );
  }

  List<Widget> _changes(_Colours colours, TextTheme text) {
    final heading = text.labelSmall?.copyWith(
      color: colours.secondary,
      letterSpacing: 1.4,
    );
    final quiet = text.bodySmall?.copyWith(color: colours.secondary);
    final search = _search;
    return [
      Semantics(header: true, child: Text('WHERE IT CHANGED', style: heading)),
      const SizedBox(height: 6),
      if (search == null)
        Text('Searching the steps…', style: quiet)
      else if (search.change case final change?) ...[
        _changeRow(change, colours, text),
        Text(
          'Found by binary search in ${search.probes} reads. If the value changed '
          'more than once, this is one of the changes.',
          style: quiet,
        ),
      ] else
        Text(
          _current == 0
              ? 'This is the first step; there is nothing before it.'
              : 'It reads the same at ${stepName(0)} as now. It may still have '
                    'changed and changed back.',
          style: quiet,
        ),
      if (_mixed(search)) ...[
        const SizedBox(height: 4),
        Text(
          'Approximate readings are compared by every digit the core printed, '
          'not rounded.',
          style: quiet,
        ),
      ],
      const SizedBox(height: 8),
      if (_every case final every?) ...[
        Semantics(header: true, child: Text('EVERY CHANGE', style: heading)),
        const SizedBox(height: 6),
        if (every.isEmpty)
          Text('It reads the same at every step.', style: quiet)
        else
          for (final change in every) _changeRow(change, colours, text),
      ] else
        TextButton(
          onPressed: _listing ? null : _listEvery,
          child: Text(_listing ? 'Reading every step…' : 'Show every change'),
        ),
    ];
  }

  bool _mixed(HistorySearch? search) =>
      _readings.any((r) => r?.approximate ?? false) ||
      (search?.current.approximate ?? false);

  Widget _changeRow(HistoryChange change, _Colours colours, TextTheme text) {
    final (:previous, :step, :before, :after, :edit) = change;
    final open = _open.contains(step.index);
    final summary =
        'At ${stepName(step.index)}, ${step.node.label}: '
        '${before.display} → ${after.display}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  expanded: open,
                  label: '$summary. ${open ? 'Hide' : 'Show'} the edit',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () => setState(
                      () => open
                          ? _open.remove(step.index)
                          : _open.add(step.index),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${stepName(step.index)}  ',
                              style: TextStyle(color: colours.secondary),
                            ),
                            TextSpan(
                              text: before.display,
                              style: TextStyle(
                                fontFamily: colours.notationFont,
                                color: before.hasReading
                                    ? colours.secondary
                                    : colours.gap,
                              ),
                            ),
                            TextSpan(
                              text: '  →  ',
                              style: TextStyle(color: colours.secondary),
                            ),
                            TextSpan(
                              text: after.display,
                              style: TextStyle(
                                fontFamily: colours.notationFont,
                                color: after.hasReading
                                    ? colours.ink
                                    : colours.gap,
                              ),
                            ),
                            TextSpan(
                              text: '   ${step.node.label}',
                              style: TextStyle(color: colours.secondary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (step.index != _current)
                TextButton(
                  onPressed: () => _returnTo(step),
                  child: Text('Return to ${stepName(step.index)}'),
                ),
            ],
          ),
          if (open) _diff(previous, edit, colours),
        ],
      ),
    );
  }

  Widget _diff(HistoryStep previous, List<DiffLine> edit, _Colours colours) {
    final changed = [
      for (final (i, line) in edit.indexed)
        if (line.kind != DiffKind.same) i,
    ];
    if (changed.isEmpty) {
      return Text(
        'The source is the same as at ${stepName(previous.index)}; its inputs, '
        'imports or view changed.',
        style: TextStyle(color: colours.secondary, fontSize: 12),
      );
    }
    // Changed lines with one line of context on each side.
    final shown = <int>{
      for (final i in changed) ...[i - 1, i, i + 1],
    }.where((i) => i >= 0 && i < edit.length).toList()..sort();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: colours.edge, width: colours.hairline),
        ),
      ),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (n, i) in shown.indexed) ...[
              if (n > 0 && shown[n - 1] != i - 1)
                Text('⋯', style: TextStyle(color: colours.secondary)),
              Semantics(
                label: switch (edit[i].kind) {
                  DiffKind.added => 'added: ${edit[i].text}',
                  DiffKind.removed => 'removed: ${edit[i].text}',
                  DiffKind.same => edit[i].text,
                },
                excludeSemantics: true,
                child: Text(
                  '${switch (edit[i].kind) {
                    DiffKind.added => '+ ',
                    DiffKind.removed => '− ',
                    DiffKind.same => '  ',
                  }}${edit[i].text}',
                  style: TextStyle(
                    fontFamily: colours.notationFont,
                    fontSize: 12,
                    color: edit[i].kind == DiffKind.same
                        ? colours.secondary
                        : colours.ink,
                    decoration: edit[i].kind == DiffKind.removed
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The theme roles the panel uses, from the workbench theme when there is one.
final class _Colours {
  const _Colours({
    required this.panel,
    required this.edge,
    required this.ink,
    required this.secondary,
    required this.current,
    required this.gap,
    required this.focus,
    required this.hairline,
    required this.radius,
    required this.notationFont,
  });

  factory _Colours.of(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context).extension<WorkbenchTheme>();
    if (theme == null) {
      return _Colours(
        panel: scheme.surfaceContainerHighest,
        edge: scheme.outlineVariant,
        ink: scheme.onSurface,
        secondary: scheme.onSurfaceVariant,
        current: scheme.primary,
        gap: scheme.error,
        focus: scheme.primary,
        hairline: 1,
        radius: 4,
        notationFont: 'VictorMono',
      );
    }
    return _Colours(
      panel: theme.chromePanel,
      edge: theme.chromeEdge,
      ink: theme.ink,
      secondary: theme.colour('global.ink.2'),
      current: theme.colour('global.meaning.current'),
      gap: theme.colour('global.meaning.gap'),
      focus: theme.focus,
      hairline: theme.hairline,
      radius: theme.radius,
      notationFont: theme.font('global.font.notation'),
    );
  }

  final Color panel;
  final Color edge;
  final Color ink;
  final Color secondary;
  final Color current;
  final Color gap;
  final Color focus;
  final double hairline;
  final double radius;
  final String notationFont;
}

/// Lanes-like drawing over the ₜ axis: each step's value as a dot, held to the next step by a
/// hairline; a step without a reading breaks the line and is marked on the axis.
final class _HistoryPainter extends CustomPainter {
  _HistoryPainter({
    required this.readings,
    required this.selected,
    required this.current,
    required this.colours,
  });

  static const _inset = 14.0;

  final List<HistoryReading?> readings;
  final int selected;
  final int current;
  final _Colours colours;

  static double xAt(int index, double width, int count) => count <= 1
      ? width / 2
      : _inset + (width - 2 * _inset) * index / (count - 1);

  static int stepAt(double x, double width, int count) => count <= 1
      ? 0
      : ((x - _inset) / (width - 2 * _inset) * (count - 1)).round().clamp(
          0,
          count - 1,
        );

  @override
  void paint(Canvas canvas, Size size) {
    final count = readings.length;
    final axisY = size.height - 16;
    final top = 12.0;
    final values = <int, double>{
      for (final (i, r) in readings.indexed)
        if (r?.value case final v? when v.kind == ReadingKind.value)
          if (plotNumber(v.display) case final n? when n.isFinite) i: n,
    };
    final low = values.values.fold<double>(double.infinity, math.min);
    final high = values.values.fold<double>(-double.infinity, math.max);
    double yOf(double n) => high == low
        ? (top + axisY) / 2
        : axisY - 8 - (n - low) / (high - low) * (axisY - 8 - top);

    final hair = Paint()
      ..strokeWidth = colours.hairline
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      Offset(_inset, axisY),
      Offset(size.width - _inset, axisY),
      hair..color = colours.edge,
    );
    final x = [for (var i = 0; i < count; i++) xAt(i, size.width, count)];
    if (count <= 80) {
      for (final xi in x) {
        canvas.drawLine(Offset(xi, axisY), Offset(xi, axisY + 3), hair);
      }
    }
    // Selected step.
    canvas.drawLine(
      Offset(x[selected], top - 4),
      Offset(x[selected], axisY),
      hair..color = colours.focus.withValues(alpha: 0.6),
    );
    // Held values between consecutive readings; a missing reading breaks the line.
    final line = Paint()
      ..color = colours.ink.withValues(alpha: 0.7)
      ..strokeWidth = math.max(1, colours.hairline);
    for (var i = 0; i + 1 < count; i++) {
      final a = values[i];
      final b = values[i + 1];
      if (a == null ||
          readings[i + 1] == null ||
          !readings[i + 1]!.hasReading) {
        continue;
      }
      canvas.drawLine(Offset(x[i], yOf(a)), Offset(x[i + 1], yOf(a)), line);
      if (b != null) {
        canvas.drawLine(
          Offset(x[i + 1], yOf(a)),
          Offset(x[i + 1], yOf(b)),
          line,
        );
      }
    }
    for (final (i, r) in readings.indexed) {
      if (r == null) continue;
      if (!r.hasReading || r.value!.kind == ReadingKind.gap) {
        canvas.drawLine(
          Offset(x[i] - 4, axisY - 4),
          Offset(x[i] + 4, axisY + 4),
          Paint()
            ..color = colours.gap
            ..strokeWidth = 1.5,
        );
        continue;
      }
      final n = values[i];
      final centre = Offset(x[i], n == null ? axisY : yOf(n));
      final isCurrent = i == current;
      canvas.drawCircle(
        centre,
        isCurrent ? 4.5 : 3,
        Paint()
          ..color = isCurrent ? colours.current : colours.ink
          ..style = n == null ? PaintingStyle.stroke : PaintingStyle.fill
          ..strokeWidth = 1.2,
      );
    }
  }

  @override
  bool shouldRepaint(_HistoryPainter old) => true;
}
