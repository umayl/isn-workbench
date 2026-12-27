import 'dart:convert';

import '../contracts/workbench.dart';
import '../editor/source_semantics.dart';
import '../intake/intake_issue.dart';
import '../intake/layers.dart';
import '../study/composition.dart';
import 'share_link.dart';

const _metadataStart = '// Workbench metadata (version 1)';
const _metadataEnd = '// End workbench metadata';

final class TrailDocumentException implements Exception {
  const TrailDocumentException(this.message, {this.line});
  final String message;
  final int? line;
  @override
  String toString() => line == null ? message : 'Line $line: $message';
}

typedef TrailDocument = ({String text, bool excludesDraft});
typedef TrailDocumentWarning = ({String message, int line});

/// Writes the recorded, valid revisions, not a draft that has not been
/// published to the trail. The caller must show [TrailDocument.excludesDraft].
Future<TrailDocument> writeTrailDocument({
  required SharedTrail shared,
  required String draftSource,
  required CoreRespond respond,
}) async {
  if (shared.scope != ShareScope.trail) {
    throw const TrailDocumentException('Save trail requires the full trail.');
  }
  final payload = encodeSharedPayload(shared);
  final plan = await _versionPlan(shared, respond);
  final versions = plan.versions;
  final writer = plan.writer;
  final ids = shared.graph.nodes.keys.toList();
  final positions = <TrailId, int>{
    for (var i = 0; i < ids.length; i++) ids[i]: i,
  };
  final viewName = RegExp(r'^[\p{L}_][\p{L}\p{N}_]*$', unicode: true);
  final identifier = RegExp(r'[\p{L}_][\p{L}\p{N}_]*', unicode: true);
  final out = StringBuffer()
    ..writeln('// ISN trail: the coordinate is the recorded step.')
    ..writeln('// trail records choices; defs names the live versions.')
    ..writeln('// Open in the workbench to restore its full context.')
    ..writeln()
    ..writeln('trail() {');
  for (var i = 0; i < ids.length; i++) {
    final node = shared.graph.nodes[ids[i]]!;
    final view = node.context.view.id;
    if (!viewName.hasMatch(view) || view == 'trail' || view == 'defs') {
      throw TrailDocumentException(
        'View ID "$view" cannot be represented in an ISN trail.',
      );
    }
    final names = versions[node.context.model.id]!;
    if (identifier
        .allMatches(node.context.coordinate.key)
        .map((match) => match[0]!)
        .any(
          (name) =>
              names.containsKey(name) || name == 'trail' || name == 'defs',
        )) {
      throw TrailDocumentException(
        'The coordinate at step $i depends on a definition; this trail format cannot pin it yet.',
      );
    }
    final bindings = node.context.model.inputs.entries
        .map((e) {
          final version = names[e.key];
          if (version == null) {
            throw TrailDocumentException(
              'The binding ${e.key} at step $i has no stored definition.',
            );
          }
          return '${e.key}: $version';
        })
        .join(', ');
    out.write(
      '    [${i}_t]: { cursor: ${node.context.coordinate.key}, view: $view',
    );
    if (node.parent != null) out.write(', parent: ${positions[node.parent]}');
    if (bindings.isNotEmpty) out.write(', bindings: { $bindings }');
    out.writeln(', format: 1 },');
  }
  out
    ..writeln('}')
    ..writeln()
    ..writeln('defs() {');
  for (var i = 0; i < ids.length; i++) {
    final node = shared.graph.nodes[ids[i]]!;
    final names = versions[node.context.model.id]!;
    out.writeln(
      '    [${i}_t]: { ${names.entries.map((e) => '${e.key}: ${e.value}').join(', ')} },',
    );
  }
  out
    ..writeln('}')
    ..writeln();
  for (final definition in writer.definitions) {
    out
      ..writeln(definition)
      ..writeln();
  }
  out.writeln(_metadataStart);
  final metadata = jsonDecode(payload) as Map<String, dynamic>;
  metadata['trail'] = jsonDecode(metadata['trail'] as String);
  metadata['active'] = jsonDecode(metadata['active'] as String);
  final pretty = const JsonEncoder.withIndent('  ').convert(metadata);
  for (final line in pretty.split('\n')) {
    out.writeln('// $line');
  }
  out.writeln(_metadataEnd);
  final text = out.toString();
  await _checked(respond, text, 'The trail cannot be represented as valid ISN');
  return (text: text, excludesDraft: draftSource != shared.active.model.source);
}

