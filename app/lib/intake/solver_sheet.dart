import 'package:flutter/material.dart';

import '../contracts/workbench.dart';
import '../trail/trail_graph.dart' show sameModel;
import 'intake_sheet.dart';
import 'local_files.dart';

Future<void> showSolver(
  BuildContext context, {
  required IntakeService service,
  required TrailContext Function() study,
  required SourceRange call,
  required Future<void> Function(SolverPreview) onApply,
  LocalFiles? files,
}) => showDialog<void>(
  context: context,
  barrierColor: Colors.transparent,
  builder: (context) => Dialog(
    shape: RoundedRectangleBorder(
      side: BorderSide(color: Theme.of(context).dividerColor),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720, maxHeight: 720),
      child: SolverSheet(
        service: service,
        study: study,
        call: call,
        onApply: onApply,
        files: files ?? localFiles,
      ),
    ),
  ),
);

class SolverSheet extends StatefulWidget {
  const SolverSheet({
    super.key,
    required this.service,
    required this.study,
    required this.call,
    required this.onApply,
    required this.files,
  });

  final IntakeService service;
  final TrailContext Function() study;
  final SourceRange call;
  final Future<void> Function(SolverPreview) onApply;
  final LocalFiles files;

  @override
  State<SolverSheet> createState() => _SolverSheetState();
}

class _SolverSheetState extends State<SolverSheet> {
  final _link = TextEditingController();
  final _stream = TextEditingController();
  final _arguments = TextEditingController();
  final _scroll = ScrollController();
  late final TrailContext _base = widget.study();
  ImportArtifact? _solver;
  List<PickedFile> _files = const [];
  SolverPreview? _preview;
  List<StudyDiagnostic> _diagnostics = const [];
  String? _problem;
  bool _busy = false;
  bool _applying = false;
  int _epoch = 0;

  void _changed() {
    if (_applying) return;
    ++_epoch;
    setState(() {
      _busy = false;
      _preview = null;
      _problem = null;
    });
  }

  bool get _current {
    final now = widget.study();
    return sameModel(_base.model, now.model) &&
        _base.view == now.view &&
        _base.coordinate.key == now.coordinate.key;
  }

