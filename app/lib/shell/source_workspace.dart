import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../contracts/workbench.dart';
import '../editor/notation_text.dart';
import '../orbit_theme.dart';
import 'source_gutter.dart';

class SourceWorkspace extends StatefulWidget {
  const SourceWorkspace({
    super.key,
    required this.state,
    required this.palette,
    required this.onEdit,
    required this.onUndo,
    required this.focusNode,
    this.typographyScale = 1,
    this.unwrapped = false,
  });

  final WorkbenchState state;
  final OrbitTheme palette;
  final ValueChanged<String> onEdit;
  final VoidCallback onUndo;
  final FocusNode focusNode;
  final double typographyScale;
  final bool unwrapped;

  @override
  State<SourceWorkspace> createState() => _SourceWorkspaceState();
}

class _SourceWorkspaceState extends State<SourceWorkspace> {
  late final _NotationController _text = _NotationController(
    widget.state.draft.source,
  );
  final _scroll = ScrollController();
  final _horizontal = ScrollController();
  final _textFieldKey = GlobalKey();

  @override
  void didUpdateWidget(SourceWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldDraft = oldWidget.state.draft;
    final draft = widget.state.draft;
    if (draft.source != _text.text) {
      _text.value = TextEditingValue(
        text: draft.source,
        selection: TextSelection.collapsed(
          offset: _text.selection.extentOffset.clamp(0, draft.source.length),
        ),
      );
    }
    if (oldDraft.diagnostics != draft.diagnostics) {
      _text.show(draft.diagnostics, widget.palette.issue);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _horizontal.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final draft = widget.state.draft;
    final errors = draft.diagnostics
        .where((item) => item.severity == DiagnosticSeverity.error)
        .toList();
    final style = TextStyle(
      color: palette.notation,
      fontFamily: palette.notationFont,
      fontSize: palette.notationSize * widget.typographyScale,
      height: palette.notationHeight,
    );
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _text,
      builder: (context, value, child) {
        final digits = ('\n'.allMatches(value.text).length + 1)
            .toString()
            .length;
        final gutterWidth = math.max(
          24 * widget.typographyScale,
          (digits + 1) *
              8 *
              widget.typographyScale *
              MediaQuery.textScalerOf(context).scale(1),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(width: gutterWidth),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'ISN source',
                      style: TextStyle(color: palette.secondary),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: widget.focusNode,
                  builder: (context, child) => widget.focusNode.hasFocus
                      ? MenuAnchor(
                          menuChildren: [
                            MenuItemButton(
                              onPressed: widget.onUndo,
                              child: const Text('Undo model edit'),
                            ),
                          ],
                          builder: (context, menu, child) => TextButton(
                            onPressed: menu.isOpen ? menu.close : menu.open,
                            child: const Text('Edit ▾'),
                          ),
                        )
                      : const SizedBox(height: 40),
                ),
              ],
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  var sourceWidth = math.max(0.0, box.maxWidth - gutterWidth);
                  if (widget.unwrapped) {
                    final theme = Theme.of(context);
                    final base = theme.useMaterial3
                        ? theme.textTheme.bodyLarge!
                        : theme.textTheme.titleMedium!;
                    final painter = TextPainter(
                      text: _text.buildTextSpan(
                        context: context,
                        style: base.merge(style),
                        withComposing: false,
                      ),
                      textDirection: Directionality.of(context),
                      textScaler: MediaQuery.textScalerOf(context),
                    )..layout();
                    sourceWidth = math.max(sourceWidth, painter.width + 12);
                    painter.dispose();
                  }
                  final editor = Semantics(
                    container: true,
                    label: 'ISN source editor',
                    child: TextField(
                      key: _textFieldKey,
                      controller: _text,
                      focusNode: widget.focusNode,
                      scrollController: _scroll,
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      keyboardType: TextInputType.multiline,
                      autocorrect: false,
                      enableSuggestions: false,
                      spellCheckConfiguration:
                          const SpellCheckConfiguration.disabled(),
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          vertical: 4,
                          horizontal: 2,
                        ),
                      ),
                      style: style,
                      onChanged: widget.onEdit,
                    ),
                  );
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: gutterWidth,
                        child: SourceGutter(
                          controller: _text,
                          scroll: _scroll,
                          editorKey: _textFieldKey,
                          sourceStyle: style,
                          numberStyle: style.copyWith(
                            color: palette.secondary.withValues(alpha: 0.55),
                            fontSize: 11 * widget.typographyScale,
                          ),
                        ),
                      ),
                      Expanded(
                        child: widget.unwrapped
                            ? Scrollbar(
                                controller: _horizontal,
                                thumbVisibility: true,
                                interactive: true,
                                notificationPredicate: (notification) =>
                                    notification.metrics.axis ==
                                    Axis.horizontal,
                                child: SingleChildScrollView(
                                  controller: _horizontal,
                                  scrollDirection: Axis.horizontal,
                                  child: SizedBox(
                                    width: sourceWidth,
                                    height: box.maxHeight,
                                    child: Column(
                                      children: [
                                        Expanded(child: editor),
                                        const SizedBox(height: 12),
                                      ],
                                    ),
                                  ),
                                ),
                              )
                            : editor,
                      ),
                    ],
                  );
                },
              ),
            ),
            if (errors.isNotEmpty)
              Semantics(
                liveRegion: true,
                child: TextButton(
                  onPressed: () {
                    widget.focusNode.requestFocus();
                    if (errors.first.range case final span?) {
                      _text.selection = TextSelection(
                        baseOffset: span.start.clamp(0, _text.text.length),
                        extentOffset: span.end.clamp(0, _text.text.length),
                      );
                    }
                  },
                  style: TextButton.styleFrom(alignment: Alignment.centerLeft),
                  child: Text(
                    'Showing revision ${widget.state.displayed.model.id} · '
                    'draft has ${errors.length} ${errors.length == 1 ? 'error' : 'errors'}',
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _NotationController extends TextEditingController {
  _NotationController(String text) : super(text: text);

  List<StudyDiagnostic> _diagnostics = const [];
  Color? _issue;

  void show(List<StudyDiagnostic> diagnostics, Color issue) {
    _diagnostics = diagnostics;
    _issue = issue;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (withComposing &&
        value.isComposingRangeValid &&
        !value.composing.isCollapsed) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: true,
      );
    }
    final errors =
        _diagnostics
            .where((item) => item.severity == DiagnosticSeverity.error)
            .map((item) => item.range)
            .whereType<SourceRange>()
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    if (errors.isEmpty) {
      return TextSpan(style: style, children: [notationSpan(text)]);
    }
    var cursor = 0;
    final spans = <TextSpan>[];
    for (final error in errors) {
      final start = error.start.clamp(cursor, text.length);
      final end = error.end.clamp(start, text.length);
      if (start > cursor) {
        spans.add(notationSpan(text.substring(cursor, start)));
      }
      if (end > start) {
        spans.add(
          TextSpan(
            style: TextStyle(
              decoration: TextDecoration.underline,
              decorationStyle: TextDecorationStyle.wavy,
              decorationColor: _issue,
            ),
            children: [notationSpan(text.substring(start, end))],
          ),
        );
      }
      cursor = end;
    }
    if (cursor < text.length) spans.add(notationSpan(text.substring(cursor)));
    return TextSpan(style: style, children: spans);
  }
}
