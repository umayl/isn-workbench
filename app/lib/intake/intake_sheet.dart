import 'dart:async';

import 'package:flutter/material.dart';

import '../contracts/workbench.dart';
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
    '$name · local read-only copy · ${contentId.substring(0, 19)}…',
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
}) => showDialog<void>(
  context: context,
  builder: (context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
      child: IntakeSheet(
        service: service,
        study: study,
        onApply: onApply,
        files: files ?? localFiles,
        dropped: dropped,
        target: target,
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
  });

  final IntakeService service;
  final TrailContext Function() study;
  final Future<void> Function(ImportPreview preview) onApply;
  final LocalFiles files;
  final List<PickedFile> dropped;
  final SourceRange? target;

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
  String? _problem;
  bool _busy = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _file = _files.firstOrNull;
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
      final preview = await widget.service.previewImport((
        destination: destination,
        repositoryLink: link.isEmpty ? null : Uri.parse(link),
        localFile: link.isEmpty ? file : null,
        target: widget.target,
      ), widget.study());
      if (!mounted || request != _request) return;
      setState(() => _preview = preview);
    } on IntakeIssue catch (issue) {
      if (!mounted || request != _request) return;
      setState(() => _problem = issue.message);
    } on FormatException catch (error) {
      if (!mounted || request != _request) return;
      setState(() => _problem = 'That link cannot be read: ${error.message}');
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
      _files = chosen;
      _file = chosen.first;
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
      CoreIntakeService.requireCurrent(preview.base, widget.study().model);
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
        preview.diagnostics.any((d) => d.severity == DiagnosticSeverity.error);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Import', style: theme.textTheme.titleLarge),
          if (widget.target case final target?)
            Text(
              'Import here: ${target.document} at ${target.start}',
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 12),
          Text('Where it goes', style: theme.textTheme.labelLarge),
          Wrap(
            spacing: 8,
            children: [
              for (final destination in ImportDestination.values)
                ChoiceChip(
                  label: Text(destinationLabel(destination)),
                  selected: _destination == destination,
                  onSelected: (_) => setState(() {
                    _destination = destination;
                    _preview = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _link,
                  decoration: const InputDecoration(
                    labelText: 'GitHub link',
                    hintText:
                        'https://github.com/owner/repo/blob/main/path.isn',
                  ),
                  onChanged: (_) => setState(() => _preview = null),
                  onSubmitted: (_) => _previewNow(),
                ),
              ),
              if (widget.files.canChoose) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _busy ? null : _choose,
                  child: const Text('Choose file…'),
                ),
              ],
            ],
          ),
          if (widget.files.canOpenPaths)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _path,
                    decoration: const InputDecoration(
                      labelText: 'Or a file path on this computer',
                    ),
                    onSubmitted: (_) => _openPath(),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: _busy ? null : _openPath,
                  child: const Text('Open path'),
                ),
              ],
            ),
          if (_files.length > 1)
            DropdownButton<PickedFile>(
              value: _file,
              isExpanded: true,
              items: [
                for (final file in _files)
                  DropdownMenuItem(value: file, child: Text(file.name)),
              ],
              onChanged: (file) => setState(() {
                _file = file;
                _preview = null;
              }),
            )
          else if (_file case final file? when _link.text.trim().isEmpty)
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
          if (preview != null) Flexible(child: _PreviewView(preview: preview)),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 8),
              if (preview == null)
                FilledButton(
                  onPressed: _busy ? null : _previewNow,
                  child: const Text('Preview'),
                )
              else
                FilledButton(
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
  const _PreviewView({required this.preview});

  final ImportPreview preview;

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
        SelectableText('Origin: ${originLabel(artifact.source)}'),
        Text(
          preview.base == null
              ? 'Goes to app preferences, not the study.'
              : 'Checked against revision ${preview.base}. Nothing is applied yet; '
                    'nothing is sent anywhere.',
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
        const SizedBox(height: 8),
        Flexible(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: SelectableText(
                artifact.content,
                style: const TextStyle(fontFamily: 'VictorMono', fontSize: 12),
              ),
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
  const SolverPreviewView({
    super.key,
    required this.preview,
    required this.onApply,
    required this.onCancel,
  });

  final SolverPreview preview;
  final VoidCallback onApply;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = preview.request.context.model.source;
    final (removed, added) = changedLines(source, preview.proposedSource);
    final names = {
      ...preview.before.readings.keys,
      ...preview.after.readings.keys,
    }.toList()..sort();
    final mono = const TextStyle(fontFamily: 'VictorMono', fontSize: 12);
    final errors = preview.after.diagnostics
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
        for (final line in removed) Text('− $line', style: mono),
        for (final line in added) Text('+ $line', style: mono),
        const SizedBox(height: 8),
        Table(
          columnWidths: const {0: IntrinsicColumnWidth()},
          children: [
            const TableRow(children: [Text(''), Text('Before'), Text('After')]),
            for (final name in names)
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Text(name),
                  ),
                  Text(preview.before.readings[name]?.display ?? '—'),
                  Text(preview.after.readings[name]?.display ?? '—'),
                ],
              ),
          ],
        ),
        for (final d in errors)
          Text(d.message, style: TextStyle(color: theme.colorScheme.error)),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: onCancel, child: const Text('Cancel')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: errors.isEmpty ? onApply : null,
              child: const Text('Apply Model Edit'),
            ),
          ],
        ),
      ],
    );
  }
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