  @override
  void dispose() {
    ++_epoch;
    _link.dispose();
    _stream.dispose();
    _arguments.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _resolve({PickedFile? file}) async {
    final link = _link.text.trim();
    if (file == null && link.isEmpty) {
      setState(() => _problem = 'Paste a GitHub file link first.');
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _problem = null;
      _preview = null;
      _solver = null;
      _diagnostics = const [];
    });
    try {
      final result = await widget.service.previewImport((
        destination: ImportDestination.library,
        repositoryLink: file == null ? Uri.parse(link) : null,
        localFile: file,
        target: null,
      ), _base);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _diagnostics = result.diagnostics;
        if (!result.diagnostics.any(
          (d) => d.severity == DiagnosticSeverity.error,
        )) {
          _solver = result.artifact;
        }
      });
    } on Object catch (error) {
      if (mounted && epoch == _epoch) setState(() => _problem = '$error');
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _chooseFile() async {
    try {
      final files = await widget.files.chooseFiles();
      if (!mounted || files.isEmpty) return;
      if (files.length == 1) {
        await _resolve(file: files.single);
      } else {
        _changed();
        setState(() {
          _files = files;
          _solver = null;
        });
      }
    } on Object catch (error) {
      if (mounted) setState(() => _problem = 'Cannot read that file: $error');
    }
  }

  Map<String, String> _parseArguments() {
    final values = <String, String>{};
    for (final line in _arguments.text.split('\n')) {
      if (line.trim().isEmpty) continue;
      final equals = line.indexOf('=');
      if (equals <= 0 || line.substring(equals + 1).trim().isEmpty) {
        throw const FormatException('Write one name = expression per line.');
      }
      final name = line.substring(0, equals).trim();
      if (values.containsKey(name)) {
        throw FormatException('Input $name is listed twice.');
      }
      values[name] = line.substring(equals + 1).trim();
    }
    return values;
  }

  Future<void> _makePreview() async {
    final solver = _solver;
    if (solver == null) {
      setState(() => _problem = 'Choose a solver library first.');
      return;
    }
    if (!_current) {
      setState(
        () => _problem =
            'The study, view or coordinate changed. Close and start again.',
      );
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _problem = null;
      _preview = null;
    });
    try {
      final result = await widget.service.previewSolver((
        context: _base,
        call: widget.call,
        solver: solver,
        stream: _stream.text.trim().isEmpty ? null : _stream.text.trim(),
        arguments: _parseArguments(),
      ));
      if (!mounted || epoch != _epoch) return;
      if (!_current) {
        setState(
          () => _problem =
              'The study, view or coordinate changed. Close and start again.',
        );
        return;
      }
      if (_scroll.hasClients) _scroll.jumpTo(0);
      setState(() => _preview = result);
    } on Object catch (error) {
      if (mounted && epoch == _epoch) setState(() => _problem = '$error');
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    if (_applying) return;
    final preview = _preview;
    if (preview == null || !_current) {
      setState(
        () => _problem =
            'The study, view or coordinate changed. Close and start again.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _applying = true;
    });
    try {
      await widget.onApply(preview);
      if (mounted) Navigator.of(context).pop();
    } on Object catch (error) {
      if (mounted) setState(() => _problem = '$error');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _applying = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _base.model.source;
    final selection = source.substring(widget.call.start, widget.call.end);
    final imported = _base.model.imports
        .where((a) => a.destination == ImportDestination.library)
        .toList();
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Solve with…', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              controller: _scroll,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_preview case final preview?)
                    SolverPreviewView(preview: preview)
                  else ...[
                    const Text('Selected call'),
                    PreviewText(
                      selection,
                      style: const TextStyle(fontFamily: 'VictorMono'),
                    ),
                    if (imported.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text('Libraries in this study'),
                      for (final artifact in imported)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              shape: const RoundedRectangleBorder(),
                            ),
                            onPressed: _busy
                                ? null
                                : () {
                                    _changed();
                                    setState(() {
                                      _solver = artifact;
                                      _files = const [];
                                      _diagnostics = const [];
                                    });
                                  },
                            child: Text(
                              '${identical(_solver, artifact) ? '● ' : ''}${originLabel(artifact.source)}',
                            ),
                          ),
                        ),
                    ],
                    TextField(
                      controller: _link,
                      decoration: const InputDecoration(
                        labelText: 'GitHub solver file link',
                      ),
                      onChanged: (_) {
                        _changed();
                        _solver = null;
                        _files = const [];
                      },
                      onSubmitted: (_) => _resolve(),
                    ),
                    Wrap(
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(
                            shape: const RoundedRectangleBorder(),
                          ),
                          onPressed: _busy ? null : _resolve,
                          child: const Text('Resolve file'),
                        ),
                        if (widget.files.canChoose)
                          TextButton(
                            style: TextButton.styleFrom(
                              shape: const RoundedRectangleBorder(),
                            ),
                            onPressed: _busy ? null : _chooseFile,
                            child: const Text('Choose file…'),
                          ),
                      ],
                    ),
                    if (_files.length > 1) ...[
                      const Text('Choose a file'),
                      for (final file in _files)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              shape: const RoundedRectangleBorder(),
                            ),
                            onPressed: _busy
                                ? null
                                : () => _resolve(file: file),
                            child: Text(file.name),
                          ),
                        ),
                    ],
                    for (final d in _diagnostics)
                      Text('${d.severity.name}: ${d.message}'),
                    if (_solver case final solver?) ...[
                      PreviewText('Solver: ${originLabel(solver.source)}'),
                      TextField(
                        controller: _stream,
                        decoration: const InputDecoration(
                          labelText:
                              'Solver stream (blank uses the current callee)',
                        ),
                        onChanged: (_) => _changed(),
                      ),
                      TextField(
                        controller: _arguments,
                        minLines: 1,
                        maxLines: 5,
                        decoration: const InputDecoration(
                          labelText: 'Additional inputs, one name = expression per line',
                          hintText: 'name = expression',
                        ),
                        onChanged: (_) => _changed(),
                      ),
                      const Text(
                        'No inputs or step width are supplied for you.',
                      ),
                      const SizedBox(height: 12),
                      const Text('Exact library source'),
                      PreviewText(
                        solver.content,
                        style: const TextStyle(fontFamily: 'VictorMono'),
                      ),
                    ],
                    if (_busy)
                      Semantics(
                        liveRegion: true,
                        child: const Text('Checking…'),
                      ),
                  ],
                  if (_problem case final problem?)
                    Semantics(liveRegion: true, child: Text(problem)),
                ],
              ),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              if (_preview case final preview?) ...[
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          if (_scroll.hasClients) _scroll.jumpTo(0);
                          setState(() {
                            _preview = null;
                            _problem = null;
                          });
                        },
                  child: const Text('Back'),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    shape: const RoundedRectangleBorder(),
                  ),
                  onPressed:
                      _busy ||
                          sameModel(
                            _base.model,
                            preview.after.request.context.model,
                          ) ||
                          preview.diagnostics.any(
                            (d) => d.severity == DiagnosticSeverity.error,
                          )
                      ? null
                      : _apply,
                  child: const Text('Apply Model Edit'),
                ),
              ] else
                TextButton(
                  style: TextButton.styleFrom(
                    shape: const RoundedRectangleBorder(),
                  ),
                  onPressed: _busy || _solver == null ? null : _makePreview,
                  child: const Text('Preview model edit'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
