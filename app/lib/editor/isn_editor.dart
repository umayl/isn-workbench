import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../contracts/workbench.dart';
import 'editor_theme.dart';
import 'isn_lexer.dart';
import 'notation_style.dart';
import 'quick_fixes.dart';
import 'source_controller.dart';
import 'source_semantics.dart';

/// Decides whether a diagnostic's range points into the draft's own text.
typedef DraftRangeTest = bool Function(SourceRange range, Draft draft);

/// The ISN source editor: renders a [Draft] verbatim and emits [EditSource].
///
/// The editor keeps the user's exact text, including an invalid draft. It
/// underlines a diagnostic only while the draft it belongs to is the text on
/// screen, and while the draft has an error it shows one line,
/// "Showing revision N · draft has 1 error", that jumps to it.
class IsnEditor extends StatefulWidget {
  const IsnEditor({
    super.key,
    required this.draft,
    required this.displayed,
    required this.onAction,
    required this.theme,
    this.semantics,
    this.revisionDocument,
    this.highlights = const [],
    this.onPick,
    this.inDraft,
    this.focusNode,
    this.semanticsPause = const Duration(milliseconds: 120),
    this.label = 'ISN source',
  });

  final Draft draft;

  /// The last valid revision, the one the canvas shows.
  final ModelRevision displayed;

  /// Receives [EditSource] for every change of the text.
  final ValueChanged<WorkbenchAction> onAction;
  final EditorTheme theme;

  /// Semantic names from the core; lexical highlighting covers the rest.
  final SourceSemantics? semantics;

  /// The document name of [displayed]'s source. Without it the editor shows
  /// no provenance and reports no picks, since it cannot name the range.
  final String? revisionDocument;

  /// Provenance to mark, in [revisionDocument]. Shown only while the text
  /// is exactly the displayed revision's source.
  final List<SourceRange> highlights;

  /// The selection, as a range of [revisionDocument], while the text is
  /// exactly the displayed revision's source.
  final ValueChanged<SourceRange>? onPick;

  /// Which diagnostic ranges are in the draft. By default every range a
  /// draft carries is taken to be in its own text.
  final DraftRangeTest? inDraft;

  final FocusNode? focusNode;
  final Duration semanticsPause;
  final String label;

  @override
  State<IsnEditor> createState() => IsnEditorState();
}

/// Renders a [WorkbenchSession]'s draft and dispatches the editor's actions.
class SessionEditor extends StatelessWidget {
  const SessionEditor({
    super.key,
    required this.session,
    required this.theme,
    this.semantics,
    this.focusNode,
  });

  final WorkbenchSession session;
  final EditorTheme theme;
  final SourceSemantics? semantics;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => StreamBuilder<WorkbenchState>(
    stream: session.changes,
    initialData: session.state,
    builder: (context, snapshot) {
      final state = snapshot.data ?? session.state;
      return IsnEditor(
        draft: state.draft,
        displayed: state.displayed.model,
        theme: theme,
        semantics: semantics,
        focusNode: focusNode,
        onAction: (action) => unawaited(session.dispatch(action)),
      );
    },
  );
}

enum _PopupKind { suggest, fix, menu }

typedef _Item = ({String label, String? detail, VoidCallback run});

final class _Popup {
  _Popup(this.kind, this.title, this.items, {this.prefixStart = 0});

  final _PopupKind kind;
  final String title;
  List<_Item> items;
  int index = 0;
  int prefixStart;
}

/// One entry Suggest offers.
typedef Suggestion = ({
  String label,
  String insert,
  String detail,
  List<String> aliases,
  (int, int)? select,
});

class IsnEditorState extends State<IsnEditor> {
  late final SourceController _controller = SourceController(
    text: widget.draft.source,
    theme: widget.theme,
  );
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  final _findField = TextEditingController();
  final _replaceField = TextEditingController();
  final _findFocus = FocusNode();
  final _replaceFocus = FocusNode();
  final _anchor = LayerLink();
  final _overlay = OverlayPortalController();
  final _spelling = SymbolSpellingFormatter();

  /// Texts sent as [EditSource] that the session has not echoed yet.
  final _sent = <String>[];
  late String _lastText = widget.draft.source;
  TextSelection _lastSelection = const TextSelection.collapsed(offset: -1);
  bool _external = false;
  bool _leaving = false;
  String? _notice;
  _Popup? _popup;
  bool _findOpen = false;
  bool _replaceOpen = false;
  int _match = -1;
  List<(int, int)> _matches = const [];
  Timer? _semanticsTimer;
  int _semanticsTicket = 0;
  TextPainter? _painter;
  double _lineHeight = 0;
  static const _pad = 10.0;

  bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

