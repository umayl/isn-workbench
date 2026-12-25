/// Cross-package interfaces. See app/WORKBENCH-CONTRACT.md.
library;

typedef StudyId = String;
typedef RevisionId = int;
typedef TrailId = String;

typedef SourceRange = ({String document, int start, int end});

enum DiagnosticSeverity { error, warning, info, hint }

/// A proved rewrite: replacing [range] with [replacement] fixes the diagnostic.
typedef DiagnosticFix = ({String title, SourceRange range, String replacement});

/// [fixes] are the core's proved rewrites, empty when it offers none. A hint
/// carries one only when the rewrite changes no reading.
typedef StudyDiagnostic = ({
  DiagnosticSeverity severity,
  String code,
  String message,
  SourceRange? range,
  List<DiagnosticFix> fixes,
});

/// The one document name for an imported file, so ranges from every
/// package compare equal: `github:owner/repo/path@sha` or `local:name#id`.
String importDocumentOf(ImportSource source) => switch (source) {
  PinnedRepositoryFile(
    :final owner,
    :final repository,
    :final path,
    :final sha,
  ) =>
    'github:$owner/$repository/$path@$sha',
  LocalImportFile(:final name, :final contentId) => 'local:$name#$contentId',
};

typedef ModelRevision = ({
  StudyId study,
  RevisionId id,
  String source,
  Map<String, String> inputs,
  List<ImportArtifact> imports,
});

typedef Draft = ({
  RevisionId base,
  int generation,
  String source,
  List<StudyDiagnostic> diagnostics,
});

/// `key` preserves exact identity; `number` is a projection, not identity.
typedef AxisCoordinate = ({String key, String display, double? number});
typedef AxisExtent = ({
  AxisCoordinate start,
  AxisCoordinate end,
  bool startClosed,
  bool endClosed,
  String? units,
  SourceRange evidence,
});

typedef OrbitBinding = ({
  String name,
  String expression,
  String rationale,
  List<SourceRange> evidence,
});

typedef OrbitOffer = ({
  String id,
  RevisionId revision,
  String view,
  List<OrbitBinding> bindings,
});

/// [spread] is VISN's scene `spread` (e.g. `{'stream': 'f', 'index': 'row'}`),
/// drawing one row per stream; `null` draws only the view's query.
typedef ViewState = ({
  String id,
  String label,
  String source,
  String query,
  Map<String, String>? spread,
  ImportArtifact? origin,
  OrbitOffer? acceptedBindings,
});

typedef TrailContext = ({
  ModelRevision model,
  ViewState view,
  AxisCoordinate coordinate,
});

typedef MarkProvenance = ({
  SourceRange? mark,
  Map<String, SourceRange> channels,
  Set<SourceRange>? dependencies,
});

enum MarkKind { dot, line, text }

typedef SceneMark = ({
  String id,
  MarkKind? kind,
  bool drawn,
  Map<String, double> positions,
  double? size,
  ({double r, double g, double b})? fill,
  String? text,
  MarkProvenance provenance,
});

enum ReadingKind { value, gap, empty, depends, unfinished, error }

typedef ReadingValue = ({
  ReadingKind kind,
  String display,
  bool? exact,
  /// The value exactly as the core keys it (`49/160`), when [exact].
  String? key,
  SourceRange? from,
});

typedef ReadRequest = ({int ticket, TrailContext context});
typedef ReadFrame = ({
  ReadRequest request,
  List<SceneMark> marks,
  Map<String, ReadingValue> readings,
  List<StudyDiagnostic> diagnostics,
});

typedef DraftCheck = ({
  int generation,
  List<StudyDiagnostic> diagnostics,
  Set<SourceRange>? affected,
});

abstract interface class StudyEngine {
  Future<DraftCheck> validate(ModelRevision base, Draft draft);
  Future<ReadFrame> read(ReadRequest request);
}

enum TrailKind { initial, modelEdit, revertingEdit, observation }

typedef TrailNode = ({
  TrailId id,
  TrailId? parent,
  TrailKind kind,
  TrailContext context,
  TrailId? reverts,
  String label,
  List<SourceRange> touched,
});

typedef TrailGraph = ({TrailId cursor, Map<TrailId, TrailNode> nodes});

abstract interface class TrailStore {
  Future<TrailGraph?> restore(StudyId study);
  Future<void> append(StudyId study, TrailNode node);
  Future<void> moveCursor(StudyId study, TrailId node);
}

enum ScrubPhase { start, move, end, keyboard }

sealed class WorkbenchAction {
  const WorkbenchAction();
}

final class EditSource extends WorkbenchAction {
  const EditSource(this.source);