Future<({Map<int, Map<String, String>> versions, _VersionWriter writer})>
_versionPlan(SharedTrail shared, CoreRespond respond) async {
  final snapshots = <int, _Program>{};
  for (final node in shared.graph.nodes.values) {
    final model = node.context.model;
    if (!snapshots.containsKey(model.id)) {
      snapshots[model.id] = await _program(model, respond);
    }
  }

  // Generated names must not capture any authored or free identifier.
  final reserved = <String>{'trail', 'defs'};
  for (final program in snapshots.values) {
    reserved.addAll(program.names);
  }
  final identifier = RegExp(r'[\p{L}_][\p{L}\p{N}_]*', unicode: true);
  for (final node in shared.graph.nodes.values) {
    reserved.add(node.context.view.id);
    reserved.addAll(
      identifier.allMatches(node.context.coordinate.key).map((m) => m[0]!),
    );
  }
  final writer = _VersionWriter(reserved);
  final versions = <int, Map<String, String>>{};
  for (final entry in snapshots.entries) {
    versions[entry.key] = writer.add(entry.value);
  }
  return (versions: versions, writer: writer);
}

/// Restores exact metadata and applies supported edits to stored definitions.
Future<SharedTrail> readTrailDocument(
  String text,
  CoreRespond respond, {
  void Function(TrailDocumentWarning warning)? onWarning,
}) async {
  text = text.replaceAll('\r\n', '\n');
  await _checked(respond, text, 'The trail is not valid ISN');
  final start = text.lastIndexOf('$_metadataStart\n');
  final end = text.indexOf('$_metadataEnd\n', start < 0 ? 0 : start);
  if (start < 0 || end < 0) {
    throw const TrailDocumentException('Missing workbench trail metadata.');
  }
  final lines = text
      .substring(start + _metadataStart.length + 1, end)
      .split('\n');
  if (lines.last.isEmpty) lines.removeLast();
  if (lines.any((line) => !line.startsWith('// '))) {
    throw const TrailDocumentException('Malformed workbench trail metadata.');
  }
  final SharedTrail shared;
  try {
    final metadata = jsonDecode(
      lines.map((line) => line.substring(3)).join('\n'),
    ) as Map<String, dynamic>;
    metadata['trail'] = jsonEncode(metadata['trail']);
    metadata['active'] = jsonEncode(metadata['active']);
    shared = decodeSharedPayload(jsonEncode(metadata));
  } on Object catch (error) {
    throw TrailDocumentException('Invalid workbench metadata: $error');
  }
  final canonical = await writeTrailDocument(
    shared: shared,
    draftSource: shared.active.model.source,
    respond: respond,
  );
  if (canonical.text != text) {
    final before = await outlineOf(respond, 'trail', canonical.text);
    final after = await outlineOf(respond, 'trail', text);
    final known = before.streams.map((stream) => stream.name).toSet();
    final extras = after.streams
        .where((stream) => !known.contains(stream.name))
        .toList();
    if (extras.isNotEmpty) {
      final sourceModel = shared.active.model;
      final program = await _program((
        study: sourceModel.study,
        id: sourceModel.id,
        source: text,
        inputs: const <String, String>{},
        imports: const <ImportArtifact>[],
      ), respond);
      final referenced = {
        for (final definition in program.definitions)
          ...definition.dependencies,
      };
      final extraEdits = <_TextEdit>[];
      final warnings = <TrailDocumentWarning>[];
      for (final stream in extras) {
        if (!RegExp(r'_\d+$').hasMatch(stream.name) ||
            referenced.contains(stream.name)) {
          throw TrailDocumentException(
            'The additional definition ${stream.name} is not an unused stored version.',
            line:
                '\n'.allMatches(text.substring(0, stream.span.start)).length +
                1,
          );
        }
        extraEdits.add((
          start: stream.span.start,
          end: stream.span.end,
          replacement: '',
        ));
        warnings.add((
          message:
              'Unused version ${stream.name} will not be retained in the opened study.',
          line:
              '\n'.allMatches(text.substring(0, stream.span.start)).length + 1,
        ));
      }
      if (onWarning == null) {
        final warning = warnings.first;
        throw TrailDocumentException(warning.message, line: warning.line);
      }
      final reduced = _replace(
        text,
        extraEdits,
      ).replaceAll(RegExp(r'\n{3,}'), '\n\n');
      final normalizedCanonical = canonical.text.replaceAll(
        RegExp(r'\n{3,}'),
        '\n\n',
      );
      SharedTrail? result;
      if (reduced == normalizedCanonical) {
        result = shared;
      } else {
        result = await _applyVersionEdits(
          shared,
          canonical.text,
          reduced,
          respond,
          onWarning: onWarning,
        );
      }
      if (result != null) {
        for (final warning in warnings) {
          onWarning(warning);
        }
        return result;
      }
    }
    final edited = await _applyVersionEdits(
      shared,
      canonical.text,
      text,
      respond,
      onWarning: onWarning,
    );
    if (edited != null) return edited;
    final actualLines = text.split('\n');
    final expectedLines = canonical.text.split('\n');
    var line = 0;
    while (line < actualLines.length &&
        line < expectedLines.length &&
        actualLines[line] == expectedLines[line]) {
      line++;
    }
    throw TrailDocumentException(
      'This trail edit cannot be applied without losing its recorded context.',
      line: line + 1,
    );
  }
  return shared;
}

