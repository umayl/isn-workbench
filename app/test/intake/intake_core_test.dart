import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/intake/bindings.dart';
import 'package:isn_workbench/intake/content_id.dart';
import 'package:isn_workbench/intake/fetch.dart';
import 'package:isn_workbench/intake/github.dart';
import 'package:isn_workbench/intake/intake_issue.dart';
import 'package:isn_workbench/intake/intake_service.dart';
import 'package:isn_workbench/intake/layers.dart';
import 'package:isn_workbench/intake/manifest.dart';

import 'support.dart';

const _sha = '0123456789abcdef0123456789abcdef01234567';
const _newer = 'fedcba9876543210fedcba9876543210fedcba98';

const _solvers = '''
euler(f, y, h, aₜ) {
    [aₜ ⇒ aₜ + hₜ] : y + f(y)·(position - a),
    [aₜ + hₜ ⇒] : euler(f, y + f(y)·h, h, aₜ + hₜ),
}
''';

const _midpoint = '''
midpoint(f, y, h, aₜ) {
    [aₜ ⇒ aₜ + hₜ] : y + f(y + f(y)·(position - a)/2)·(position - a),
    [aₜ + hₜ ⇒] : midpoint(f, y + f(y + f(y)·h/2)·h, h, aₜ + hₜ),
}
''';

const _study = '''
decay(value) {
    [⇒] : -value/2,
}

position: 1
level: euler(decay, 1, 1/4, 0ₜ)
''';

TypeMatcher<IntakeIssue> _issue(IntakeProblem problem) =>
    isA<IntakeIssue>().having((i) => i.problem, 'problem', problem);

Future<String> _read(
  CoreRespond respond,
  String source,
  String query,
  String at,
) async {
  final json = jsonDecode(
    await respond(jsonEncode({'source': source, 'query': query, 'at': at})),
  ) as Map<String, dynamic>;
  return json['display'] as String? ?? '${json['reading']}';
}

