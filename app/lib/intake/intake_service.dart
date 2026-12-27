import 'dart:async';

import '../contracts/workbench.dart';
import 'bindings.dart';
import 'content_id.dart';
import 'github.dart';
import 'intake_issue.dart';
import 'layers.dart';
import 'manifest.dart';
import 'solver.dart';
import 'theme_check.dart';

/// The document name the intake uses for a study's own source at a revision.
String studyDocument(ModelRevision model) => '${model.study}:${model.id}';

/// The model's layers in order: its imports that take part in the program (libraries and data,
/// in manifest order, local files where they were added), then the study's own source, so the
/// study's own definitions are the top layer. Views and themes are not program layers.
List<Layer> modelLayers(ModelRevision model, {String? document}) => [
  for (final artifact in model.imports)
    if (artifact.destination == ImportDestination.library ||
        artifact.destination == ImportDestination.data)
      (document: documentOf(artifact.source), source: artifact.content),
  (document: document ?? studyDocument(model), source: model.source),
];

/// [IntakeService] over the ISN core.
///
/// [respond] should be a core line of its own and [engine] an engine of its own: both answer
/// the latest request, and previews must not drop the canvas's reads.
final class CoreIntakeService implements IntakeService {
  CoreIntakeService({
    required this.respond,
    required this.engine,
    required this.repositories,
  });

  final CoreRespond respond;
  final StudyEngine engine;
  final RepositoryResolver repositories;
  int _ticket = 0;

  @override
  Future<ImportPreview> previewImport(
    ImportRequest request,
    TrailContext study,
  ) async {
    final (source, content) = await _fetch(request);
    final artifact = (
      source: source,
      destination: request.destination,
      content: content,
    );
    final model = study.model;
    final diagnostics = <StudyDiagnostic>[];
    final document = documentOf(source);
    if (content.trim().isEmpty) {
      diagnostics.add((
        fixes: const <DiagnosticFix>[],
        severity: DiagnosticSeverity.error,
        code: 'import-empty',
        message: '$document is empty.',
        range: null,
      ));
    }

    switch (request.destination) {
      case ImportDestination.theme:
        diagnostics.addAll(checkTheme(document, content));
        return (
          artifact: artifact,
          base: null,
          target: request.target,
          diagnostics: List<StudyDiagnostic>.unmodifiable(diagnostics),
        );
      case ImportDestination.view:
        final layers = [
          ...modelLayers(model),
          (document: document, source: content),
        ];
        final program = await LayeredProgram.compose(respond, layers);
        diagnostics.addAll(await program.check(respond));
        if ((program.streams[document] ?? const []).isEmpty) {
          diagnostics.add((
            fixes: const <DiagnosticFix>[],
            severity: DiagnosticSeverity.error,
            code: 'view-empty',
            message: '$document defines no view stream to draw with.',
            range: null,
          ));
        }
      case ImportDestination.library || ImportDestination.data:
        final (imports, replaced) = _withImport(model.imports, artifact);
        if (replaced case final old?) {
          diagnostics.add((
            fixes: const <DiagnosticFix>[],
            severity: DiagnosticSeverity.info,
            code: 'import-update',
            message:
                'Replaces ${documentOf(old.source)} in the same layer position.',
            range: null,
          ));
        }
        if (model.imports.any(
          (a) =>
              sameSource(a.source, source) &&
              a.destination == artifact.destination &&
              a.content == artifact.content,
        )) {
          diagnostics.add((
            fixes: const <DiagnosticFix>[],
            severity: DiagnosticSeverity.info,
            code: 'import-present',
            message: '$document is already imported; applying changes nothing.',
            range: null,
          ));
        }
        final program = await LayeredProgram.compose(
          respond,
          modelLayers((
            study: model.study,
            id: model.id,
            source: model.source,
            inputs: model.inputs,
            imports: imports,
          ), document: studyDocument(model)),
        );
        diagnostics.addAll(await program.check(respond));
        if ((program.streams[document] ?? const []).isEmpty) {
          diagnostics.add((
            fixes: const <DiagnosticFix>[],
            severity: DiagnosticSeverity.error,
            code: 'import-defines-nothing',
            message: '$document defines no streams.',
            range: null,
          ));
        }
    }
    return (
      artifact: artifact,
      base: model.id,
      target: request.target,
      diagnostics: List<StudyDiagnostic>.unmodifiable(diagnostics),
    );
  }