typedef _TextEdit = ({int start, int end, String replacement});

({Map<int, Map<String, String>> rows, List<TrailDocumentWarning> warnings})
_directoryRows(String document, OutlineStream directory) {
  final text = document.substring(directory.span.start, directory.span.end);
  final lines = text.split('\n');
  final result = <int, Map<String, String>>{};
  final warnings = <TrailDocumentWarning>[];
  final row = RegExp(r'^\s*\[(\d+)_t\]\s*:\s*\{\s*(.*?)\s*\}\s*,?\s*$');
  final pair = RegExp(
    r'^([\p{L}_][\p{L}\p{N}_]*)\s*:\s*([\p{L}_][\p{L}\p{N}_]*)$',
    unicode: true,
  );
  var line =
      '\n'.allMatches(document.substring(0, directory.span.start)).length + 1;
  for (final item in lines.skip(1).take(lines.length - 2)) {
    line++;
    if (item.trim().isEmpty) continue;
    final match = row.firstMatch(item);
    if (match == null) {
      throw TrailDocumentException('Unsupported directory entry.', line: line);
    }
    final step = int.parse(match[1]!);
    final values = <String, String>{};
    final seen = <String>{};
    if (match[2]!.trim().isNotEmpty) {
      for (final part in match[2]!.split(',')) {
        final entry = pair.firstMatch(part.trim());
        if (entry == null || !seen.add(entry[1]!)) {
          throw TrailDocumentException(
            'Invalid directory key or version.',
            line: line,
          );
        }
        if (entry[1] == entry[2]) {
          warnings.add((
            message:
                'Directory key ${entry[1]} has no stored version and is omitted.',
            line: line,
          ));
          continue;
        }
        values[entry[1]!] = entry[2]!;
      }
    }
    if (result.containsKey(step)) {
      throw TrailDocumentException(
        'Duplicate directory step $step.',
        line: line,
      );
    }
    result[step] = values;
  }
  return (rows: result, warnings: warnings);
}

