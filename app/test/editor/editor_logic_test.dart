import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/editor/isn_lexer.dart';
import 'package:isn_workbench/editor/notation_style.dart';
import 'package:isn_workbench/editor/program_export.dart';
import 'package:isn_workbench/editor/quick_fixes.dart';
import 'package:isn_workbench/editor/source_semantics.dart';

StudyDiagnostic _diagnostic(String code) => (
  fixes: const <DiagnosticFix>[],
  severity: DiagnosticSeverity.error,
  code: code,
  message: code,
  range: null,
);

TextEditingValue _type(String before, String typed, {int? at}) {
  const formatter = TagSpellingFormatter();
  final caret = at ?? before.length;
  final old = TextEditingValue(
    text: before,
    selection: TextSelection.collapsed(offset: caret),
  );
  final next = TextEditingValue(
    text: before.replaceRange(caret, caret, typed),
    selection: TextSelection.collapsed(offset: caret + typed.length),
  );
  return formatter.formatEditUpdate(old, next);
}

void main() {
  group('lexer', () {
    String roles(String source) => [
      for (final t in lex(source))
        if (t.kind != TokenKind.space)
          '${t.of(source)}:${t.role?.name ?? t.kind.name}',
    ].join(' ');

    test('every token is a slice of the exact text', () {
      const source = 'height() {\r\n\t[0ₜ ⇒ 5ₜ] : 10 − t,  // note\n}\n';
      final tokens = lex(source);
      expect(tokens.map((t) => t.of(source)).join(), source);
    });

    test('assigns roles to names', () {
      expect(
        roles('height(t) {\n\t[⇒] : cos(t) + r,\n}\nr: 10\n'),
        'height:definition (:open t:parameter ):close {:open [:open ⇒:arrow '
        ']:close ::colon cos:call (:open t:reference ):close +:operator '
        'r:reference ,:comma }:close r:definition ::colon 10:number',
      );
      expect(
        roles('lanes() {\n  [⇒] : { mark: dot },\n}'),
        contains('mark:key'),
      );
    });

    test('splits an ascii tag off a name but keeps max_temp whole', () {
      expect(
        roles('[x_t => 5_t]'),
        '[:open x:reference _t:tag =>:arrow 5:number _t:tag ]:close',
      );
      expect(roles('max_temp'), 'max_temp:reference');
      expect(roles('xₜ'), 'x:reference ₜ:tag');
    });
  });

  group('README notation', () {
    test('tight · / ^, spaced + and −, ₜ, ⇒ and ∞', () {
      expect(readmeNotation('a*b / c ^ 2'), 'a·b/c^2');
      expect(readmeNotation('a+b-c'), 'a + b − c');
      expect(readmeNotation('-x + (-y)'), '−x + (−y)');
      expect(readmeNotation('[0_t=>1_t]:x'), '[0ₜ ⇒ 1ₜ] : x');
      expect(readmeNotation('[=>] :'), '[⇒] : ');
      expect(readmeNotation('[0_t => inf]'), '[0ₜ ⇒ ∞]');
      expect(readmeNotation('f(a,b)'), 'f(a, b)');
    });
  });

  group('tag spelling', () {
    test('a typed character ends the tag', () {
      final v = _type('[x_t', ' ');
      expect(v.text, '[xₜ ');
      expect(v.selection.baseOffset, 4);
      expect(_type('[0_t =>5_t', ']').text, '[0_t =>5ₜ]');
      expect(_type('5_t', ',').text, '5ₜ,');
    });

    test('names, comments and pastes are left alone', () {
      expect(_type('max_t', 'e').text, 'max_te');
      expect(_type('max_temp', ' ').text, 'max_temp ');
      expect(_type('// x_t', ' ').text, '// x_t ');
      expect(_type('x', '_t ').text, 'x_t ');
    });

    test('Enter keeps the indent and opens a level after a bracket', () {
      const formatter = IndentFormatter();
      TextEditingValue enter(String before) => formatter.formatEditUpdate(
        TextEditingValue(
          text: before,
          selection: TextSelection.collapsed(offset: before.length),
        ),
        TextEditingValue(
          text: '$before\n',
          selection: TextSelection.collapsed(offset: before.length + 1),
        ),
      );
      expect(enter('h() {').text, 'h() {\n    ');
      expect(enter('\t[⇒] : 1,').text, '\t[⇒] : 1,\n\t');
      expect(enter('\tf(').text, '\tf(\n\t\t');
    });
  });

  group('symbol spelling', () {
    TextEditingValue at(String text, [int? caret]) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret ?? text.length),
    );

    test('a typed => and * become ⇒ and ·, a backspace gives them back', () {
      final f = SymbolSpellingFormatter();
      final arrow = f.formatEditUpdate(at('[0ₜ ='), at('[0ₜ =>'));
      expect(arrow.text, '[0ₜ ⇒');
      expect(arrow.selection.baseOffset, 5);
      expect(f.formatEditUpdate(arrow, at('[0ₜ ')).text, '[0ₜ =>');

      final times = f.formatEditUpdate(at('a b', 1), at('a* b', 2));
      expect(times.text, 'a· b');
      expect(times.selection.baseOffset, 2);
      final back = f.formatEditUpdate(times, at('a b', 1));
      expect((back.text, back.selection.baseOffset), ('a* b', 2));
    });

    test('comments, pastes and later backspaces are left alone', () {
      final f = SymbolSpellingFormatter();
      expect(f.formatEditUpdate(at('// a='), at('// a=>')).text, '// a=>');
      expect(f.formatEditUpdate(at('a'), at('a*b*')).text, 'a*b*');
      final times = f.formatEditUpdate(at('a'), at('a*'));
      final typed = f.formatEditUpdate(times, at('a·b'));
      expect(f.formatEditUpdate(typed, at('a·')).text, 'a·');
    });
  });

  group('program export', () {
    test('writes the source verbatim as UTF-8 .isn', () {
      const source = '\uFEFFh() {\r\n\t[0_t => 5ₜ] : 2*t·3,\n}';
      final file = exportProgram((
        study: 'orbit/../a:b',
        id: 3,
        source: source,
        inputs: const {},
        imports: const [],
      ));
      expect(file.name, 'orbit-..-a-b.isn');
      expect(file.bytes, utf8.encode(source));
      expect(file.bytes.take(3), [0xEF, 0xBB, 0xBF]);
    });
  });

  group('quick fixes', () {
    // Spans as the pinned core reports them.
    test('juxtaposition becomes a tight product', () {
      const source = 'h() {\n\t[⇒] : a/2v,\n}';
      final at = source.indexOf('2v');
      final fixes = quickFixes(source, _diagnostic('juxtaposition'), (
        at,
        at + 2,
      ));
      expect(fixes.single.replacement, '2·v');
      const spaced = 'y: a b';
      final fix = quickFixes(spaced, _diagnostic('juxtaposition'), (
        3,
        6,
      )).single;
      expect(
        spaced.replaceRange(fix.start, fix.end, fix.replacement),
        'y: a·b',
      );
    });

    test('ambiguous division offers both readings', () {
      const source = 'y: a/2v';
      final fixes = quickFixes(source, _diagnostic('ambiguous-division'), (
        3,
        7,
      ));
      expect(fixes.map((f) => f.replacement), ['a/(2·v)', '(a/2)·v']);
    });

    test('a tagged definition becomes a value at the point', () {
      const source = 'xₜ: 1';
      final fix = quickFixes(source, _diagnostic('tagged-definition'), (
        0,
        2,
      )).single;
      expect(
        source.replaceRange(fix.start, fix.end, fix.replacement),
        '[xₜ] : 1',
      );
    });

    test('the core\'s fixes come first; a hint gets no invented fix', () {
      const source = 'y: a b';
      final core = (
        severity: DiagnosticSeverity.error,
        code: 'juxtaposition',
        message: 'two values',
        range: null,
        fixes: const <DiagnosticFix>[
          (
            title: 'Write a·b',
            range: (document: 'draft', start: 3, end: 6),
            replacement: 'a·b',
          ),
          (
            title: 'Elsewhere',
            range: (document: 'other', start: 0, end: 1),
            replacement: 'x',
          ),
        ],
      );
      bool inDraft(SourceRange r) => r.document == 'draft';
      expect(
        diagnosticFixes(source, core, (3, 6), inDraft).map((f) => f.title),
        ['Write a·b'],
      );
      expect(
        diagnosticFixes(source, _diagnostic('juxtaposition'), (3, 6), inDraft)
            .single
            .replacement,
        'a·b',
      );
      final hint = (
        severity: DiagnosticSeverity.hint,
        code: 'juxtaposition',
        message: 'hint',
        range: null,
        fixes: const <DiagnosticFix>[],
      );
      expect(diagnosticFixes(source, hint, (3, 6), inDraft), isEmpty);
    });

    test('nothing without a usable range or a known code', () {
      expect(quickFixes('y: 1', _diagnostic('juxtaposition'), (3, 3)), isEmpty);
      expect(quickFixes('y: 1', _diagnostic('syntax'), (0, 1)), isEmpty);
    });
  });

  group('semantics', () {
    test('byte offsets become UTF-16 offsets', () {
      final offsets = Utf16Offsets('ₜ⇒x😀y');
      expect(offsets.fromByte(0), 0);
      expect(offsets.fromByte(3), 1);
      expect(offsets.fromByte(6), 2);
      expect(offsets.fromByte(7), 3);
      expect(offsets.fromByte(11), 5);
      expect(offsets.fromByte(1), isNull);
    });

    test('the outline marks definitions, inputs and their uses', () {
      const source = 'f(a, @b) {\n\t[⇒] : a·b,\n}';
      Map<String, Object> span(int start, int end) => {
        'in': 'source',
        'start': start,
        'end': end,
      };
      // `⇒` is three bytes in UTF-8 and `·` two.
      final bytes = source.length + 3;
      final spans = outlineSpans(source, {
        'streams': [
          {
            'name_span': span(0, 1),
            'span': span(0, bytes),
            'params': [
              {'name': 'a', 'anchor': false, 'span': span(2, 3)},
              {'name': 'b', 'anchor': true, 'span': span(6, 7)},
            ],
          },
        ],
      });
      final roles = {
        for (final s in spans)
          '${source.substring(s.start, s.end)}@${s.start}': (s.role, s.anchor),
      };
      expect(roles['f@0'], (NameRole.definition, false));
      expect(roles['a@2'], (NameRole.parameter, false));
      expect(roles['b@6'], (NameRole.parameter, true));
      expect(roles['a@${source.indexOf('a·')}'], (NameRole.parameter, false));
      expect(roles['b@${source.indexOf('·b') + 1}'], (
        NameRole.parameter,
        true,
      ));
    });
  });
}
