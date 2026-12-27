import 'dart:async';

import 'package:flutter/material.dart';

import '../contracts/workbench.dart';
import '../trail/trail_graph.dart' show sameModel;
import 'intake_issue.dart';
import 'intake_service.dart';
import 'local_files.dart';
import 'manifest.dart';

/// The words used for each destination wherever intake shows one.
String destinationLabel(ImportDestination destination) => switch (destination) {
  ImportDestination.view => 'View',
  ImportDestination.library => 'Solver or library',
  ImportDestination.theme => 'Theme',
  ImportDestination.data => 'Data',
};

String _applyLabel(ImportDestination destination) => switch (destination) {
  ImportDestination.view => 'Use for This Study',
  ImportDestination.theme => 'Apply Theme',
  ImportDestination.library || ImportDestination.data => 'Apply Model Edit',
};

String originLabel(ImportSource source) => switch (source) {
  PinnedRepositoryFile() => formatPinned(source),
  LocalImportFile(:final name, :final contentId) =>
    '$name · local read-only copy · '
        '${contentId.length <= 19 ? contentId : '${contentId.substring(0, 19)}…'}',
};

/// Opens the one intake (§75 B): choose a destination, then a GitHub link or a file. The preview
/// names destination, content and origin; nothing changes until [onApply], which the shell routes
/// (`ApplyImport` for the study, preferences for a theme). Cancel changes nothing.
Future<void> showIntake(
  BuildContext context, {
  required IntakeService service,
  required TrailContext Function() study,
  required Future<void> Function(ImportPreview preview) onApply,
  LocalFiles? files,
  List<PickedFile> dropped = const [],
  SourceRange? target,
  List<ImportDestination> destinations = ImportDestination.values,
}) => showDialog<void>(
  context: context,
  barrierColor: Colors.transparent,
  builder: (context) => Dialog(
    shape: RoundedRectangleBorder(
      side: BorderSide(color: Theme.of(context).dividerColor),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
      child: IntakeSheet(
        service: service,
        study: study,
        onApply: onApply,
        files: files ?? localFiles,
        dropped: dropped,
        target: target,
        destinations: destinations,
      ),
    ),
  ),
);

class IntakeSheet extends StatefulWidget {
  const IntakeSheet({
    super.key,
    required this.service,
    required this.study,
    required this.onApply,
    required this.files,
    this.dropped = const [],
    this.target,
    this.destinations = ImportDestination.values,
  });

  final IntakeService service;
  final TrailContext Function() study;
  final Future<void> Function(ImportPreview preview) onApply;
  final LocalFiles files;
  final List<PickedFile> dropped;
  final SourceRange? target;
  final List<ImportDestination> destinations;

  @override
  State<IntakeSheet> createState() => _IntakeSheetState();
}

class _IntakeSheetState extends State<IntakeSheet> {
  final _link = TextEditingController();
  final _path = TextEditingController();
  ImportDestination? _destination;
  late List<PickedFile> _files = widget.dropped;
  PickedFile? _file;
  ImportPreview? _preview;
  TrailContext? _previewContext;
  ({ReadFrame before, ReadFrame after})? _readings;
  String? _problem;
  bool _busy = false;
  int _request = 0;

  void _invalidate() {
    ++_request;
    _busy = false;
    _preview = null;
    _previewContext = null;
    _readings = null;
    _problem = null;
  }

  @override
  void initState() {
    super.initState();
    _file = _files.length == 1 ? _files.first : null;
  }

  @override
  void dispose() {
    _link.dispose();
    _path.dispose();
    super.dispose();
  }

  Future<void> _previewNow() async {
    final destination = _destination;
    if (destination == null) {
      setState(() => _problem = 'Choose where this goes first.');
      return;
    }
    final link = _link.text.trim();
    final file = _file;
    if (link.isEmpty && file == null) {
      setState(() => _problem = 'Paste a GitHub link or choose a file.');
      return;
    }
    final request = ++_request;
    setState(() {
      _busy = true;
      _problem = null;
      _preview = null;
    });
    try {
      final study = widget.study();
      final preview = await widget.service.previewImport((
        destination: destination,
        repositoryLink: link.isEmpty ? null : Uri.parse(link),
        localFile: link.isEmpty ? file : null,
        target: widget.target,
      ), study);
      ({ReadFrame before, ReadFrame after})? readings;
      if (widget.service case final CoreIntakeService service
          when (destination == ImportDestination.library ||
                  destination == ImportDestination.data) &&
              !preview.diagnostics.any(
                (d) => d.severity == DiagnosticSeverity.error,
              )) {
        readings = await service.previewImportReadings(preview, study);
      }
      if (!mounted || request != _request) return;
      setState(() {
        _preview = preview;
        _previewContext = study;
        _readings = readings;
      });
    } on IntakeIssue catch (issue) {
      if (!mounted || request != _request) return;
      setState(() => _problem = issue.message);
    } on FormatException catch (error) {
      if (!mounted || request != _request) return;
      setState(() => _problem = 'That link cannot be read: ${error.message}');
    } on Object catch (error) {
      if (!mounted || request != _request) return;
      setState(() => _problem = 'Could not preview this import: $error');
    } finally {
      if (mounted && request == _request) setState(() => _busy = false);
    }
  }

