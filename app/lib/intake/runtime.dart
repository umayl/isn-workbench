import 'package:isn_core/isn_core.dart';

import '../contracts/workbench.dart';
import '../study/engine.dart';
import 'fetch.dart';
import 'github.dart';
import 'intake_issue.dart';
import 'intake_service.dart';

/// Private core lines keep previews from superseding the live canvas.
final class IntakeRuntime {
  IntakeRuntime._(this.core, this.engine, this.service);

  final IsnCore core;
  final IsnStudyEngine engine;
  final CoreIntakeService service;

  static Future<IntakeRuntime> open({
    String? module,
    Map<String, String> queries = const {},
  }) async {
    final core = await IsnCore.open(module: module);
    try {
      final engine = await IsnStudyEngine.open(
        module: module,
        queries: queries,
      );
      return IntakeRuntime._(
        core,
        engine,
        CoreIntakeService(
          respond: respondThrough(core),
          engine: _PreviewEngine(engine, queries),
          repositories: RepositoryResolver(
            fetch: platformFetch,
            cache: platformImportCache(),
          ),
        ),
      );
    } catch (_) {
      await core.close();
      rethrow;
    }
  }

  Future<void> close() async {
    await engine.close();
    await core.close();
  }
}

final class _PreviewEngine implements StudyEngine {
  _PreviewEngine(this.engine, this.queries);
  final IsnStudyEngine engine;
  final Map<String, String> queries;

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) =>
      engine.validate(base, draft);

  @override
  Future<ReadFrame> read(ReadRequest request) => engine.readWithQueries(
    request,
    queries,
    includeUnlisted: queries.keys.toSet(),
  );
}