Future<SharedTrail?> _applyVersionEdits(
  SharedTrail shared,
  String canonical,
  String actual,
  CoreRespond respond, {
  void Function(TrailDocumentWarning warning)? onWarning,
}) async {
  final plan = await _versionPlan(shared, respond);
  final versions = {for (final map in plan.versions.values) ...map.values};
  final before = await outlineOf(respond, 'trail', canonical);
  final after = await outlineOf(respond, 'trail', actual);
  final expected = {for (final stream in before.streams) stream.name: stream};
  final found = {for (final stream in after.streams) stream.name: stream};
  final oldDirectory = expected['defs'];
  final newDirectory = found['defs'];
  if (oldDirectory == null || newDirectory == null) return null;
  final oldRows = _directoryRows(canonical, oldDirectory).rows;
  final parsedDirectory = _directoryRows(actual, newDirectory);
  final newRows = parsedDirectory.rows;
  final desiredByRevision = <int, Map<String, String>>{};
  final ids = shared.graph.nodes.keys.toList();
  if (newRows.length != ids.length) {
    throw const TrailDocumentException(
      'Directory steps do not match the recorded trail.',
    );
  }
  for (var i = 0; i < ids.length; i++) {
    final previous = oldRows[i];
    final desired = newRows[i];
    if (previous == null || desired == null) {
      throw TrailDocumentException('Directory step $i is missing.');
    }
    if (previous.keys.where(desired.containsKey).join('\u0000') !=
        desired.keys.join('\u0000')) {
      throw TrailDocumentException(
        'Adding or reordering directory keys is not supported.',
        line:
            '\n'
                .allMatches(actual.substring(0, newDirectory.span.start))
                .length +
            i +
            2,
      );
    }
    if (desired.values.toSet().length != desired.length) {
      throw TrailDocumentException(
        'A stored version cannot stand for two directory keys.',
      );
    }
    for (final version in desired.values) {
      if (!found.containsKey(version)) {
        final at = actual.indexOf(version, newDirectory.span.start);
        throw TrailDocumentException(
          'The referenced version $version is missing.',
          line: at < 0
              ? null
              : '\n'.allMatches(actual.substring(0, at)).length + 1,
        );
      }
      if (!versions.contains(version)) {
        throw TrailDocumentException(
          'The version $version is not part of the recorded trail.',
        );
      }
    }
    final revision = shared.graph.nodes[ids[i]]!.context.model.id;
    final previousRow = desiredByRevision[revision];
    if (previousRow != null &&
        (previousRow.length != desired.length ||
            previousRow.entries.any((e) => desired[e.key] != e.value))) {
      throw TrailDocumentException(
        'Steps sharing revision $revision must select the same versions.',
      );
    }
    desiredByRevision[revision] = desired;
  }
  for (final version in versions) {
    if (!found.containsKey(version)) {
      final at = actual.indexOf(version);
      throw TrailDocumentException(
        'The referenced version $version is missing.',
        line: at < 0
            ? null
            : '\n'.allMatches(actual.substring(0, at)).length + 1,
      );
    }
  }
  if (found.keys.any((name) => !expected.containsKey(name)) ||
      expected.keys.any((name) => !found.containsKey(name))) {
    return null;
  }
  final changed = <String>{};
  final masking = <_TextEdit>[];
  for (final entry in found.entries) {
    final old = expected[entry.key]!;
    final next = entry.value;
    final oldText = canonical.substring(old.span.start, old.span.end);
    final newText = actual.substring(next.span.start, next.span.end);
    if (oldText == newText) continue;
    if (entry.key == 'defs') {
      masking.add((
        start: next.span.start,
        end: next.span.end,
        replacement: oldText,
      ));
      continue;
    }
    if (!versions.contains(entry.key)) return null;
    changed.add(entry.key);
    masking.add((
      start: next.span.start,
      end: next.span.end,
      replacement: oldText,
    ));
  }
  if (masking.isEmpty || _replace(actual, masking) != canonical) return null;

  final sourceModel = shared.active.model;
  final document = (
    study: sourceModel.study,
    id: sourceModel.id,
    source: actual,
    inputs: const <String, String>{},
    imports: const <ImportArtifact>[],
  );
  final program = await _program(document, respond);
  final definitions = {for (final def in program.definitions) def.name: def};
  final models = <int, ModelRevision>{};
  final editsByDocument = <String, List<_TextEdit>>{};
  final applied = <String>{};
  for (final node in shared.graph.nodes.values) {
    final model = node.context.model;
    if (models.containsKey(model.id)) continue;
    final originalMapping = plan.versions[model.id]!;
    final mapping = desiredByRevision[model.id]!;
    final directoryChanged = originalMapping.entries.any(
      (entry) => mapping[entry.key] != entry.value,
    );
    final original = await outlineOf(respond, 'source', model.source);
    final ownNames = original.streams.map((stream) => stream.name).toSet();
    final importedNames = <String>{};
    for (final artifact in model.imports) {
      if (artifact.destination != ImportDestination.library &&
          artifact.destination != ImportDestination.data) {
        continue;
      }
      final outline = await outlineOf(respond, 'import', artifact.content);
      importedNames.addAll(outline.streams.map((stream) => stream.name));
    }
    final edits = <_TextEdit>[];
    for (final stream in original.streams) {
      final version = mapping[stream.name];
      if (version == null) {
        if (importedNames.contains(stream.name) ||
            model.inputs.containsKey(stream.name)) {
          throw TrailDocumentException(
            'Cannot remove ${stream.name}: it also belongs to a pinned import or binding.',
          );
        }
        edits.add((
          start: stream.span.start,
          end: stream.span.end,
          replacement: '',
        ));
        continue;
      }
      if (!directoryChanged && !changed.contains(version)) {
        continue;
      }
      if (importedNames.contains(stream.name) ||
          model.inputs.containsKey(stream.name)) {
        throw TrailDocumentException(
          'Cannot edit $version without changing a pinned import or binding.',
        );
      }
      edits.add((
        start: stream.span.start,
        end: stream.span.end,
        replacement: _unpin(definitions[version]!, mapping, versions),
      ));
      if (changed.contains(version)) applied.add(version);
    }
    for (final entry in originalMapping.entries) {
      if (!mapping.containsKey(entry.key) && !ownNames.contains(entry.key)) {
        throw TrailDocumentException(
          'Cannot remove ${entry.key}: it belongs to a pinned import or binding.',
        );
      }
    }
    for (final entry in mapping.entries) {
      if ((changed.contains(entry.value) ||
              originalMapping[entry.key] != entry.value) &&
          !ownNames.contains(entry.key)) {
        throw TrailDocumentException(
          'Cannot edit ${entry.value}: it belongs to a pinned import or binding.',
        );
      }
    }
    final nextSource = _replace(model.source, edits);
    final next = (
      study: model.study,
      id: model.id,
      source: nextSource,
      inputs: model.inputs,
      imports: model.imports,
    );
    await _program(next, respond);
    models[model.id] = next;
    editsByDocument['${model.study}:${model.id}'] = edits;
  }
  final liveVersions = {for (final row in newRows.values) ...row.values};
  if (!applied.containsAll(changed.intersection(liveVersions))) return null;

  SourceRange mapRange(SourceRange range) {
    final edits = editsByDocument[range.document] ?? const <_TextEdit>[];
    var shift = 0;
    for (final edit in edits) {
      if (range.end <= edit.start) break;
      if (range.start < edit.end) {
        throw TrailDocumentException(
          'An existing provenance range overlaps edited source in ${range.document}.',
        );
      }
      shift += edit.replacement.length - (edit.end - edit.start);
    }
    return (
      document: range.document,
      start: range.start + shift,
      end: range.end + shift,
    );
  }

  ViewState mapView(ViewState view) {
    final offer = view.acceptedBindings;
    return (
      id: view.id,
      label: view.label,
      source: view.source,
      query: view.query,
      spread: view.spread,
      origin: view.origin,
      acceptedBindings: offer == null
          ? null
          : (
              id: offer.id,
              revision: offer.revision,
              view: offer.view,
              bindings: List<OrbitBinding>.unmodifiable([
                for (final binding in offer.bindings)
                  (
                    name: binding.name,
                    expression: binding.expression,
                    rationale: binding.rationale,
                    evidence: List<SourceRange>.unmodifiable(
                      binding.evidence.map(mapRange),
                    ),
                  ),
              ]),
            ),
    );
  }

  TrailContext mapContext(TrailContext context) => (
    model: models[context.model.id]!,
    view: mapView(context.view),
    coordinate: context.coordinate,
  );
  final graph = (
    cursor: shared.graph.cursor,
    nodes: Map<TrailId, TrailNode>.unmodifiable({
      for (final node in shared.graph.nodes.values)
        node.id: (
          id: node.id,
          parent: node.parent,
          kind: node.kind,
          context: mapContext(node.context),
          reverts: node.reverts,
          label: node.label,
          touched: List<SourceRange>.unmodifiable(node.touched.map(mapRange)),
        ),
    }),
  );
  validateSharedGraph(shared.study, graph);
  final result = (
    scope: shared.scope,
    study: shared.study,
    graph: graph,
    active: mapContext(shared.active),
    readingQuery: shared.readingQuery,
    alsoRead: shared.alsoRead,
    queries: shared.queries,
  );
  final warnings = <TrailDocumentWarning>[...parsedDirectory.warnings];
  for (final version in versions.difference(liveVersions)) {
    final stream = found[version];
    if (stream == null) continue;
    warnings.add((
      message:
          'Unused version $version will not be retained in the opened study.',
      line: '\n'.allMatches(actual.substring(0, stream.span.start)).length + 1,
    ));
  }
  for (final warning in warnings) {
    if (onWarning == null) {
      throw TrailDocumentException(warning.message, line: warning.line);
    }
    onWarning(warning);
  }
  return result;
}