  Future<(ImportSource, String)> _fetch(ImportRequest request) async {
    final link = request.repositoryLink;
    final local = request.localFile;
    if ((link == null) == (local == null)) {
      throw const IntakeIssue(
        IntakeProblem.invalidLink,
        'Give either a GitHub link or a file, not both or neither.',
      );
    }
    if (local != null) {
      if (local.content.contains('\u0000')) {
        throw IntakeIssue(
          IntakeProblem.wrongKind,
          '${local.name} is not text.',
        );
      }
      return (
        LocalImportFile(local.name, contentIdOf(local.content)),
        local.content,
      );
    }
    final parsed = parseRepositoryLink(link!);
    if (parsed == null) {
      throw IntakeIssue(
        IntakeProblem.invalidLink,
        '`$link` is not a GitHub file link or owner/repo/path@commit.',
      );
    }
    final (file, content) = await repositories.resolve(parsed);
    return (file, content);
  }

  /// [imports] with [artifact] added at the end, or in place of the same repository path at
  /// another commit; the replaced artifact is returned so the preview can name it.
  static (List<ImportArtifact>, ImportArtifact?) _withImport(
    List<ImportArtifact> imports,
    ImportArtifact artifact,
  ) {
    final source = artifact.source;
    for (final (i, existing) in imports.indexed) {
      if (sameSource(existing.source, source)) {
        if (existing.destination == artifact.destination &&
            existing.content == artifact.content) {
          return (imports, null);
        }
        return ([...imports]..[i] = artifact, existing);
      }
    }
    if (source is PinnedRepositoryFile) {
      for (final (i, existing) in imports.indexed) {
        if (existing.source case final PinnedRepositoryFile old
            when old.owner == source.owner &&
                old.repository == source.repository &&
                old.path == source.path) {
          return ([...imports]..[i] = artifact, existing);
        }
      }
    }
    return ([...imports, artifact], null);
  }

  /// The model inputs that applying [preview] to [model] produces: the import list for the
  /// shell's `ApplyImport` model edit. Throws [IntakeProblem.stale] if [model] is not the base.
  static List<ImportArtifact> appliedImports(
    ModelRevision model,
    ImportPreview preview,
  ) {
    requireCurrent(preview.base, model);
    return List.unmodifiable(_withImport(model.imports, preview.artifact).$1);
  }

  /// Rejects an apply whose base revision is no longer [displayed].
  static void requireCurrent(RevisionId? base, ModelRevision displayed) {
    if (base != null && base != displayed.id) {
      throw IntakeIssue(
        IntakeProblem.stale,
        'This preview was made for revision $base; revision ${displayed.id} is '
        'showing now. Preview it again.',
      );
    }
  }

  /// Read both models on the same view and coordinate without publishing either.
  Future<({ReadFrame before, ReadFrame after})> previewImportReadings(
    ImportPreview preview,
    TrailContext context,
  ) async {
    final model = context.model;
    final imports = appliedImports(model, preview);
    final after = (
      model: (
        study: model.study,
        id: model.id,
        source: model.source,
        inputs: model.inputs,
        imports: imports,
      ),
      view: context.view,
      coordinate: context.coordinate,
    );
    final before = await engine.read((ticket: --_ticket, context: context));
    final next = await engine.read((ticket: --_ticket, context: after));
    return (before: before, after: next);
  }

