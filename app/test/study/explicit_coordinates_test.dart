import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:isn_core/isn_core.dart';
import 'package:isn_workbench/canvas/falling_ball.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/shell/tool_ports.dart';

import 'support.dart';

void main() {
  test('sample coordinate projection uses the model and inputs', () async {
    final engine = await ShellBridgeEngine.open(nativeBridge());
    addTearDown(engine.close);
    for (final (source, inputs) in [
      ('period: 3/4\n', <String, String>{}),
      ('', {'period': '3/4'}),
      ('period() { [0ₜ ⇒ 1ₜ] : 3/4, [1ₜ ⇒] : 2, }\n', <String, String>{}),
    ]) {
      final model = (
        study: 'bound-coordinate',
        id: 1,
        source: '${source}v() { [0ₜ ⇒ 1ₜ] : 10, [1ₜ ⇒] : 20, }\n',
        inputs: inputs,
        imports: const <ImportArtifact>[],
      );
      final result = await engine.sample(
        model,
        ['v'],
        [(key: 'period * 2', display: 'period * 2', number: null)],
      );
      expect(result!['v']!.single.t, 1.5, reason: source);
      expect(result['v']!.single.value, 20, reason: source);
    }
  });

  test(
    'sample coordinates use the core float at rounding boundaries',
    () async {
      final engine = await ShellBridgeEngine.open(nativeBridge());
      final core = await IsnCore.open(module: nativeBridge());
      addTearDown(engine.close);
      addTearDown(core.close);
      final denominator = BigInt.two.pow(53);
      final scale = BigInt.from(10).pow(100);
      final midpoint = (denominator + BigInt.one) * scale;
      final keys = [
        '${midpoint - BigInt.one}/${denominator * scale}',
        '$midpoint/${denominator * scale}',
        '${midpoint + BigInt.one}/${denominator * scale}',
        '${denominator + BigInt.from(3)}/$denominator',
        '1+1',
      ];
      final expected = <double>[];
      for (final key in keys) {
        final answer = await core.respond(
          jsonEncode({'source': '', 'query': key, 'at': '0'}),
        );
        final json = jsonDecode((answer as Responded).json) as Map;
        final value = (json['reading'] as Map)['value'] as Map;
        expected.add((value['float'] as num).toDouble());
      }
      expect(expected[0], 1.0);
      expect(expected[1], 1.0);
      expect(expected[2], greaterThan(1.0));
      final result = await engine.sample(
        initialStudy.model,
        ['height', 'seen'],
        [for (final key in keys) (key: key, display: key, number: null)],
      );
      expect(result!['height']!.map((sample) => sample.t), expected);
      expect(result['seen']!.map((sample) => sample.t), expected);
    },
  );

  test('sampling projects large exact rationals without overflowing', () async {
    final engine = await ShellBridgeEngine.open(
      nativeBridge(),
      queries: const {'height': 'height({coordinate})'},
    );
    addTearDown(engine.close);
    final magnitude = BigInt.from(10).pow(400);
    final coordinates = [
      '${magnitude + BigInt.one}/${magnitude * BigInt.two}',
      '-${magnitude + BigInt.one}/$magnitude',
    ];
    final samples = await engine.sample(
      initialStudy.model,
      ['height'],
      [for (final key in coordinates) (key: key, display: key, number: null)],
    );
    expect(samples!['height']!.map((sample) => sample.t), [0.5, -1.0]);
    expect(samples['height']!.first.value, closeTo(3.675, 1e-12));
  });

  test('sampling preserves exact keys when projections coincide', () async {
    final engine = await ShellBridgeEngine.open(nativeBridge());
    addTearDown(engine.close);
    final magnitude = BigInt.from(10).pow(100);
    final keys = ['${magnitude - BigInt.one}/$magnitude', '1'];
    const model = (
      study: 'boundaries',
      id: 1,
      source: 'v() { [0ₜ ⇒ 1ₜ] : 10, [1ₜ ⇒] : 20, }\n',
      inputs: <String, String>{},
      imports: <ImportArtifact>[],
    );
    final result = await engine.sample(
      model,
      ['v'],
      [for (final key in keys) (key: key, display: key, number: null)],
    );
    expect(result!['v']!.map((sample) => sample.t), [1.0, 1.0]);
    expect(result['v']!.map((sample) => sample.value), [10.0, 20.0]);
  });

  test('sampling reports coordinates without a finite projection', () async {
    final engine = await ShellBridgeEngine.open(nativeBridge());
    addTearDown(engine.close);
    for (final key in [
      'not_a_number',
      '1/0',
      '1e400',
      '${BigInt.from(10).pow(400)}/1',
    ]) {
      await expectLater(
        engine.sample(
          initialStudy.model,
          ['height'],
          [(key: key, display: key, number: null)],
        ),
        throwsFormatException,
        reason: key,
      );
    }
    await expectLater(
      engine.sample(
        initialStudy.model,
        ['height'],
        [(key: '1', display: '1', number: double.nan)],
      ),
      throwsFormatException,
    );
  });

  test(
    'the bundled study reads exact positions, boundaries and gaps',
    () async {
      final engine = await ShellBridgeEngine.open(
        nativeBridge(),
        readingQuery: 'height',
        alsoRead: const ['seen'],
        queries: const {
          'height': 'height({coordinate})',
          'seen': 'seen({coordinate})',
        },
      );
      addTearDown(engine.close);
      for (final (key, height, seen) in [
        ('-1', null, false),
        ('0', '49/10', true),
        ('1', '0', true),
        ('3/2', '49/40', true),
        ('7/4', '147/160', false),
        ('2', '0', true),
        ('9/4', '49/160', true),
        ('3', '0', true),
        ('4', null, false),
      ]) {
        final coordinate = (
          key: key,
          display: key,
          number: double.tryParse(key),
        );
        final frame = await engine.read((
          ticket: 1,
          context: (
            model: initialStudy.model,
            view: initialStudy.view,
            coordinate: coordinate,
          ),
        ));
        final reading = frame.readings['height']!;
        expect(
          reading.kind,
          height == null ? ReadingKind.gap : ReadingKind.value,
          reason: key,
        );
        if (height != null) expect(reading.key, height, reason: key);
        expect(
          frame.readings['seen']!.kind,
          seen ? ReadingKind.value : ReadingKind.gap,
          reason: key,
        );
        expect(
          frame.marks.where((mark) => mark.drawn).isNotEmpty,
          height != null,
          reason: key,
        );
        expect(frame.request.context.coordinate.key, key);
      }
      final samples = await engine.sample(
        initialStudy.model,
        ['height'],
        [(key: '1/3', display: '1/3', number: null)],
      );
      expect(samples!['height']!.single.t, closeTo(1 / 3, 1e-15));
    },
  );
}