String _replace(String source, List<_TextEdit> edits) {
  var output = source;
  for (final edit in edits.reversed) {
    output = output.replaceRange(edit.start, edit.end, edit.replacement);
  }
  return output;
}

String _unpin(
  _Definition definition,
  Map<String, String> mapping,
  Set<String> allVersions,
) {
  final reverse = {for (final entry in mapping.entries) entry.value: entry.key};
  final edits = <_TextEdit>[];
  for (final token in definition.tokens) {
    final text = definition.text.substring(token.start, token.end);
    if (token.kind == 'freeName' && mapping.containsKey(text)) {
      throw TrailDocumentException(
        'Reference $text must name its stored version.',
      );
    }
    if (token.kind != 'stream') continue;
    final original = reverse[text];
    if (original == null) {
      if (allVersions.contains(text) || text == 'trail' || text == 'defs') {
        throw TrailDocumentException(
          'Reference $text is not live at this step.',
        );
      }
      continue;
    }
    edits.add((start: token.start, end: token.end, replacement: original));
  }
  return _replace(definition.text, edits);
}

typedef _Definition = ({
  String name,
  String text,
  List<SemanticSpan> tokens,
  Set<String> dependencies,
});
typedef _Program = ({List<_Definition> definitions, Set<String> names});

Future<_Program> _program(ModelRevision model, CoreRespond respond) async {
  if (model.inputs.isNotEmpty) {
    final actual = await LayeredProgram.compose(respond, [
      for (final part in Composition.programLayers(model))
        (document: part.document, source: part.text),
    ]);
    final actualSource = Composition.layered(
      actual,
      Composition.inputParts(model),
    ).text;
    await _checked(
      respond,
      actualSource,
      'Revision ${model.id} cannot be exported',
    );
  }
  final parts = [
    for (final part in Composition.programLayers(model))
      (document: part.document, source: part.text),
    for (final part in Composition.inputParts(model))
      (document: part.document, source: part.text),
  ];
  final layered = await LayeredProgram.compose(respond, parts);
  final source = layered.source;
  final response = await _checked(
    respond,
    source,
    'Revision ${model.id} cannot be exported',
  );
  final streams = (response['outline'] as Map)['streams'] as List;
  final tokens = semanticTokenSpans(source, response['semantic_tokens']);
  final names = <String>{
    for (final token in tokens)
      if (token.kind != 'operator' &&
          token.kind != 'number' &&
          token.kind != 'keyword')
        source.substring(token.start, token.end),
  };
  final definitions = <_Definition>[];
  for (final raw in streams.cast<Map>()) {
    final span = raw['span'] as Map;
    final start = utf16Offset(source, span['start'] as int);
    final end = utf16Offset(source, span['end'] as int);
    final local = <SemanticSpan>[
      for (final token in tokens)
        if (token.start >= start && token.end <= end)
          (
            start: token.start - start,
            end: token.end - start,
            kind: token.kind,
            modifiers: token.modifiers,
          ),
    ];
    final text = source.substring(start, end);
    definitions.add((
      name: raw['name'] as String,
      text: text,
      tokens: local,
      dependencies: {
        for (final token in local)
          if (token.kind == 'stream' &&
              !token.modifiers.contains('declaration'))
            text.substring(token.start, token.end),
      },
    ));
  }
  final defined = definitions.map((d) => d.name).toSet();
  for (final token in tokens) {
    if (token.kind == 'freeName') {
      final name = source.substring(token.start, token.end);
      if ((name == 'trail' || name == 'defs') && !defined.contains(name)) {
        throw TrailDocumentException(
          'Revision ${model.id} uses free name "$name", which a trail must define.',
        );
      }
    }
  }
  return (definitions: definitions, names: names);
}