  /// The exact text in the editor.
  String get text => _controller.text;

  /// Placed diagnostics, for tests and for the shell's own announcements.
  List<PlacedDiagnostic> get placedDiagnostics => _controller.diagnostics;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    _placeDiagnostics();
    _placeHighlights();
    _scheduleSemantics();
    _findField.addListener(_search);
  }

  @override
  void didUpdateWidget(IsnEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.theme = widget.theme;
    if (oldWidget.draft != widget.draft) _syncDraft();
    if (oldWidget.semantics != widget.semantics) {
      _controller.semantics = null;
      _scheduleSemantics();
    }
    _placeDiagnostics();
    _placeHighlights();
  }

  @override
  void dispose() {
    _semanticsTimer?.cancel();
    _controller
      ..removeListener(_changed)
      ..dispose();
    _ownFocus?.dispose();
    _vertical.dispose();
    _horizontal.dispose();
    _findField.dispose();
    _replaceField.dispose();
    _findFocus.dispose();
    _replaceFocus.dispose();
    _painter?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- draft --

  void _syncDraft() {
    final incoming = widget.draft.source;
    if (incoming == _controller.text) {
      _sent.clear();
      return;
    }
    final echoed = _sent.indexOf(incoming);
    if (echoed >= 0) {
      // An older keystroke's echo: the user has typed on since.
      _sent.removeRange(0, echoed + 1);
      return;
    }
    // A return, an Undo or a restore replaced the draft.
    _sent.clear();
    final caret = _controller.selection;
    _external = true;
    _controller.value = TextEditingValue(
      text: incoming,
      selection: TextSelection.collapsed(
        offset: math.min(
          caret.isValid ? caret.extentOffset : 0,
          incoming.length,
        ),
      ),
    );
    _external = false;
    _lastText = incoming;
    _popup = null;
    _scheduleSemantics();
  }

  void _placeDiagnostics() {
    final draft = widget.draft;
    final text = _controller.text;
    final test = widget.inDraft ?? (_, _) => true;
    if (draft.source != text) {
      _controller.diagnostics = const [];
      return;
    }
    _controller.diagnostics = [
      for (final d in draft.diagnostics)
        if (d.range case final r?
            when test(r, draft) &&
                r.start >= 0 &&
                r.start <= r.end &&
                r.end <= text.length)
          (diagnostic: d, start: r.start, end: r.end),
    ]..sort((a, b) => a.start.compareTo(b.start));
  }

  bool get _showingRevision => _controller.text == widget.displayed.source;

  void _placeHighlights() {
    final document = widget.revisionDocument;
    final text = _controller.text;
    _controller.highlights = document == null || !_showingRevision
        ? const []
        : [
            for (final r in widget.highlights)
              if (r.document == document &&
                  r.start >= 0 &&
                  r.start <= r.end &&
                  r.end <= text.length)
                (r.start, r.end),
          ];
  }

  void _changed() {
    final text = _controller.text;
    final selection = _controller.selection;
    if (text != _lastText) {
      _lastText = text;
      _leaving = false;
      _notice = null;
      if (!_external) {
        _sent.add(text);
        widget.onAction(EditSource(text));
      }
      _placeDiagnostics();
      _placeHighlights();
      _scheduleSemantics();
      if (_findOpen) _search();
      if (_popup?.kind == _PopupKind.suggest) {
        _refreshSuggestions();
      } else {
        _popup = null;
      }
      setState(() {});
    }
    if (selection != _lastSelection) {
      final moved = _lastSelection.isValid;
      _lastSelection = selection;
      if (moved) _leaving = false;
      if (_popup?.kind == _PopupKind.suggest && selection.isCollapsed) {
        _refreshSuggestions();
      }
      if (!_external) _pick(selection);
      setState(() {});
    }
  }

  void _pick(TextSelection selection) {
    final document = widget.revisionDocument;
    final onPick = widget.onPick;
    if (document == null || onPick == null || !selection.isValid) return;
    if (!_showingRevision) return;
    onPick((document: document, start: selection.start, end: selection.end));
  }

  void _scheduleSemantics() {
    _semanticsTimer?.cancel();
    final ticket = ++_semanticsTicket;
    final semantics = widget.semantics;
    if (semantics == null) return;
    _semanticsTimer = Timer(widget.semanticsPause, () async {
      final source = _controller.text;
      try {
        final result = await semantics.resolve(source);
        if (!mounted || ticket != _semanticsTicket || result == null) return;
        if (result.source == _controller.text) _controller.semantics = result;
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'ISN editor',
            context: ErrorDescription('while resolving semantic tokens'),
          ),
        );
      }
    });
  }

  // -------------------------------------------------------------- editing --

  void _edit(int start, int end, String insert, {TextSelection? select}) {
    final text = _controller.text;
    _controller.value = TextEditingValue(
      text: text.replaceRange(start, end, insert),
      selection:
          select ?? TextSelection.collapsed(offset: start + insert.length),
    );
    _reveal(_controller.selection.extentOffset);
  }

  (int, int) _selectedLines() {
    final text = _controller.text;
    final s = _controller.selection;
    final start = text.lastIndexOf('\n', math.max(0, s.start - 1)) + 1;
    final from = s.start == 0 ? 0 : start;
    var endAt = s.end;
    if (!s.isCollapsed && endAt > s.start && text[endAt - 1] == '\n') endAt--;
    final end = text.indexOf('\n', endAt);
    return (from, end < 0 ? text.length : end);
  }

  String _unit() {
    final text = _controller.text;
    return RegExp(r'^\t', multiLine: true).hasMatch(text) &&
            !RegExp(r'^ {2,}', multiLine: true).hasMatch(text)
        ? '\t'
        : '    ';
  }

  void _indent() {
    final s = _controller.selection;
    if (!s.isValid) return;
    final unit = _unit();
    final text = _controller.text;
    if (s.isCollapsed || !text.substring(s.start, s.end).contains('\n')) {
      _edit(s.start, s.end, unit);
      return;
    }
    final (from, to) = _selectedLines();
    final lines = text.substring(from, to).split('\n');
    final block = [for (final l in lines) l.isEmpty ? l : '$unit$l'].join('\n');
    _edit(
      from,
      to,
      block,
      select: TextSelection(
        baseOffset: from,
        extentOffset: from + block.length,
      ),
    );
  }

  void _outdent() {
    final s = _controller.selection;
    if (!s.isValid) return;
    final (from, to) = _selectedLines();
    final text = _controller.text;
    final lines = text.substring(from, to).split('\n');
    final block = [
      for (final l in lines)
        l.startsWith('\t')
            ? l.substring(1)
            : l.substring(RegExp(r'^ {0,4}').firstMatch(l)![0]!.length),
    ].join('\n');
    if (block == text.substring(from, to)) return;
    _edit(
      from,
      to,
      block,
      select: s.isCollapsed
          ? TextSelection.collapsed(
              offset: math.max(from, s.start - (to - from - block.length)),
            )
          : TextSelection(baseOffset: from, extentOffset: from + block.length),
    );
  }

  void _toggleComment() {
    final s = _controller.selection;
    if (!s.isValid) return;
    final (from, to) = _selectedLines();
    final text = _controller.text;
    final lines = text.substring(from, to).split('\n');
    final code = lines.where((l) => l.trim().isNotEmpty);
    final commented =
        code.isNotEmpty && code.every((l) => l.trimLeft().startsWith('//'));
    final block = [
      for (final l in lines)
        if (l.trim().isEmpty)
          l
        else if (commented)
          l.replaceFirst(RegExp(r'// ?'), '')
        else
          l.replaceFirstMapped(RegExp(r'^[ \t]*'), (m) => '${m[0]}// '),
    ].join('\n');
    _edit(
      from,
      to,
      block,
      select: s.isCollapsed
          ? TextSelection.collapsed(
              offset: (s.start + block.length - (to - from)).clamp(
                from,
                from + block.length,
              ),
            )
          : TextSelection(baseOffset: from, extentOffset: from + block.length),
    );
  }

  // ----------------------------------------------------------- diagnostics --

  List<StudyDiagnostic> get _errors => [
    if (widget.draft.source == _controller.text)
      for (final d in widget.draft.diagnostics)
        if (d.severity == DiagnosticSeverity.error) d,
  ];

  void _jumpTo(PlacedDiagnostic d) {
    _focus.requestFocus();
    _controller.selection = TextSelection(
      baseOffset: d.start,
      extentOffset: d.end,
    );
    _reveal(d.start);
    setState(() => _notice = null);
  }

  void _jumpToFirstError() {
    final placed = _controller.diagnostics.where(
      (d) => d.diagnostic.severity == DiagnosticSeverity.error,
    );
    if (placed.isNotEmpty) {
      _jumpTo(placed.first);
    } else if (_errors.isNotEmpty) {
      _focus.requestFocus();
      setState(() => _notice = _errors.first.message);
    }
  }

  void _nextProblem(int direction) {
    final all = _controller.diagnostics;
    if (all.isEmpty) {
      setState(() => _notice = 'No problems in this draft.');
      return;
    }
    final at = _controller.selection.isValid ? _controller.selection.start : 0;
    final PlacedDiagnostic target;
    if (direction > 0) {
      target = all.firstWhere((d) => d.start > at, orElse: () => all.first);
    } else {
      target = all.lastWhere((d) => d.start < at, orElse: () => all.last);
    }
    _jumpTo(target);
  }

  List<PlacedDiagnostic> _atCaret() {
    final s = _controller.selection;
    if (!s.isValid) return const [];
    bool touches(PlacedDiagnostic d) {
      final caretInside =
          s.start >= d.start && s.start <= math.max(d.end, d.start + 1);
      final covered = !s.isCollapsed && s.start <= d.start && s.end >= d.end;
      return caretInside || covered;
    }

    return [
      for (final d in _controller.diagnostics)
        if (touches(d)) d,
    ];
  }

  void _restoreRevision() {
    final source = widget.displayed.source;
    final caret = _controller.selection.isValid
        ? _controller.selection.extentOffset
        : 0;
    _edit(
      0,
      _controller.text.length,
      source,
      select: TextSelection.collapsed(offset: math.min(caret, source.length)),
    );
  }

  // ---------------------------------------------------------------- popups --

  void _open(_Popup popup) {
    if (popup.items.isEmpty) return;
    setState(() => _popup = popup);
    _overlay.show();
  }

  void _close() {
    setState(() => _popup = null);
    _overlay.hide();
  }

  void _quickFix() {
    final text = _controller.text;
    final draft = widget.draft;
    final test = widget.inDraft ?? (_, _) => true;
    final items = <_Item>[
      for (final d in _atCaret())
        for (final fix in diagnosticFixes(text, d.diagnostic, (
          d.start,
          d.end,
        ), (r) => draft.source == text && test(r, draft)))
          (
            label: fix.title,
            detail: d.diagnostic.code,
            run: () => _edit(fix.start, fix.end, fix.replacement),
          ),
      if (_errors.isNotEmpty && !_showingRevision) _restoreItem(),
    ];
    if (items.isEmpty) {
      setState(() => _notice = 'No quick fixes here.');
      return;
    }
    _open(_Popup(_PopupKind.fix, 'Quick fix', items));
  }

  _Item _restoreItem() => (
    label: 'Restore revision ${widget.displayed.id}',
    detail: 'discard this draft',
    run: _restoreRevision,
  );

  void _menu() {
    String keys(String ctrl) => _mac ? ctrl.replaceAll('Ctrl', 'Cmd') : ctrl;
    _open(
      _Popup(_PopupKind.menu, 'Edit', [
        (label: 'Quick fix…', detail: keys('Ctrl+.'), run: _quickFix),
        (label: 'Suggest…', detail: keys('Ctrl+Space'), run: _suggest),
        (label: 'Find…', detail: keys('Ctrl+F'), run: () => _openFind(false)),
        (label: 'Replace…', detail: keys('Ctrl+H'), run: () => _openFind(true)),
        (label: 'Next problem', detail: 'F8', run: () => _nextProblem(1)),
        (
          label: 'Previous problem',
          detail: 'Shift+F8',
          run: () => _nextProblem(-1),
        ),
        (
          label: 'Toggle line comment',
          detail: keys('Ctrl+/'),
          run: _toggleComment,
        ),
        if (!_showingRevision) _restoreItem(),
      ]),
    );
  }

  int _prefixStart() {
    final text = _controller.text;
    var i = _controller.selection.isValid
        ? _controller.selection.start
        : text.length;
    while (i > 0 && isNamePart(text.codeUnitAt(i - 1))) {
      i--;
    }
    return i;
  }

  void _suggest() {
    final start = _prefixStart();
    final popup = _Popup(
      _PopupKind.suggest,
      'Suggest',
      const [],
      prefixStart: start,
    );
    popup.items = _suggestionItems(popup);
    if (popup.items.isEmpty) {
      setState(() => _notice = 'No suggestions here.');
      return;
    }
    _open(popup);
  }

  void _refreshSuggestions() {
    final popup = _popup!;
    final s = _controller.selection;
    final start = _prefixStart();
    if (!s.isValid || start != popup.prefixStart) {
      _close();
      return;
    }
    popup
      ..items = _suggestionItems(popup)
      ..index = 0;
    if (popup.items.isEmpty) _close();
  }

  List<_Item> _suggestionItems(_Popup popup) {
    final text = _controller.text;
    final caret = _controller.selection.isValid
        ? _controller.selection.start
        : text.length;
    final prefix = text.substring(popup.prefixStart, caret);
    final candidates = suggestions(text, caret: caret);
    bool matches(Suggestion s) =>
        prefix.isEmpty ||
        (s.label.startsWith(prefix) && s.label != prefix) ||
        s.aliases.any((a) => a.startsWith(prefix));
    return [
      for (final s in candidates.where(matches).take(40))
        (
          label: s.label,
          detail: s.detail,
          run: () {
            final at = popup.prefixStart;
            _edit(
              at,
              caret,
              s.insert,
              select: s.select == null
                  ? null
                  : TextSelection(
                      baseOffset: at + s.select!.$1,
                      extentOffset: at + s.select!.$2,
                    ),
            );
          },
        ),
    ];
  }

  void _accept() {
    final popup = _popup;
    if (popup == null || popup.items.isEmpty) return;
    final item = popup.items[popup.index];
    _close();
    item.run();
  }

  void _move(int by) {
    final popup = _popup;
    if (popup == null) return;
    setState(() => popup.index = (popup.index + by) % popup.items.length);
  }

  void _escape() {
    if (_popup != null) {
      _close();
    } else if (_findOpen) {
      _closeFind();
    } else {
      setState(() {
        _leaving = true;
        _notice = 'Tab leaves the editor.';
      });
    }
  }

  void _tab({required bool back}) {
    if (_leaving) {
      setState(() {
        _leaving = false;
        _notice = null;
      });
      back ? _focus.previousFocus() : _focus.nextFocus();
      return;
    }
    back ? _outdent() : _indent();
  }

  // ------------------------------------------------------------------ find --

  void _openFind(bool replace) {
    final s = _controller.selection;
    if (s.isValid && !s.isCollapsed) {
      final selected = s.textInside(_controller.text);
      if (!selected.contains('\n')) _findField.text = selected;
    }
    setState(() {
      _popup = null;
      _findOpen = true;
      _replaceOpen = replace;
    });
    _overlay.hide();
    _search();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _findFocus.requestFocus();
      _findField.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _findField.text.length,
      );
    });
  }

  void _closeFind() {
    setState(() {
      _findOpen = false;
      _replaceOpen = false;
      _matches = const [];
      _match = -1;
    });
    _controller.setMatches(const [], -1);
    _focus.requestFocus();
  }

  void _search() {
    if (!_findOpen) return;
    final query = _findField.text;
    final text = _controller.text;
    final found = <(int, int)>[];
    if (query.isNotEmpty) {
      for (
        var i = text.indexOf(query);
        i >= 0;
        i = text.indexOf(query, i + query.length)
      ) {
        found.add((i, i + query.length));
      }
    }
    final caret = _controller.selection.isValid
        ? _controller.selection.start
        : 0;
    _matches = found;
    _match = found.isEmpty
        ? -1
        : math.max(0, found.indexWhere((m) => m.$1 >= caret));
    _controller.setMatches(found, _match);
    if (mounted) setState(() {});
  }

  void _step(int by) {
    if (_matches.isEmpty) return;
    _match = (_match + by) % _matches.length;
    final (start, end) = _matches[_match];
    _controller
      ..selection = TextSelection(baseOffset: start, extentOffset: end)
      ..setMatches(_matches, _match);
    _reveal(start);
    setState(() {});
  }

  void _replaceOne() {
    if (_match < 0 || _match >= _matches.length) return;
    final (start, end) = _matches[_match];
    final insert = _replaceField.text;
    _edit(start, end, insert);
    _search();
    if (_matches.isNotEmpty) {
      _match = _matches.indexWhere((m) => m.$1 >= start + insert.length);
      if (_match < 0) _match = 0;
      _step(0);
    }
  }

  void _replaceAll() {
    final query = _findField.text;
    if (query.isEmpty || _matches.isEmpty) return;
    final text = _controller.text;
    _edit(
      0,
      text.length,
      text.replaceAll(query, _replaceField.text),
      select: const TextSelection.collapsed(offset: 0),
    );
    _search();
  }

  // -------------------------------------------------------------- geometry --

  Offset _caretOffset(int offset) {
    final painter = _painter;
    if (painter == null) return Offset.zero;
    return painter.getOffsetForCaret(
      TextPosition(offset: offset.clamp(0, _controller.text.length)),
      Rect.zero,
    );
  }

  void _reveal(int offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final caret = _caretOffset(offset);
      if (_vertical.hasClients) {
        final top = caret.dy + _pad;
        final view = _vertical.position.viewportDimension;
        final margin = _lineHeight * 2;
        var target = _vertical.offset;
        if (top - margin < target) target = top - margin;
        if (top + _lineHeight + margin > target + view) {
          target = top + _lineHeight + margin - view;
        }
        _vertical.jumpTo(target.clamp(0, _vertical.position.maxScrollExtent));
      }
      if (_horizontal.hasClients) {
        final x = caret.dx;
        final view = _horizontal.position.viewportDimension;
        var target = _horizontal.offset;
        if (x - 24 < target) target = x - 24;
        if (x + 24 > target + view) target = x + 24 - view;
        _horizontal.jumpTo(
          target.clamp(0, _horizontal.position.maxScrollExtent),
        );
      }
    });
  }

  // ----------------------------------------------------------------- build --

  Map<ShortcutActivator, VoidCallback> _bindings() {
    SingleActivator primary(LogicalKeyboardKey key, {bool shift = false}) =>
        SingleActivator(key, control: !_mac, meta: _mac, shift: shift);
    final popup = _popup;
    return {
      if (popup != null) ...{
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.enter): _accept,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _accept,
        const SingleActivator(LogicalKeyboardKey.tab):
            popup.kind == _PopupKind.suggest ? _accept : () => _move(1),
        const SingleActivator(LogicalKeyboardKey.tab, shift: true): () =>
            _move(-1),
      } else ...{
        const SingleActivator(LogicalKeyboardKey.tab): () => _tab(back: false),
        const SingleActivator(LogicalKeyboardKey.tab, shift: true): () =>
            _tab(back: true),
      },
      const SingleActivator(LogicalKeyboardKey.escape): _escape,
      primary(LogicalKeyboardKey.space): _suggest,
      primary(LogicalKeyboardKey.keyI): _suggest,
      primary(LogicalKeyboardKey.period): _quickFix,
      const SingleActivator(LogicalKeyboardKey.f8): () => _nextProblem(1),
      const SingleActivator(LogicalKeyboardKey.f8, shift: true): () =>
          _nextProblem(-1),
      primary(LogicalKeyboardKey.keyF): () => _openFind(false),
      primary(LogicalKeyboardKey.keyH): () => _openFind(true),
      primary(LogicalKeyboardKey.slash): _toggleComment,
      const SingleActivator(LogicalKeyboardKey.f10, shift: true): _menu,
      const SingleActivator(LogicalKeyboardKey.contextMenu): _menu,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final scaler = MediaQuery.textScalerOf(context);
    _lineHeight = scaler.scale(theme.size) * theme.lineHeight;
    final source = _controller.text;
    _painter?.dispose();
    _painter = TextPainter(
      text: TextSpan(text: source, style: theme.source),
      strutStyle: theme.strut,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final lines = '\n'.allMatches(source).length + 1;
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(
        style: theme.ui.copyWith(color: theme.ink),
        child: TextSelectionTheme(
          data: TextSelectionThemeData(
            cursorColor: theme.lit,
            selectionColor: theme.selection,
            selectionHandleColor: theme.lit,
          ),
          child: ColoredBox(
            color: theme.ground,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_findOpen) _findBar(theme),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => _body(theme, scaler, box, lines),
                  ),
                ),
                ..._status(theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(
    EditorTheme theme,
    TextScaler scaler,
    BoxConstraints box,
    int lines,
  ) {
    final gutterWidth = _gutterWidth(theme, scaler, lines);
    final textWidth = math.max(
      box.maxWidth - gutterWidth,
      (_painter?.width ?? 0) + theme.cursorWidth + 48,
    );
    final minLines = math.max(
      1,
      ((box.maxHeight - 2 * _pad) / _lineHeight).floor(),
    );
    final caret = _controller.selection.isValid
        ? _controller.selection.extentOffset
        : 0;
    final caretAt = _caretOffset(caret);
    return Scrollbar(
      controller: _vertical,
      child: SingleChildScrollView(
        controller: _vertical,
        primary: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: _gutter(theme, scaler, lines, gutterWidth)),
            Expanded(
              child: Scrollbar(
                controller: _horizontal,
                child: SingleChildScrollView(
                  controller: _horizontal,
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: textWidth,
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: _pad),
                          child: _field(theme, minLines),
                        ),
                        Positioned(
                          left: caretAt.dx,
                          top: caretAt.dy + _pad + _lineHeight,
                          child: CompositedTransformTarget(
                            link: _anchor,
                            child: const SizedBox.shrink(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _gutterWidth(EditorTheme theme, TextScaler scaler, int lines) {
    final digits = math.max(2, '$lines'.length);
    final painter = TextPainter(
      text: TextSpan(text: '0' * digits, style: theme.source),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final width = painter.width + 28;
    painter.dispose();
    return width;
  }

  Widget _gutter(
    EditorTheme theme,
    TextScaler scaler,
    int lines,
    double width,
  ) {
    final text = _controller.text;
    final caret = _controller.selection.isValid
        ? _controller.selection.extentOffset
        : -1;
    final caretLine = caret < 0
        ? -1
        : '\n'.allMatches(text.substring(0, caret)).length;
    final marked = <int, DiagnosticSeverity>{};
    for (final d in _controller.diagnostics) {
      final line = '\n'.allMatches(text.substring(0, d.start)).length;
      final severity = d.diagnostic.severity;
      final known = marked[line];
      if (known == null || severity.index < known.index) {
        marked[line] = severity;
      }
    }
    final digits = math.max(2, '$lines'.length);
    return Container(
      width: width,
      padding: const EdgeInsets.only(top: _pad, bottom: _pad, right: 16),
      child: Text.rich(
        TextSpan(
          children: [
            for (var i = 0; i < lines; i++)
              TextSpan(
                text: '${i == 0 ? '' : '\n'}${'${i + 1}'.padLeft(digits)}',
                style: TextStyle(
                  color: switch (marked[i]) {
                    DiagnosticSeverity.error => theme.error,
                    DiagnosticSeverity.warning => theme.warning,
                    null => i == caretLine ? theme.key : theme.gutter,
                    _ => theme.hint,
                  },
                ),
              ),
          ],
        ),
        style: theme.source,
        strutStyle: theme.strut,
        textAlign: TextAlign.right,
        textScaler: scaler,
        softWrap: false,
      ),
    );
  }

  Widget _field(EditorTheme theme, int minLines) => CallbackShortcuts(
    bindings: _bindings(),
    child: OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: (context) => _popupView(theme),
      child: Semantics(
        label: widget.label,
        child: TextField(
          controller: _controller,
          focusNode: _focus,
          maxLines: null,
          minLines: minLines,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          style: theme.source,
          strutStyle: theme.strut,
          cursorColor: theme.lit,
          cursorWidth: theme.cursorWidth,
          autocorrect: false,
          enableSuggestions: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          enableIMEPersonalizedLearning: false,
          scrollPadding: EdgeInsets.all(_lineHeight * 2),
          decoration: const InputDecoration.collapsed(hintText: null),
          inputFormatters: [
            _spelling,
            const TagSpellingFormatter(),
            const IndentFormatter(),
          ],
        ),
      ),
    ),
  );

  Widget _popupView(EditorTheme theme) {
    final popup = _popup;
    if (popup == null) return const SizedBox.shrink();
    return CompositedTransformFollower(
      link: _anchor,
      showWhenUnlinked: false,
      child: TextFieldTapRegion(
        child: Align(
          alignment: Alignment.topLeft,
          child: Semantics(
            container: true,
            label: popup.title,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420, maxHeight: 280),
              decoration: BoxDecoration(
                color: theme.raised,
                border: Border.all(color: theme.edge, width: theme.hairline),
              ),
              child: SingleChildScrollView(
                child: IntrinsicWidth(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < popup.items.length; i++)
                        _popupRow(theme, popup, i),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _popupRow(EditorTheme theme, _Popup popup, int i) {
    final item = popup.items[i];
    final selected = i == popup.index;
    return Semantics(
      selected: selected,
      button: true,
      child: GestureDetector(
        onTap: () {
          popup.index = i;
          _accept();
          _focus.requestFocus();
        },
        child: Container(
          color: selected ? theme.lit.withValues(alpha: 0.10) : null,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  item.label,
                  style: popup.kind == _PopupKind.suggest
                      ? theme.source.copyWith(
                          color: selected ? theme.lit : theme.ink,
                          height: 1.4,
                        )
                      : theme.ui.copyWith(
                          color: selected ? theme.lit : theme.ink,
                        ),
                ),
              ),
              if (item.detail case final detail?) ...[
                const SizedBox(width: 16),
                Text(
                  detail,
                  style: theme.ui.copyWith(color: theme.label, fontSize: 13),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _findBar(EditorTheme theme) {
    final count = _findField.text.isEmpty
        ? ''
        : _matches.isEmpty
        ? 'No matches'
        : '${_match + 1} of ${_matches.length}';
    InputDecoration field(String hint) => InputDecoration(
      isDense: true,
      hintText: hint,
      hintStyle: theme.ui.copyWith(color: theme.label),
      enabledBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: theme.edge, width: theme.hairline),
      ),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: theme.lit, width: theme.hairline),
      ),
    );
    Widget button(String label, VoidCallback? onPressed) => TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: theme.ink,
        textStyle: theme.ui.copyWith(fontSize: 14),
      ),
      child: Text(label),
    );
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _closeFind},
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            SizedBox(
              width: 220,
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.enter): () =>
                      _step(1),
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    shift: true,
                  ): () =>
                      _step(-1),
                },
                child: TextField(
                  controller: _findField,
                  focusNode: _findFocus,
                  style: theme.source,
                  decoration: field('Find'),
                ),
              ),
            ),
            Semantics(
              liveRegion: true,
              child: Text(count, style: theme.ui.copyWith(color: theme.label)),
            ),
            button('Previous', _matches.isEmpty ? null : () => _step(-1)),
            button('Next', _matches.isEmpty ? null : () => _step(1)),
            if (_replaceOpen) ...[
              SizedBox(
                width: 220,
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.enter):
                        _replaceOne,
                  },
                  child: TextField(
                    controller: _replaceField,
                    focusNode: _replaceFocus,
                    style: theme.source,
                    decoration: field('Replace'),
                  ),
                ),
              ),
              button('Replace', _matches.isEmpty ? null : _replaceOne),
              button('Replace all', _matches.isEmpty ? null : _replaceAll),
            ],
            button('Close', _closeFind),
          ],
        ),
      ),
    );
  }

  List<Widget> _status(EditorTheme theme) {
    final errors = _errors;
    final here = _atCaret();
    final text = _controller.text;
    String place(int offset) {
      final before = text.substring(0, offset);
      final line = '\n'.allMatches(before).length + 1;
      final column = offset - (before.lastIndexOf('\n') + 1) + 1;
      return '$line:$column';
    }

    final notice =
        _notice ??
        (here.isEmpty
            ? null
            : [
                for (final d in here)
                  '${place(d.start)}  ${d.diagnostic.message}'
                      '${quickFixes(text, d.diagnostic, (d.start, d.end)).isEmpty ? '' : '  ·  ${_mac ? 'Cmd' : 'Ctrl'}+. to fix'}',
              ].join('\n'));
    final caption = theme.ui.copyWith(color: theme.label, fontSize: 14);
    return [
      if (errors.isNotEmpty)
        Semantics(
          liveRegion: true,
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _jumpToFirstError,
              style: TextButton.styleFrom(
                foregroundColor: theme.ink,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                alignment: Alignment.centerLeft,
                textStyle: theme.ui.copyWith(fontSize: 15),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Showing revision ${widget.displayed.id} · ',
                    ),
                    TextSpan(
                      text:
                          'draft has ${errors.length} '
                          '${errors.length == 1 ? 'error' : 'errors'}',
                      style: TextStyle(
                        decoration: TextDecoration.underline,
                        decorationColor: theme.error,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      if (notice != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Semantics(
            liveRegion: true,
            child: Text(notice, style: caption),
          ),
        ),
    ];
  }
}

/// What Suggest offers at [caret]: names in the source, the language's
/// words, its Unicode spellings and scope shapes, all in README notation.
List<Suggestion> suggestions(String source, {required int caret}) {
  final tokens = lex(source);
  final defined = <String>[];
  final used = <String>[];
  for (final t in tokens) {
    if (t.kind != TokenKind.name || (t.start <= caret && caret <= t.end)) {
      continue;
    }
    final name = t.of(source);
    final list = t.role == NameRole.definition ? defined : used;
    if (!defined.contains(name) && !list.contains(name)) list.add(name);
  }
  used.removeWhere(defined.contains);
  Suggestion symbol(String glyph, String detail, List<String> aliases) => (
    label: glyph,
    insert: glyph,
    detail: detail,
    aliases: aliases,
    select: null,
  );
  Suggestion scope(
    String ascii,
    String detail,
    List<String> aliases,
    String? placeholder,
  ) {
    final insert = readmeNotation(ascii);
    final at = placeholder == null ? -1 : insert.indexOf(placeholder);
    return (
      label: insert.trimRight(),
      insert: insert,
      detail: detail,
      aliases: aliases,
      select: at < 0 ? null : (at, at + placeholder!.length),
    );
  }

  return [
    for (final name in defined)
      (
        label: name,
        insert: name,
        detail: 'defined here',
        aliases: const [],
        select: null,
      ),
    for (final name in used)
      (
        label: name,
        insert: name,
        detail: 'name',
        aliases: const [],
        select: null,
      ),
    (
      label: 'undefined',
      insert: 'undefined',
      detail: 'no value',
      aliases: const [],
      select: null,
    ),
    symbol(implies, 'scope arrow, =>', const ['implies', 'arrow']),
    symbol(subscriptT, 'tag, _t', const ['tag', 'sub']),
    symbol(infinity, 'infinity, inf', const ['inf', 'infinity']),
    symbol(middleDot, 'times, *', const ['times', 'mul', 'dot']),
    symbol(minusSign, 'minus, -', const ['minus']),
    symbol('²', 'squared, ^2', const ['squared', 'pow']),
    scope('[=>] :', 'everywhere', const [
      'scope',
      'always',
      'everywhere',
    ], null),
    scope('[0_t => 1_t] :', 'over an interval', const [
      'scope',
      'interval',
    ], '0'),
    scope('[0_t =>] :', 'from a point on', const ['scope', 'from'], '0'),
    scope('[0_t] :', 'at a point', const ['scope', 'point'], '0'),
  ];
}
