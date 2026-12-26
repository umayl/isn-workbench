/// "Edit this view": the view's VISN source, editable, with a live drawing of the edit at the
/// displayed coordinate. Using the edit returns a new view; the original is never changed.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../contracts/workbench.dart';
import '../editor/editor_theme.dart';
import '../editor/notation_style.dart';
import 'registry.dart';
import 'thumbnail.dart';

/// The view [source] makes of [view]: a new id derived from the text, so the same edit is the
/// same view on every run, and no origin or accepted bindings, which belonged to the original.
ViewState editedView(ViewState view, String source) {
  final root = view.id.replaceFirst(RegExp(r'^edit:'), '').split('#').first;
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(source)) {
    hash = ((hash ^ byte) * 0x01000193) & 0xffffffff;
  }
  final label = view.label.endsWith(' (edited)')
      ? view.label
      : '${view.label} (edited)';
  return (
    id: 'edit:$root#${hash.toRadixString(16).padLeft(8, '0')}',
    label: label,
    source: source,
    query: view.query,
    origin: null,
    spread: null,
    acceptedBindings: null,
  );
}

/// Where [view]'s text comes from, said plainly.
String viewOrigin(ViewState view) {
  if (baseOf(view) case final base?) {
    final origin = isAdaptedLook(view) ? 'Adapted from' : 'A copy of';
    return '$origin VISN ${base.path} @ ${visnRevision.substring(0, 7)}';
  }
  return switch (view.origin?.source) {
    PinnedRepositoryFile(
      :final owner,
      :final repository,
      :final path,
      :final sha,
    ) =>
      '$owner/$repository/$path @ ${sha.length > 7 ? sha.substring(0, 7) : sha}',
    LocalImportFile(:final name) => 'Imported from $name',
    null => 'Written in this study',
  };
}

/// Opens [displayed]'s view for editing. [read] draws each edit at the displayed coordinate.
/// Returns the edited view to use, or `null` when cancelled or unchanged.
Future<ViewState?> showViewEditor({
  required BuildContext context,
  required TrailContext displayed,
  required ThumbnailRead read,
}) => showDialog<ViewState>(
  context: context,
  builder: (_) => _ViewEditor(displayed: displayed, read: read),
);

class _ViewEditor extends StatefulWidget {
  const _ViewEditor({required this.displayed, required this.read});

  final TrailContext displayed;
  final ThumbnailRead read;

  @override
  State<_ViewEditor> createState() => _ViewEditorState();
}

class _ViewEditorState extends State<_ViewEditor> {
  late final _source = TextEditingController(
    text: widget.displayed.view.source,
  );
  Timer? _pause;
  int _generation = 0;
  ReadFrame? _frame;
  bool _failed = false;

  ViewState get _view => widget.displayed.view;
  bool get _changed => _source.text != _view.source;

  @override
  void initState() {
    super.initState();
    _draw();
  }

  @override
  void dispose() {
    _pause?.cancel();
    _source.dispose();
    super.dispose();
  }

  void _edited(String _) {
    setState(() {});
    _pause?.cancel();
    _pause = Timer(const Duration(milliseconds: 300), _draw);
  }

  Future<void> _draw() async {
    final generation = ++_generation;
    final text = _source.text;
    try {
      final frame = await widget.read((
        model: widget.displayed.model,
        view: text == _view.source ? _view : editedView(_view, text),
        coordinate: widget.displayed.coordinate,
      ));
      if (!mounted || generation != _generation) return;
      setState(() {
        _frame = frame;
        _failed = false;
      });
    } on Object {
      if (!mounted || generation != _generation) return;
      setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final frame = _frame;
    final problems = [
      for (final diagnostic in frame?.diagnostics ?? const <StudyDiagnostic>[])
        if (diagnostic.severity == DiagnosticSeverity.error ||
            diagnostic.severity == DiagnosticSeverity.warning)
          diagnostic,
    ];
    final usable =
        _changed &&
        !_failed &&
        frame != null &&
        problems.every((p) => p.severity != DiagnosticSeverity.error);
    return AlertDialog(
      title: Text('Edit ${_view.label}'),
      scrollable: true,
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${viewOrigin(_view)} · drawn as ${_view.query} at t = '
              '${widget.displayed.coordinate.display}',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _source,
                    onChanged: _edited,
                    maxLines: 16,
                    minLines: 8,
                    autofocus: true,
                    inputFormatters: const [
                      TagSpellingFormatter(),
                      IndentFormatter(),
                    ],
                    style: const TextStyle(
                      fontFamily: 'VictorMono',
                      fontSize: 13,
                      fontFeatures: EditorTheme.noLigatures,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'View source (VISN)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 200,
                  height: 140,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: colors.outlineVariant),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: _failed || frame == null
                        ? const SizedBox.expand()
                        : CustomPaint(
                            key: const ValueKey('view-editor-drawing'),
                            painter: ThumbnailPainter(
                              (now: frame.marks, trace: const <SceneMark>[]),
                              ink: colors.onSurface,
                              accent: colors.primary,
                            ),
                          ),
                  ),
                ),
              ],
            ),
            for (final problem in problems.take(3))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  problem.message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.error),
                ),
              ),
            if (_failed)
              Text(
                'This view could not be read here.',
                style: TextStyle(color: colors.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: usable
              ? () => Navigator.pop(context, editedView(_view, _source.text))
              : null,
          child: const Text('Use this view'),
        ),
      ],
    );
  }
}