Future<Map<String, dynamic>> _checked(
  CoreRespond respond,
  String source,
  String prefix,
) async {
  final result = jsonDecode(
    await respond(
      jsonEncode({'source': source, 'outline': true, 'semantic_tokens': true}),
    ),
  );
  if (result is! Map<String, dynamic> || result['isn_json'] != 0) {
    throw const TrailDocumentException(
      'The core returned an unsupported response.',
    );
  }
  for (final diagnostic in (result['diagnostics'] as List)) {
    if (diagnostic is Map && diagnostic['severity'] == 'error') {
      final labels = diagnostic['labels'];
      final span = labels is List && labels.isNotEmpty
          ? (labels.first as Map)['span'] as Map?
          : null;
      final byte = span?['start'];
      final line = byte is int && span?['in'] == 'source'
          ? '\n'
                    .allMatches(source.substring(0, utf16Offset(source, byte)))
                    .length +
                1
          : null;
      throw TrailDocumentException(
        '$prefix: ${diagnostic['message']}',
        line: line,
      );
    }
  }
  return result;
}

final class _VersionWriter {
  _VersionWriter(this.reserved);
  final Set<String> reserved;
  final definitions = <String>[];
  final _next = <String, int>{};
  final _groups = <String, Map<String, String>>{};

  Map<String, String> add(_Program program) {
    final byName = {for (final def in program.definitions) def.name: def};
    final components = _components(byName);
    final assigned = <String, String>{};
    final done = <int>{};
    final groupOf = <String, int>{};
    for (var i = 0; i < components.length; i++) {
      for (final name in components[i]) {
        groupOf[name] = i;
      }
    }

    void assign(int group) {
      if (done.contains(group)) return;
      final names = components[group]..sort();
      for (final name in names) {
        for (final dependency in byName[name]!.dependencies) {
          final other = groupOf[dependency];
          if (other != null && other != group) assign(other);
        }
      }
      final outside = <String>{
        for (final name in names)
          for (final dependency in byName[name]!.dependencies)
            if (groupOf[dependency] != null && groupOf[dependency] != group)
              dependency,
      }.toList()..sort();
      final signature = jsonEncode([
        [
          for (final name in names) [name, byName[name]!.text],
        ],
        [
          for (final name in outside) [name, assigned[name]],
        ],
      ]);
      var chosen = _groups[signature];
      if (chosen == null) {
        chosen = {};
        for (final name in names) {
          var number = _next[name] ?? 1;
          while (reserved.contains('${name}_$number')) {
            number++;
          }
          final next = '${name}_$number';
          _next[name] = number + 1;
          reserved.add(next);
          chosen[name] = next;
        }
        _groups[signature] = chosen;
        final all = {...assigned, ...chosen};
        for (final name in names) {
          definitions.add(_rewrite(byName[name]!, all));
        }
      }
      assigned.addAll(chosen);
      done.add(group);
    }

    for (var i = 0; i < components.length; i++) {
      assign(i);
    }
    return {
      for (final def in program.definitions) def.name: assigned[def.name]!,
    };
  }
}