  Future<void> _choose() async {
    final List<PickedFile> chosen;
    try {
      chosen = await widget.files.chooseFiles();
    } on Object catch (error) {
      if (mounted) setState(() => _problem = 'Cannot read that file: $error');
      return;
    }
    if (!mounted || chosen.isEmpty) return;
    setState(() {
      _invalidate();
      _files = chosen;
      _file = chosen.length == 1 ? chosen.first : null;
      _link.clear();
      _preview = null;
    });
  }

  Future<void> _openPath() async {
    try {
      final opened = await widget.files.openPath(_path.text.trim());
      if (!mounted) return;
      if (opened is! PickedFile) {
        setState(
          () => _problem =
              'That is a folder. Open a folder as a study from Study ▾ Open; '
              'import one file here.',
        );
        return;
      }
      setState(() {
        _invalidate();
        _files = [opened];
        _file = opened;
        _link.clear();
        _preview = null;
        _problem = null;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _problem = 'Cannot open that path: $error');
    }
  }

  Future<void> _apply(ImportPreview preview) async {
    try {
      final current = widget.study();
      final captured = _previewContext!;
      CoreIntakeService.requireCurrent(preview.base, current.model);
      if (!sameModel(captured.model, current.model) ||
          captured.view != current.view ||
          captured.coordinate.key != current.coordinate.key) {
        throw const IntakeIssue(
          IntakeProblem.stale,
          'The study, view or coordinate changed. Preview it again.',
        );
      }
    } on IntakeIssue catch (issue) {
      setState(() {
        _problem = issue.message;
        _preview = null;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onApply(preview);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _problem = '$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = _preview;
    final blocked =
        preview == null ||
        preview.diagnostics.any(
          (d) =>
              d.severity == DiagnosticSeverity.error ||
              d.code == 'import-present',
        ) ||
        (_readings?.after.diagnostics.any(
              (d) => d.severity == DiagnosticSeverity.error,
            ) ??
            false);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Import', style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.target case final target?)
                    Text(
                      'Import here: ${target.document} at ${target.start}',
                      style: theme.textTheme.bodySmall,
                    ),
                  Text('Where it goes', style: theme.textTheme.labelLarge),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final destination in widget.destinations)
                        Semantics(
                          selected: _destination == destination,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              shape: const RoundedRectangleBorder(),
                            ),
                            onPressed: () => setState(() {
                              _invalidate();
                              _destination = destination;
                            }),
                            child: Text(
                              '${_destination == destination ? '● ' : ''}${destinationLabel(destination)}',
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _link,
                    decoration: const InputDecoration(labelText: 'GitHub link'),
                    onChanged: (_) => setState(_invalidate),
                    onSubmitted: (_) => _previewNow(),
                  ),
                  if (widget.files.canChoose)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          shape: const RoundedRectangleBorder(),
                        ),
                        onPressed: _busy ? null : _choose,
                        child: const Text('Choose file…'),
                      ),
                    ),
                  if (widget.files.canOpenPaths)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _path,
                          decoration: const InputDecoration(
                            labelText: 'Or a file path on this computer',
                          ),
                          onSubmitted: (_) => _openPath(),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            shape: const RoundedRectangleBorder(),
                          ),
                          onPressed: _busy ? null : _openPath,
                          child: const Text('Open path'),
                        ),
                      ],
                    ),
                  if (_files.length > 1)
                    DropdownButton<PickedFile>(
                      value: _file,
                      isExpanded: true,
                      hint: const Text('Choose a file'),
                      items: [
                        for (final file in _files)
                          DropdownMenuItem(value: file, child: Text(file.name)),
                      ],
                      onChanged: (file) => setState(() {
                        _invalidate();
                        _file = file;
                      }),
                    )
                  else if (_file case final file?
                      when _link.text.trim().isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('File: ${file.name}'),
                    ),
                  const SizedBox(height: 12),
                  if (_problem case final problem?)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        problem,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (_busy)
                    Semantics(
                      liveRegion: true,
                      child: const Text('Resolving and checking…'),
                    ),
                  if (preview != null)
                    _PreviewView(preview: preview, readings: _readings),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              if (preview == null)
                TextButton(
                  style: TextButton.styleFrom(
                    shape: const RoundedRectangleBorder(),
                  ),
                  onPressed: _busy ? null : _previewNow,
                  child: const Text('Preview'),
                )
              else
                TextButton(
                  style: TextButton.styleFrom(
                    shape: const RoundedRectangleBorder(),
                  ),
                  onPressed: _busy || blocked ? null : () => _apply(preview),
                  child: Text(_applyLabel(preview.artifact.destination)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewView extends StatelessWidget {
  const _PreviewView({required this.preview, required this.readings});

  final ImportPreview preview;
  final ({ReadFrame before, ReadFrame after})? readings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final artifact = preview.artifact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Destination: ${destinationLabel(artifact.destination)}',
          style: theme.textTheme.labelLarge,
        ),
        PreviewText('Origin: ${originLabel(artifact.source)}'),
        Text(
          preview.base == null
              ? 'Goes to app preferences, not the study.'
              : 'Checked against revision ${preview.base}. Preview runs locally; '
                    'nothing is applied yet.',
          style: theme.textTheme.bodySmall,
        ),
        for (final d in preview.diagnostics)
          Text(
            '${d.severity.name}: ${d.message}'
            '${d.range == null ? '' : ' (${d.range!.document} ${d.range!.start}–${d.range!.end})'}',
            style: TextStyle(
              color: d.severity == DiagnosticSeverity.error
                  ? theme.colorScheme.error
                  : null,
            ),
          ),
        if (readings case final pair?) ...[
          const SizedBox(height: 8),
          ReadingComparison(before: pair.before, after: pair.after),
          for (final diagnostic in pair.after.diagnostics.where(
            (d) => d.severity == DiagnosticSeverity.error,
          ))
            Text(
              diagnostic.message,
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: theme.dividerColor),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: PreviewText(
              artifact.content,
              style: const TextStyle(fontFamily: 'VictorMono', fontSize: 12),
            ),
          ),
        ),
      ],
    );
  }
}

