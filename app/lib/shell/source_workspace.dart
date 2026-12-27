import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:isn_core/isn_core.dart';

import '../contracts/workbench.dart';
import '../editor/notation_text.dart';
import '../editor/source_controller.dart';
import '../editor/source_semantics.dart';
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
    this.onSolve,
    this.typographyScale = 1,
    this.module,
    this.semantics,
    this.semanticsPause = const Duration(milliseconds: 120),
  });

  final WorkbenchState state;
  final OrbitTheme palette;
  final ValueChanged<String> onEdit;
  final VoidCallback onUndo;
  final FocusNode focusNode;
  final ValueChanged<SourceRange>? onSolve;
  final double typographyScale;
  final String? module;
  final SourceSemantics? semantics;
  final Duration semanticsPause;

  @override
  State<SourceWorkspace> createState() => _SourceWorkspaceState();
}

class _SourceWorkspaceState extends State<SourceWorkspace> {
  late final _NotationController _text = _NotationController(
    widget.state.draft.source,
    _colors(widget.palette),
  );
  final _scroll = ScrollController();
  final _textFieldKey = GlobalKey();
  late String _lastSource = widget.state.draft.source;
  IsnCore? _core;
  SourceSemantics? _semantics;
  Timer? _timer;
  int _openTicket = 0;
  int _resolveTicket = 0;

  SemanticColors _colors(OrbitTheme palette) => (
    ink: palette.notation,
    name: palette.workbench.colour('regions.notation.name'),
    key: palette.workbench.colour('regions.notation.key'),
    number: palette.workbench.colour('regions.notation.number'),
    punct: palette.workbench.colour('regions.notation.punct'),
    lit: palette.workbench.colour('regions.notation.lit'),
  );

  @override
  void initState() {
    super.initState();
    _text.addListener(_sourceChanged);
    _text.show(widget.state.draft.diagnostics, widget.palette.issue);
    unawaited(_openSemantics());
  }

  void _report(Object error, StackTrace stack) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'ISN source workspace',
        context: ErrorDescription('while resolving semantic tokens'),
      ),
    );
  }

  Future<void> _openSemantics() async {
    final ticket = ++_openTicket;
    ++_resolveTicket;
    _timer?.cancel();
    _semantics = null;
    _text.semantics = null;
    final oldCore = _core;
    _core = null;
    if (oldCore != null) await oldCore.close();
    if (!mounted || ticket != _openTicket) return;
    if (widget.semantics case final supplied?) {
      _semantics = supplied;
      _scheduleSemantics();
      return;
    }
    try {
      final core = await IsnCore.open(module: widget.module);
      if (!mounted || ticket != _openTicket) {
        await core.close();
        return;
      }
      _core = core;
      _semantics = CoreTokenSemantics(core);
      _scheduleSemantics();
    } catch (error, stack) {
      _report(error, stack);
    }
  }

  void _sourceChanged() {
    if (_lastSource == _text.text) return;
    _lastSource = _text.text;
    _scheduleSemantics();
  }

  void _scheduleSemantics() {
    _timer?.cancel();
    final ticket = ++_resolveTicket;
    final semantics = _semantics;
    if (semantics == null) return;
    _timer = Timer(widget.semanticsPause, () async {
      final source = _text.text;
      try {
        final result = await semantics.resolve(source);
        if (!mounted || ticket != _resolveTicket || result == null) return;
        if (result.source == _text.text) _text.semantics = result;
      } catch (error, stack) {
        _report(error, stack);
      }
    });
  }

  @override
  void didUpdateWidget(SourceWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldDraft = oldWidget.state.draft;
    final draft = widget.state.draft;
    if (oldWidget.palette != widget.palette) {
      _text.colors = _colors(widget.palette);
    }
    if (oldWidget.module != widget.module ||
        oldWidget.semantics != widget.semantics) {
      unawaited(_openSemantics());
    }
    if (draft.source != _text.text) {
      _text.value = TextEditingValue(
        text: draft.source,
        selection: TextSelection.collapsed(
          offset: _text.selection.extentOffset.clamp(0, draft.source.length),
        ),
      );
    }
    if (oldDraft.diagnostics != draft.diagnostics ||
        oldWidget.palette != widget.palette) {
      _text.show(draft.diagnostics, widget.palette.issue);
    }
  }

  @override
  void dispose() {
    ++_openTicket;
    ++_resolveTicket;
    _timer?.cancel();
    if (_core case final core?) unawaited(core.close());
    _scroll.dispose();
    _text.removeListener(_sourceChanged);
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
                MenuAnchor(
                  menuChildren: [
                    MenuItemButton(
                      onPressed: widget.onUndo,
                      child: const Text('Undo model edit'),
                    ),
                    MenuItemButton(
                      onPressed:
                          widget.onSolve == null ||
                              !value.selection.isValid ||
                              value.selection.isCollapsed ||
                              draft.source !=
                                  widget.state.displayed.model.source
                          ? null
                          : () => widget.onSolve!((
                              document:
                                  '${widget.state.displayed.model.study}:${widget.state.displayed.model.id}',
                              start: value.selection.start,
                              end: value.selection.end,
                            )),
                      child: const Text('Solve with selected call…'),
                    ),
                  ],
                  builder: (context, menu, child) => TextButton(
                    onPressed: menu.isOpen ? menu.close : menu.open,
                    child: const Text('Edit ▾'),
                  ),
                ),
              ],
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => Row(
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
                      child: Semantics(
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
                      ),
                    ),
                  ],
                ),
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
  _NotationController(String text, this._colors) : super(text: text);

  List<StudyDiagnostic> _diagnostics = const [];
  Color? _issue;
  SemanticColors _colors;
  SourceSemanticsResult? _semantics;

  set colors(SemanticColors value) {
    _colors = value;
    notifyListeners();
  }

  set semantics(SourceSemanticsResult? value) {
    _semantics = value;
    notifyListeners();
  }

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
    final semantic = _semantics?.source == text
        ? _semantics!.spans
        : const <SemanticSpan>[];
    if (errors.isEmpty && semantic.isEmpty) {
      return TextSpan(style: style, children: [notationSpan(text)]);
    }
    final cuts = <int>{0, text.length};
    for (final error in errors) {
      cuts
        ..add(error.start.clamp(0, text.length))
        ..add(error.end.clamp(0, text.length));
    }
    for (final token in semantic) {
      cuts
        ..add(token.start)
        ..add(token.end);
    }
    final points = cuts.toList()..sort();
    final spans = <TextSpan>[];
    var token = 0;
    for (var i = 0; i + 1 < points.length; i++) {
      final start = points[i];
      final end = points[i + 1];
      if (start == end) continue;
      while (token < semantic.length && semantic[token].end <= start) {
        token++;
      }
      TextStyle? runStyle;
      if (token < semantic.length && semantic[token].start <= start) {
        final span = semantic[token];
        runStyle = semanticStyle(
          span,
          _colors,
          text: text.substring(span.start, span.end),
        );
      }
      if (errors.any((error) => error.start <= start && error.end > start)) {
        runStyle = (runStyle ?? const TextStyle()).copyWith(
          decoration: TextDecoration.underline,
          decorationStyle: TextDecorationStyle.wavy,
          decorationColor: _issue,
        );
      }
      spans.add(
        TextSpan(
          style: runStyle,
          children: [notationSpan(text.substring(start, end))],
        ),
      );
    }
    return TextSpan(style: style, children: spans);
  }
}