  final String source;
}

final class ScrubTo extends WorkbenchAction {
  const ScrubTo(this.coordinate, this.phase);

  final AxisCoordinate coordinate;
  final ScrubPhase phase;
}

final class UndoModelEdit extends WorkbenchAction {
  const UndoModelEdit();
}

final class ReturnToTrail extends WorkbenchAction {
  const ReturnToTrail(this.node);

  final TrailId node;
}

final class InspectReading extends WorkbenchAction {
  const InspectReading(this.label, {this.touched = const []});

  final String label;
  final List<SourceRange> touched;
}

final class PreviewView extends WorkbenchAction {
  const PreviewView(this.view);

  final ViewState? view;
}

final class ChooseView extends WorkbenchAction {
  const ChooseView(this.view);

  final ViewState view;
}

final class AcceptOrbitBindings extends WorkbenchAction {
  const AcceptOrbitBindings(this.offer);

  final String offer;
}

final class ApplyImport extends WorkbenchAction {
  const ApplyImport(this.preview);

  final ImportPreview preview;
}

final class ApplySolver extends WorkbenchAction {
  const ApplySolver(this.preview);

  final SolverPreview preview;
}

typedef WorkbenchState = ({
  TrailContext displayed,
  Draft draft,
  AxisCoordinate selected,
  ReadFrame? frame,
  TrailGraph trail,
  Set<String> staleMarks,
  ViewState? preview,
  OrbitOffer? orbitOffer,
});

abstract interface class WorkbenchSession {
  WorkbenchState get state;
  Stream<WorkbenchState> get changes;
  Future<void> dispatch(WorkbenchAction action);
  Future<void> close();
}

enum ImportDestination { view, library, theme, data }

sealed class ImportSource {
  const ImportSource();
}

final class PinnedRepositoryFile extends ImportSource {
  const PinnedRepositoryFile(this.owner, this.repository, this.path, this.sha);

  final String owner;
  final String repository;
  final String path;
  final String sha;
}

final class LocalImportFile extends ImportSource {
  const LocalImportFile(this.name, this.contentId);

  final String name;
  final String contentId;
}

typedef ImportArtifact = ({
  ImportSource source,
  ImportDestination destination,
  String content,
});

typedef ImportRequest = ({
  ImportDestination destination,
  Uri? repositoryLink,
  ({String name, String content})? localFile,
  SourceRange? target,
});

/// [target] is the request's target range, carried so applying edits that place.
typedef ImportPreview = ({
  ImportArtifact artifact,
  RevisionId? base,
  SourceRange? target,
  List<StudyDiagnostic> diagnostics,
});

/// [stream] names the solver stream to call (`null`: the one matching the call's callee).
/// [arguments] are explicit named arguments, input name to expression, e.g. `{'h': '1/2'}`.
typedef SolveRequest = ({
  TrailContext context,
  SourceRange call,
  ImportArtifact solver,
  String? stream,
  Map<String, String> arguments,
});

/// [after] reads the proposed model; applying publishes its context's source and imports.
typedef SolverPreview = ({
  SolveRequest request,
  String proposedSource,
  ReadFrame before,
  ReadFrame after,
  List<StudyDiagnostic> diagnostics,
});

abstract interface class IntakeService {
  Future<ImportPreview> previewImport(
    ImportRequest request,
    TrailContext study,
  );
  Future<SolverPreview> previewSolver(SolveRequest request);

  /// The Orbit binding offer (§73 Q1) for [context]'s view, or `null` when nothing is free.
  /// [seen] are frames already read for it; [members] the streams the user chose to orbit.
  Future<OrbitOffer?> offerOrbit(
    TrailContext context, {
    Iterable<ReadFrame> seen,
    List<String>? members,
  });
}

enum BuiltInScheme { light, dark }

sealed class ThemeSelection {
  const ThemeSelection();
}

final class BuiltInTheme extends ThemeSelection {
  const BuiltInTheme(this.scheme);

  final BuiltInScheme scheme;
}

final class CommunityTheme extends ThemeSelection {
  const CommunityTheme(this.contentId);

  final String contentId;
}

typedef SharedSchemeTokens = ({
  Map<String, String> surface,
  Map<String, String> ink,
  Map<String, String> meaning,
  double hairline,
  String notationFace,
  Map<String, Object?> motion,
});

typedef WorkbenchPreferences = ({
  ThemeSelection theme,
  bool reduceMotion,
  Map<String, List<String>> commandBindings,
});

abstract interface class PreferencesStore {
  WorkbenchPreferences get current;
  Stream<WorkbenchPreferences> get changes;
  Future<void> save(WorkbenchPreferences preferences);
}
