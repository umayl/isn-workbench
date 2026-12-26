import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/trail/trail_impact.dart';

/// A stand-in for the study package, with an explicit position input.
final class FakeStudyEngine implements StudyEngine {
  static final _entry = RegExp(
    r'^height\(position\) \{\n\t\[0ₜ ⇒ 5ₜ\] : (\d+) - position,\n\}\n\n$',
  );

  int reads = 0;

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) async {
    final ok = _entry.hasMatch(draft.source);
    final document = 'draft:${draft.generation}';
    final at = draft.source.indexOf(' : ');
    return (
      generation: draft.generation,
      diagnostics: ok
          ? const <StudyDiagnostic>[]
          : [
              (
                fixes: const <DiagnosticFix>[],
                severity: DiagnosticSeverity.error,
                code: 'syntax',
                message: 'expected an expression',
                range: (
                  document: document,
                  start: at < 0 ? 0 : at + 3,
                  end: draft.source.length,
                ),
              ),
            ],
      affected: null,
    );
  }

  @override
  Future<ReadFrame> read(ReadRequest request) async {
    reads++;
    final (:model, :view, :coordinate) = request.context;
    final match = _entry.firstMatch(model.source)!;
    final height = int.parse(match.group(1)!) - coordinate.number!;
    final start = model.source.indexOf(' : ') + 3;
    final entry = (
      document: revisionDocument(model),
      start: start,
      end: model.source.indexOf(',', start),
    );
    final display = height == height.roundToDouble()
        ? '${height.round()}'
        : '$height';
    return (
      request: request,
      marks: <SceneMark>[
        (
          id: '0',
          kind: MarkKind.dot,
          drawn: true,
          positions: {'x': coordinate.number!, 'y': height},
          size: null,
          fill: null,
          text: null,
          provenance: (
            mark: entry,
            channels: {'x': entry, 'y': entry},
            dependencies: {entry},
          ),
        ),
      ],
      readings: <String, ReadingValue>{
        'height': (
          kind: ReadingKind.value,
          display: display,
          exact: true,
          key: null,
          from: entry,
        ),
      },
      diagnostics: const <StudyDiagnostic>[],
    );
  }
}

String heightModel(int height) =>
    'height(position) {\n\t[0ₜ ⇒ 5ₜ] : $height - position,\n}\n\n';

const lanes = (
  id: 'lanes',
  label: 'View: Lanes',
  source: 'lanes(position) {\n  [⇒] : { mark: dot, x: position, y: height(position) },\n}\n',
  query: 'lanes({coordinate})',
  origin: null,
  spread: null,
  acceptedBindings: null,
);

const zero = (key: '0', display: '0', number: 0.0);
const two = (key: '2', display: '2', number: 2.0);

TrailContext initialContext(String study, {int height = 10}) => (
  model: (
    study: study,
    id: 1,
    source: heightModel(height),
    inputs: const <String, String>{},
    imports: const <ImportArtifact>[],
  ),
  view: lanes,
  coordinate: zero,
);