  /// Previews swapping the call's solver for [SolveRequest.stream] of [SolveRequest.solver] (by
  /// default the stream named like the call's callee). Inputs carry over by name; nothing is
  /// defaulted or chosen for the user.
  @override
  Future<SolverPreview> previewSolver(SolveRequest request) async {
    final context = request.context;
    final model = context.model;
    final source = model.source;
    if (request.call.document != studyDocument(model) ||
        request.call.start < 0 ||
        request.call.end > source.length ||
        request.call.start >= request.call.end) {
      throw const IntakeIssue(
        IntakeProblem.wrongKind,
        'The call is outside the study source.',
      );
    }
    final call = parseCall(source, request.call.start, request.call.end);
    final solverDocument = documentOf(request.solver.source);
    final outline = await outlineOf(
      respond,
      solverDocument,
      request.solver.content,
    );
    if (outline.diagnostics.any(
      (d) => d.severity == DiagnosticSeverity.error,
    )) {
      throw IntakeIssue(
        IntakeProblem.unreadable,
        '$solverDocument has errors: '
        '${outline.diagnostics.firstWhere((d) => d.severity == DiagnosticSeverity.error).message}',
      );
    }
    final callee = source.substring(call.callee.start, call.callee.end);
    final solver = solverStream(
      outline.streams,
      request.stream ?? callee,
      solverDocument,
    );
    final program = await LayeredProgram.compose(respond, modelLayers(model));
    final definition = program.streams.values
        .expand((streams) => streams)
        .where((s) => s.name == callee)
        .lastOrNull;
    final proposed = proposeSolverSource(
      source,
      call,
      solver: solver,
      calleeInputs: definition?.params.map((p) => p.name).toList(),
      arguments: request.arguments,
    );
    final imports = List<ImportArtifact>.unmodifiable(
      _withImport(model.imports, (
        source: request.solver.source,
        destination: ImportDestination.library,
        content: request.solver.content,
      )).$1,
    );
    final after = (
      model: (
        study: model.study,
        id: model.id,
        source: proposed,
        inputs: model.inputs,
        imports: imports,
      ),
      view: context.view,
      coordinate: context.coordinate,
    );
    final before = await engine.read((ticket: --_ticket, context: context));
    final next = await engine.read((ticket: --_ticket, context: after));
    return (
      request: request,
      proposedSource: proposed,
      before: before,
      after: next,
      diagnostics: next.diagnostics,
    );
  }

  /// The Orbit binding offer (§73 Q1) for what [context] displays, or `null` when there is none.
  ///
  /// Only Orbit's free inputs that the view's source uses and that nothing binds are offered:
  /// not the view itself, not any program layer, not the model's inputs. Members are [members]
  /// when the user chose them, else every stream of the study's own source. [seen]
  /// is what has been read so far; only frames of the displayed revision count.
  @override
  Future<OrbitOffer?> offerOrbit(
    TrailContext context, {
    Iterable<ReadFrame> seen = const [],
    List<String>? members,
  }) async {
    final model = context.model;
    final view = context.view;
    final used = {
      for (final name in [orbitRadius, orbitTurn])
        if (RegExp(
          '(?<![\\w])$name(?![\\w])',
          unicode: true,
        ).hasMatch(view.source))
          name,
    };
    if (used.isEmpty) return null;
    final document = studyDocument(model);
    final bound = <String>{...model.inputs.keys};
    for (final layer in [
      ...modelLayers(model, document: document),
      (document: 'view:${view.id}', source: view.source),
    ]) {
      final outline = await outlineOf(respond, layer.document, layer.source);
      bound.addAll(outline.streams.map((s) => s.name));
    }
    final unbound = used.difference(bound);
    if (unbound.isEmpty) return null;
    final own = await outlineOf(respond, document, model.source);
    return offerOrbitBindings(
      respond: respond,
      context: context,
      document: document,
      unbound: unbound,
      members: members ?? [for (final s in own.streams) s.name],
      seen: seen,
    );
  }

  /// The names [artifact] defines that the study's own source still mentions, so removing it
  /// is shown as "still in use" (§75 F) rather than silently unbinding them.
  Future<List<String>> namesInUse(
    ModelRevision model,
    ImportArtifact artifact,
  ) async {
    final defined = (await outlineOf(
      respond,
      documentOf(artifact.source),
      artifact.content,
    )).streams.map((s) => s.name).toSet();
    final own = (await outlineOf(
      respond,
      studyDocument(model),
      model.source,
    )).streams.map((s) => s.name).toSet();
    final mentioned = RegExp(
      r'[^\W\d][\w]*',
      unicode: true,
    ).allMatches(model.source).map((m) => m[0]!).toSet();
    return [
      for (final name in defined)
        if (!own.contains(name) && mentioned.contains(name)) name,
    ]..sort();
  }

  /// Resolves every entry of [manifest] to its exact pinned contents, in layer order.
  Future<List<ImportArtifact>> resolveManifest(Manifest manifest) async {
    if (manifest.diagnostics.any(
      (d) => d.severity == DiagnosticSeverity.error,
    )) {
      throw IntakeIssue(
        IntakeProblem.unreadable,
        '${manifest.document}: ${manifest.diagnostics.first.message}',
      );
    }
    return List.unmodifiable([
      for (final entry in manifest.entries)
        (
          source: entry.file,
          destination: ImportDestination.library,
          content: await repositories.contents(entry.file),
        ),
    ]);
  }
}