String _rewrite(_Definition definition, Map<String, String> versions) {
  final result = StringBuffer();
  var at = 0;
  for (final token in definition.tokens) {
    final original = definition.text.substring(token.start, token.end);
    final version = token.kind == 'stream' ? versions[original] : null;
    if (version == null) continue;
    result.write(definition.text.substring(at, token.start));
    if (token.modifiers.contains('blockKey') &&
        !token.modifiers.contains('declaration')) {
      result.write('$original: ');
    }
    result.write(version);
    at = token.end;
  }
  result.write(definition.text.substring(at));
  return result.toString();
}

List<List<String>> _components(Map<String, _Definition> definitions) {
  var next = 0;
  final index = <String, int>{};
  final low = <String, int>{};
  final stack = <String>[];
  final onStack = <String>{};
  final result = <List<String>>[];
  void visit(String name) {
    index[name] = next;
    low[name] = next++;
    stack.add(name);
    onStack.add(name);
    for (final dependency in definitions[name]!.dependencies) {
      if (!definitions.containsKey(dependency)) continue;
      if (!index.containsKey(dependency)) {
        visit(dependency);
        if (low[dependency]! < low[name]!) low[name] = low[dependency]!;
      } else if (onStack.contains(dependency) &&
          index[dependency]! < low[name]!) {
        low[name] = index[dependency]!;
      }
    }
    if (low[name] == index[name]) {
      final component = <String>[];
      String item;
      do {
        item = stack.removeLast();
        onStack.remove(item);
        component.add(item);
      } while (item != name);
      result.add(component);
    }
  }

  for (final name in definitions.keys) {
    if (!index.containsKey(name)) visit(name);
  }
  return result;
}