/// Holds dropped files for intake: while files are over the window it says where they go,
/// and a drop opens [onDropped] without applying anything.
class IntakeDropRegion extends StatefulWidget {
  const IntakeDropRegion({
    super.key,
    required this.onDropped,
    required this.child,
    this.files,
  });

  final void Function(List<PickedFile> files, List<String> problems) onDropped;
  final Widget child;
  final LocalFiles? files;

  @override
  State<IntakeDropRegion> createState() => _IntakeDropRegionState();
}

class _IntakeDropRegionState extends State<IntakeDropRegion> {
  void Function()? _stop;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    final files = widget.files ?? localFiles;
    if (files.canDrop) {
      _stop = files.listenForDrops(
        dragging: (over) {
          if (mounted) setState(() => _over = over);
        },
        dropped: (files, problems) {
          if (mounted) widget.onDropped(files, problems);
        },
      );
    }
  }

  @override
  void dispose() {
    _stop?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => (widget.files ?? localFiles).dropTarget(
    dragging: (over) {
      if (mounted) setState(() => _over = over);
    },
    dropped: (files, problems) {
      if (mounted) widget.onDropped(files, problems);
    },
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (_over)
          Positioned.fill(
            child: IgnorePointer(
              child: Semantics(
                liveRegion: true,
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.surface
                      .withValues(alpha: 0.85),
                  child: Center(
                    child: Text(
                      'Drop to preview an import. Nothing applies until you choose Apply.',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// "Solve with…" (§75 D): the call's source before and after, and the readings before and
/// after on the same coordinate. Apply is one model edit; the step width is never defaulted.
class SolverPreviewView extends StatelessWidget {
  const SolverPreviewView({super.key, required this.preview});

  final SolverPreview preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = preview.request.context.model.source;
    final (removed, added) = changedLines(source, preview.proposedSource);
    final mono = const TextStyle(fontFamily: 'VictorMono', fontSize: 12);
    final errors = preview.diagnostics
        .where((d) => d.severity == DiagnosticSeverity.error)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Solve with ${originLabel(preview.request.solver.source)}',
          style: theme.textTheme.titleMedium,
        ),
        Text(
          'At ${preview.request.context.coordinate.display}, the same coordinate before and after.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        const Text('Changed lines'),
        for (final line in removed) PreviewText('− $line', style: mono),
        for (final line in added) PreviewText('+ $line', style: mono),
        if (removed.isEmpty && added.isEmpty)
          const Text('The call source is unchanged.'),
        if (sameModel(
          preview.request.context.model,
          preview.after.request.context.model,
        ))
          const Text('This would not change the study.'),
        const SizedBox(height: 8),
        ReadingComparison(before: preview.before, after: preview.after),
        const SizedBox(height: 8),
        const Text('Source before'),
        PreviewText(source, style: mono),
        const SizedBox(height: 8),
        const Text('Source after'),
        PreviewText(preview.proposedSource, style: mono),
        for (final d in preview.before.diagnostics.where(
          (d) => d.severity == DiagnosticSeverity.error,
        ))
          Text(
            'Before: ${d.message}',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        for (final d in errors)
          Text(d.message, style: TextStyle(color: theme.colorScheme.error)),
      ],
    );
  }
}

class ReadingComparison extends StatelessWidget {
  const ReadingComparison({
    super.key,
    required this.before,
    required this.after,
  });
  final ReadFrame before;
  final ReadFrame after;

  String _reading(ReadingValue? value) {
    if (value == null) return 'Not read';
    if (value.kind == ReadingKind.value && value.display.isNotEmpty) {
      return value.display;
    }
    return value.display.isEmpty
        ? value.kind.name
        : '${value.kind.name}: ${value.display}';
  }

  @override
  Widget build(BuildContext context) {
    final names = {...before.readings.keys, ...after.readings.keys}.toList()
      ..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Readings at ${before.request.context.coordinate.display}'),
        if (names.isEmpty) const Text('No readings available.'),
        for (final name in names)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PreviewText(
              '$name  ·  Before: ${_reading(before.readings[name])}  →  After: ${_reading(after.readings[name])}',
            ),
          ),
      ],
    );
  }
}

/// Keeps preview text selectable while exposing its full value to web semantics.
class PreviewText extends StatelessWidget {
  const PreviewText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Semantics(
    label: text,
    child: ExcludeSemantics(child: SelectableText(text, style: style)),
  );
}

/// The lines that differ between [before] and [after], after the shared start and end.
(List<String>, List<String>) changedLines(String before, String after) {
  final a = before.split('\n'), b = after.split('\n');
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  var endA = a.length, endB = b.length;
  while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
  }
  return (a.sublist(start, endA), b.sublist(start, endB));
}

/// An offered binding set (§73 Q1), unapplied: exact expressions, rationale and evidence, with
/// Accept as the only way to adopt it.
class OrbitOfferView extends StatelessWidget {
  const OrbitOfferView({
    super.key,
    required this.offer,
    required this.onAccept,
    required this.onDecline,
  });

  final OrbitOffer offer;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Offered bindings, not applied',
          style: theme.textTheme.titleSmall,
        ),
        for (final binding in offer.bindings) ...[
          const SizedBox(height: 6),
          SelectableText(
            '${binding.name}: ${binding.expression}',
            style: const TextStyle(fontFamily: 'VictorMono'),
          ),
          Text(binding.rationale, style: theme.textTheme.bodySmall),
          for (final range in binding.evidence)
            Text(
              'from ${range.document} ${range.start}–${range.end}',
              style: theme.textTheme.bodySmall,
            ),
        ],
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: onDecline, child: const Text('Not now')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: onAccept,
              child: const Text('Accept bindings'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Opening a folder: its studies listed, the entry chosen by the user, never guessed.
Future<({String path, String content})?> chooseStudyEntry(
  BuildContext context,
  ProjectFolder folder,
) => showDialog(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text('Open ${folder.name}: choose the study'),
    children: [
      if (folder.manifest case final manifest?)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            '${manifest.entries.length} pinned imports in ${manifest.document}'
            '${manifest.diagnostics.isEmpty ? '' : ' · ${manifest.diagnostics.first.message}'}',
          ),
        ),
      if (folder.studies.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('This folder has no .isn files.'),
        ),
      for (final study in folder.studies)
        SimpleDialogOption(
          onPressed: () => Navigator.of(context).pop(study),
          child: Text(study.path),
        ),
    ],
  ),
);

/// Runs [work], reporting an [IntakeIssue]'s words through [problem].
Future<T?> intakeGuard<T>(
  Future<T> Function() work,
  void Function(String message) problem,
) async {
  try {
    return await work();
  } on IntakeIssue catch (issue) {
    problem(issue.message);
    return null;
  }
}