void main() {
  late CoreRespond respond;
  setUp(() async => respond = respondThrough(await openNativeCore()));

  group('layers', () {
    test(
      'a later layer wins only where it covers, and the clash is warned',
      () async {
        const library =
            'height(position) {\n    [0ₜ ⇒ 5ₜ] : 10 - position,\n}\nr: 10\n';
        const project = 'height(position) {\n    [2ₜ ⇒ 3ₜ] : 0,\n}\n';
        final program = await LayeredProgram.compose(respond, [
          (document: 'o/lib/h.isn@$_sha', source: library),
          (document: 'study:1', source: project),
        ]);
        expect(await _read(respond, program.source, 'height(1)', '1'), '9');
        expect(await _read(respond, program.source, 'height(5/2)', '5/2'), '0');
        expect(await _read(respond, program.source, 'height(4)', '4'), '6');
        expect(await _read(respond, program.source, 'r', '0'), '10');

        final diagnostics = await program.check(respond);
        final clash = diagnostics.single;
        expect(clash.code, 'layer-overridden');
        expect(clash.severity, DiagnosticSeverity.warning);
        expect(clash.range, (document: 'o/lib/h.isn@$_sha', start: 0, end: 6));
        expect(clash.message, contains('study:1'));
      },
    );

    test(
      'shorthand entries layer too, and errors point into their own document',
      () async {
        final program = await LayeredProgram.compose(respond, [
          (document: 'lib', source: 'gain: 2\n'),
          (
            document: 'study',
            source: 'gain() {\n    [1ₜ ⇒ 2ₜ] : 3,\n}\nbad: 1 +\n',
          ),
        ]);
        expect(await _read(respond, program.source, 'gain', '0'), '2');
        expect(await _read(respond, program.source, 'gain', '3/2'), '3');
        final syntax = (await program.check(respond))
            .firstWhere((d) => d.severity == DiagnosticSeverity.error);
        expect(syntax.range?.document, 'study');
        expect(
          syntax.range!.start,
          greaterThanOrEqualTo('gain() {\n    [1ₜ ⇒ 2ₜ] : 3,\n}\n'.length),
        );
      },
    );

    test('different inputs stay defined-twice', () async {
      final program = await LayeredProgram.compose(respond, [
        (document: 'lib', source: 'f(x) {\n    [⇒] : x,\n}\n'),
        (document: 'study', source: 'f(x, y) {\n    [⇒] : y,\n}\n'),
      ]);
      final codes = (await program.check(respond)).map((d) => d.code);
      expect(codes, contains('defined-twice'));
      expect(codes, isNot(contains('layer-overridden')));
    });
  });

  group('previewImport', () {
    late CoreIntakeService service;
    setUp(() {
      Future<FetchResponse> fetch(
        Uri url, {
        Map<String, String> headers = const {},
      }) async {
        if (url.host == 'api.github.com') return (status: 200, body: _newer);
        return switch (url.path) {
          '/umayl/lib/$_newer/solvers/euler.isn' => (
            status: 200,
            body: _solvers,
          ),
          '/umayl/lib/$_sha/solvers/euler.isn' => (
            status: 200,
            body: 'euler: 1\n',
          ),
          _ => (status: 404, body: ''),
        };
      }

      service = CoreIntakeService(
        respond: respond,
        engine: LayeredTestEngine(respond),
        repositories: RepositoryResolver(
          fetch: fetch,
          cache: MemoryImportCache(),
        ),
      );
    });

    test(
      'pins a GitHub library and names destination, content and origin',
      () async {
        final study = contextOf(_study);
        final preview = await service.previewImport((
          destination: ImportDestination.library,
          repositoryLink: Uri.parse(
            'https://github.com/umayl/lib/blob/main/solvers/euler.isn',
          ),
          localFile: null,
          target: null,
        ), study);
        expect(preview.base, 1);
        expect(preview.artifact.destination, ImportDestination.library);
        expect(preview.artifact.content, _solvers);
        expect(
          formatPinned(preview.artifact.source as PinnedRepositoryFile),
          'umayl/lib/solvers/euler.isn@$_newer',
        );
        expect(
          preview.diagnostics.where(
            (d) => d.severity == DiagnosticSeverity.error,
          ),
          isEmpty,
        );
        // The preview changed nothing.
        expect(study.model.imports, isEmpty);

        final imports = CoreIntakeService.appliedImports(study.model, preview);
        expect(imports.single.content, _solvers);
        expect(
          formatManifest(imports),
          'umayl/lib/solvers/euler.isn@$_newer\n',
        );
      },
    );

    test(
      'compares the unchanged and imported models at the same coordinate',
      () async {
        final study = contextOf('level: gain\n', at: '2');
        final preview = await service.previewImport((
          destination: ImportDestination.library,
          repositoryLink: null,
          localFile: (name: 'gain.isn', content: 'gain: 7\n'),
          target: null,
        ), study);
        final comparison = await service.previewImportReadings(preview, study);
        expect(comparison.before.request.context.model.imports, isEmpty);
        expect(
          comparison.after.request.context.model.imports.single.content,
          'gain: 7\n',
        );
        expect(comparison.before.request.context.coordinate, study.coordinate);
        expect(comparison.after.request.context.coordinate, study.coordinate);
        expect(comparison.before.readings['level']?.display, isNot('7'));
        expect(comparison.after.readings['level']?.display, '7');
        expect(study.model.imports, isEmpty);
      },
    );

    test('changing an existing file destination replaces it in place', () async {
      final file = (
        source: PinnedRepositoryFile(
          'umayl',
          'lib',
          'solvers/euler.isn',
          _newer,
        ),
        destination: ImportDestination.data,
        content: _solvers,
      );
      final study = contextOf(_study, imports: [file]);
      final preview = await service.previewImport((
        destination: ImportDestination.library,
        repositoryLink: Uri.parse('umayl/lib/solvers/euler.isn@$_newer'),
        localFile: null,
        target: null,
      ), study);
      expect(preview.diagnostics.map((d) => d.code), contains('import-update'));
      expect(
        preview.diagnostics.map((d) => d.code),
        isNot(contains('import-present')),
      );
      final imports = CoreIntakeService.appliedImports(study.model, preview);
      expect(imports, hasLength(1));
      expect(imports.single.destination, ImportDestination.library);
      expect(imports.single.content, file.content);
    });

    test('an update replaces the same path in its layer position', () async {
      final old = (
        source: PinnedRepositoryFile('umayl', 'lib', 'solvers/euler.isn', _sha),
        destination: ImportDestination.library,
        content: 'euler: 1\n',
      );
      final local = (
        source: LocalImportFile('mine.isn', contentIdOf('k: 1\n')),
        destination: ImportDestination.library,
        content: 'k: 1\n',
      );
      final study = contextOf(_study, imports: [old, local]);
      final preview = await service.previewImport((
        destination: ImportDestination.library,
        repositoryLink: Uri.parse('umayl/lib/solvers/euler.isn@$_newer'),
        localFile: null,
        target: null,
      ), study);
      expect(preview.diagnostics.map((d) => d.code), contains('import-update'));
      final imports = CoreIntakeService.appliedImports(study.model, preview);
      expect((imports[0].source as PinnedRepositoryFile).sha, _newer);
      expect(imports[1], local);
    });

    test(
      'a local file keeps an exact read-only copy and clashes are warned',
      () async {
        const content = 'decay(value) {\n    [0ₜ ⇒ 1ₜ] : 0,\n}\n';
        final preview = await service.previewImport((
          destination: ImportDestination.data,
          repositoryLink: null,
          localFile: (name: 'decay.isn', content: content),
          target: null,
        ), contextOf(_study));
        final source = preview.artifact.source as LocalImportFile;
        expect(source.name, 'decay.isn');
        expect(source.contentId, contentIdOf(content));
        expect(preview.artifact.content, content);
        final clash = preview.diagnostics.firstWhere(
          (d) => d.code == 'layer-overridden',
        );
        expect(
          clash.range?.document,
          'local:decay.isn#${contentIdOf(content)}',
        );
      },
    );

    test('themes go to preferences and need no base revision', () async {
      final preview = await service.previewImport((
        destination: ImportDestination.theme,
        repositoryLink: null,
        localFile: (name: 't.json', content: '{"global": {}}'),
        target: null,
      ), contextOf(_study));
      expect(preview.base, isNull);
      expect(preview.diagnostics.map((d) => d.code), [
        'theme-contrast-unchecked',
      ]);
    });

    test(
      'a view must define something, and refuses links that are not files',
      () async {
        final empty = await service.previewImport((
          destination: ImportDestination.view,
          repositoryLink: null,
          localFile: (name: 'v.isn', content: '\n'),
          target: null,
        ), contextOf(_study));
        expect(
          empty.diagnostics.map((d) => d.code),
          containsAll(['import-empty', 'view-empty']),
        );
        await expectLater(
          service.previewImport((
            destination: ImportDestination.view,
            repositoryLink: Uri.parse('https://example.com/v.isn'),
            localFile: null,
            target: null,
          ), contextOf(_study)),
          throwsA(_issue(IntakeProblem.invalidLink)),
        );
      },
    );

    test('an apply against a newer revision is stale', () async {
      final preview = await service.previewImport((
        destination: ImportDestination.library,
        repositoryLink: null,
        localFile: (name: 'k.isn', content: 'k: 1\n'),
        target: null,
      ), contextOf(_study));
      expect(
        () => CoreIntakeService.appliedImports(
          contextOf(_study, id: 2).model,
          preview,
        ),
        throwsA(_issue(IntakeProblem.stale)),
      );
    });

    test('names still in use block a silent removal', () async {
      final euler = (
        source: PinnedRepositoryFile(
          'umayl',
          'lib',
          'solvers/euler.isn',
          _newer,
        ),
        destination: ImportDestination.library,
        content: _solvers,
      );
      expect(
        await service.namesInUse(
          contextOf(_study, imports: [euler]).model,
          euler,
        ),
        ['euler'],
      );
    });

    test('resolveManifest reads every layer in order', () async {
      final manifest = parseManifest(
        manifestFileName,
        'umayl/lib/solvers/euler.isn@$_newer\n',
      );
      final imports = await service.resolveManifest(manifest);
      expect(imports.single.content, _solvers);
    });
  });

  group('previewSolver', () {
    late CoreIntakeService service;
    late TrailContext context;
    late ImportArtifact midpoint;
    late SourceRange call;
    setUp(() {
      service = CoreIntakeService(
        respond: respond,
        engine: LayeredTestEngine(respond),
        repositories: RepositoryResolver(
          fetch: (url, {headers = const {}}) async => (status: 404, body: ''),
          cache: MemoryImportCache(),
        ),
      );
      context = contextOf(
        _study,
        imports: [
          (
            source: PinnedRepositoryFile('umayl', 'lib', 'euler.isn', _sha),
            destination: ImportDestination.library,
            content: _solvers,
          ),
        ],
      );
      midpoint = (
        source: PinnedRepositoryFile('umayl', 'lib', 'midpoint.isn', _sha),
        destination: ImportDestination.library,
        content: _midpoint,
      );
      final start = _study.indexOf('euler(');
      call = (
        document: 'study:1',
        start: start,
        end: _study.indexOf(')\n', start) + 1,
      );
    });

    // Stand-in for the contract's SolveRequest `stream` and `arguments`; becomes previewSolver.
    Future<SolverPreview> preview(
      String? stream, {
      TrailContext? on,
      SourceRange? at,
      Map<String, String> arguments = const {},
    }) => service.previewSolver((
      context: on ?? context,
      call: at ?? call,
      solver: midpoint,
      stream: stream,
      arguments: arguments,
    ));

    test('swaps the solver and reads both at the same coordinate', () async {
      final preview = await service.previewSolver((
        context: context,
        call: call,
        solver: midpoint,
        stream: 'midpoint',
        arguments: const {},
      ));
      expect(
        preview.proposedSource,
        _study.replaceFirst('euler(decay', 'midpoint(decay'),
      );
      expect(preview.before.readings['level']?.display, '2401/4096');
      expect(preview.after.readings['level']?.display, '163047361/268435456');
      expect(preview.before.request.context.coordinate, context.coordinate);
      expect(preview.after.request.context.coordinate, context.coordinate);
      expect(preview.after.request.context.model.imports.last, midpoint);
      // The study itself is unchanged until ApplySolver.
      expect(context.model.source, _study);
    });

    test('rejects a selected range from a different document', () async {
      await expectLater(
        preview(
          'midpoint',
          at: (document: 'other:1', start: call.start, end: call.end),
        ),
        throwsA(_issue(IntakeProblem.wrongKind)),
      );
    });

    test(
      'a newer revision of the same solver file replaces its layer',
      () async {
        final replacement = (
          source: PinnedRepositoryFile('umayl', 'lib', 'euler.isn', _newer),
          destination: ImportDestination.library,
          content: _midpoint,
        );
        final result = await service.previewSolver((
          context: context,
          call: call,
          solver: replacement,
          stream: 'midpoint',
          arguments: const {},
        ));
        expect(result.after.request.context.model.imports, hasLength(1));
        expect(result.after.request.context.model.imports.single, replacement);
      },
    );

    test('an input the user names replaces what the call writes', () async {
      expect(
        (await preview('midpoint', arguments: {'h': '1/2'})).proposedSource,
        contains('midpoint(decay, 1, 1/2, 0ₜ)'),
      );
      await expectLater(
        preview('midpoint', arguments: {'k': '1/2'}),
        throwsA(_issue(IntakeProblem.missingArgument)),
      );
      await expectLater(
        preview('midpoint', arguments: {'h': ' '}),
        throwsA(_issue(IntakeProblem.missingArgument)),
      );
    });

    test('the stream is named, never chosen', () async {
      await expectLater(
        preview('rk4'),
        throwsA(
          _issue(IntakeProblem.wrongKind)
              .having((i) => i.message, 'message', contains('`midpoint`')),
        ),
      );
    });

    test(
      'written inputs carry over by name, and nothing is defaulted',
      () async {
        const local =
            'decay(value) {\n    [⇒] : -value/2,\n}\nstep(f, y, aₜ) {\n    [aₜ ⇒] : y,\n}\n'
            'level: step(decay, 1, 0ₜ)\n';
        final on = contextOf(local, imports: context.model.imports);
        final start = local.indexOf('step(decay');
        final at = (document: 'study:1', start: start, end: local.length - 1);
        await expectLater(
          preview('midpoint', on: on, at: at),
          throwsA(
            _issue(IntakeProblem.missingArgument)
                .having((i) => i.message, 'message', contains('`h`')),
          ),
        );
        final swapped = await preview(
          'midpoint',
          on: on,
          at: at,
          arguments: {'h': '1/4'},
        );
        expect(
          swapped.proposedSource,
          endsWith('level: midpoint(decay, 1, 1/4, 0ₜ)\n'),
        );
      },
    );

    test(
      'a written input the new solver has no place for is refused',
      () async {
        const local =
            'decay(value) {\n    [⇒] : -value/2,\n}\njump(f, y, k, h, aₜ) {\n    [aₜ ⇒] : y,\n}\n'
            'level: jump(decay, 1, 2, 1/4, 0ₜ)\n';
        final start = local.indexOf('jump(decay');
        await expectLater(
          preview(
            'midpoint',
            on: contextOf(local, imports: context.model.imports),
            at: (document: 'study:1', start: start, end: local.length - 1),
          ),
          throwsA(_issue(IntakeProblem.wrongKind)),
        );
      },
    );

    test('without a stream, only the callee\'s own name is taken', () async {
      // The call names `euler`, which midpoint.isn does not define.
      await expectLater(
        preview(null),
        throwsA(_issue(IntakeProblem.wrongKind)),
      );
      final preview2 = await service.previewSolver((
        context: context,
        call: call,
        solver: context.model.imports.single,
        stream: null,
        arguments: const {'h': '1/8'},
      ));
      expect(preview2.proposedSource, contains('euler(decay, 1, 1/8, 0ₜ)'));
      expect(preview2.diagnostics, preview2.after.diagnostics);
    });
  });

  group('Orbit offers (§73 Q1)', () {
    const source = 'height(position) {\n    [0ₜ ⇒ 5ₜ] : 10 - position,\n}\n';

    test('offer turn from the scope extent and r from what was seen', () async {
      final context = contextOf(source, at: '0');
      final engine = LayeredTestEngine(
        respond,
        queries: const {'height': 'height({coordinate})'},
      );
      final seen = [
        for (final at in ['0', '5/2'])
          await engine.read((ticket: 1, context: contextOf(source, at: at))),
      ];
      final offer = await offerOrbitBindings(
        respond: respond,
        context: context,
        document: 'study:1',
        unbound: {'r', 'turn'},
        members: ['height'],
        seen: seen,
      );
      expect(offer, isNotNull);
      expect(offer!.revision, 1);
      expect(offer.view, 'none');
      final turn = offer.bindings.firstWhere((b) => b.name == 'turn');
      expect(double.parse(turn.expression), 2 * math.pi / 5);
      expect(turn.rationale, contains('approximate'));
      expect(turn.evidence.single, (
        document: 'study:1',
        start: source.indexOf('['),
        end: source.indexOf(']') + 1,
      ));
      final r = offer.bindings.firstWhere((b) => b.name == 'r');
      expect(r.expression, '10');
      expect(r.rationale, contains('not a proven'));
      expect(offerIsCurrent(offer, context), isTrue);
      expect(offerIsCurrent(offer, contextOf(source, id: 2)), isFalse);
      expect(offerInputs(offer), {'turn': '${2 * math.pi / 5}', 'r': '10'});
    });

    test(
      'offer nothing without a finite extent, and never rebind authored names',
      () async {
        expect(
          await offerOrbitBindings(
            respond: respond,
            context: contextOf('height() {\n    [0ₜ ⇒] : 1,\n}\n'),
            document: 'study:1',
            unbound: {'turn'},
            members: ['height'],
          ),
          isNull,
        );
        expect(
          await offerOrbitBindings(
            respond: respond,
            context: contextOf(source),
            document: 'study:1',
            unbound: const {},
            members: ['height'],
          ),
          isNull,
        );
      },
    );

    test(
      'the service offers only the names the Orbit view uses and nothing binds',
      () async {
        const orbit =
            'orbit(f, position) {\n    [⇒] : { mark: dot, x: (r + f(position))·cos(turn·position), '
            'y: (r + f(position))·sin(turn·position) },\n}\n';
        final service = CoreIntakeService(
          respond: respond,
          engine: LayeredTestEngine(respond),
          repositories: RepositoryResolver(
            fetch: (url, {headers = const {}}) async => (status: 404, body: ''),
            cache: MemoryImportCache(),
          ),
        );
        TrailContext withOrbit(
          String study, {
          Map<String, String> inputs = const {},
        }) {
          final base = contextOf(study);
          return (
            model: (
              study: base.model.study,
              id: base.model.id,
              source: study,
              inputs: inputs,
              imports: const [],
            ),
            view: (
              id: 'orbit',
              label: 'View: ◠ Orbit',
              source: orbit,
              query: 'orbit(height, {coordinate})',
              origin: null,
              spread: null,
              acceptedBindings: null,
            ),
            coordinate: base.coordinate,
          );
        }

        final offer = await service.offerOrbit(withOrbit(source));
        expect(offer!.view, 'orbit');
        expect(offer.bindings.map((b) => b.name), ['turn']);
        expect(double.parse(offer.bindings.single.expression), 2 * math.pi / 5);

        expect(
          await service.offerOrbit(withOrbit('${source}turn: 1\n')),
          isNull,
        );
        expect(
          await service.offerOrbit(withOrbit(source, inputs: {'turn': '1'})),
          isNull,
        );
        expect(await service.offerOrbit(contextOf(source)), isNull);
      },
    );
  });
}
