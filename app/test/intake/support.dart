import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/intake/intake_issue.dart';
import 'package:isn_workbench/intake/intake_service.dart';
import 'package:isn_workbench/intake/layers.dart';
import 'package:isn_workbench/study/coordinate_query.dart';

/// The real native core, built by `dart run tool\build_bridge.dart native` in packages\isn_core.
Future<IsnCore> openNativeCore() async {
  final library = Platform.isWindows
      ? 'isn_bridge.dll'
      : Platform.isMacOS
      ? 'libisn_bridge.dylib'
      : 'libisn_bridge.so';
  final core = await IsnCore.open(
    module: Directory.current.uri
        .resolve('../packages/isn_core/build/$library')
        .toFilePath(),
  );
  addTearDown(core.close);
  return core;
}

/// Reads every input-free stream of the study's own source through the composed layers, so
/// tests see the real core's readings of imports.
final class LayeredTestEngine implements StudyEngine {
  LayeredTestEngine(this.respond, {this.queries = const {}});

  final CoreRespond respond;
  final Map<String, String> queries;

  @override
  Future<DraftCheck> validate(ModelRevision base, Draft draft) =>
      throw UnimplementedError();

  @override
  Future<ReadFrame> read(ReadRequest request) async {
    final model = request.context.model;
    final program = await LayeredProgram.compose(respond, modelLayers(model));
    final own = program.streams[studyDocument(model)]!;
    final readings = <String, ReadingValue>{};
    for (final stream in own) {
      if (stream.params.isNotEmpty && !queries.containsKey(stream.name)) {
        continue;
      }
      final json = jsonDecode(
        await respond(
          jsonEncode({
            'source': program.source,
            'query': coordinateQuery(
              queries[stream.name] ?? stream.name,
              request.context.coordinate.key,
            ),
            'at': request.context.coordinate.key,
          }),
        ),
      ) as Map<String, dynamic>;
      final reading = json['reading'] as Map<String, dynamic>?;
      final value = reading?['value'] as Map<String, dynamic>?;
      final from = reading?['from'] as Map<String, dynamic>?;
      readings[stream.name] = (
        kind: reading?['kind'] == 'value'
            ? ReadingKind.value
            : ReadingKind.error,
        display: json['display'] as String? ?? '',
        exact: value?['exact'] as bool?,
        key: null,
        from: from == null
            ? null
            : program.locate(
                utf16Offset(program.source, from['start'] as int),
                utf16Offset(program.source, from['end'] as int),
              ),
      );
    }
    return (
      request: request,
      marks: const <SceneMark>[],
      readings: readings,
      diagnostics: await program.check(respond),
    );
  }
}

TrailContext contextOf(
  String source, {
  List<ImportArtifact> imports = const [],
  String at = '1',
  int id = 1,
}) => (
  model: (
    study: 'study',
    id: id,
    source: source,
    inputs: const {},
    imports: imports,
  ),
  view: (
    id: 'none',
    label: 'View: none',
    source: '',
    query: '',
    origin: null,
    spread: null,
    acceptedBindings: null,
  ),
  coordinate: (key: at, display: at, number: double.tryParse(at)),
);
