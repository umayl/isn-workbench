import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/contracts/workbench.dart';
import 'package:isn_workbench/editor/editor_theme.dart';
import 'package:isn_workbench/editor/isn_editor.dart';
import 'package:isn_workbench/editor/source_controller.dart';
import 'package:isn_workbench/editor/source_semantics.dart';

final _theme = EditorTheme.fromTokens(
  jsonDecode(File('assets/theme/b-dark.json').readAsStringSync())
      as Map<String, dynamic>,
);

const _valid = 'height() {\n\t[0ₜ ⇒ 5ₜ] : 10 − t,\n}\n';

ModelRevision _revision(int id, String source) => (
  study: 'editor',
  id: id,
  source: source,
  inputs: const {},
  imports: const [],
);

Draft _draft(
  String source, {
  int generation = 0,
  List<StudyDiagnostic> diagnostics = const [],
}) =>
    (base: 1, generation: generation, source: source, diagnostics: diagnostics);

StudyDiagnostic _error(String code, String message, int start, int end) => (
  fixes: const <DiagnosticFix>[],
  severity: DiagnosticSeverity.error,
  code: code,
  message: message,
  range: (document: 'draft', start: start, end: end),
);

/// Holds the session's half: the draft and the displayed revision.
final class _Harness {
  final draft = ValueNotifier<Draft>(_draft(_valid));
  final displayed = ValueNotifier<ModelRevision>(_revision(1, _valid));
  final sent = <String>[];
  final focus = FocusNode();
  final key = GlobalKey<IsnEditorState>();

  IsnEditorState get editor => key.currentState!;

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const TextField(key: Key('before')),
              Expanded(
                child: ListenableBuilder(
                  listenable: Listenable.merge([draft, displayed]),
                  builder: (context, _) => IsnEditor(
                    key: key,
                    draft: draft.value,
                    displayed: displayed.value,
                    theme: _theme,
                    focusNode: focus,
                    onAction: (action) =>
                        sent.add((action as EditSource).source),
                  ),
                ),
              ),
              const TextField(key: Key('after')),
            ],
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
  }
}

EditableText _field(WidgetTester tester) => tester.widget<EditableText>(
  find.descendant(
    of: find.byType(IsnEditor),
    matching: find.byType(EditableText),
  ),
);

void _select(WidgetTester tester, int start, [int? end]) {
  _field(tester).controller.selection = TextSelection(
    baseOffset: start,
    extentOffset: end ?? start,
  );
}

Future<void> _key(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool control = false,
  bool shift = false,
}) async {
  if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

final class _PendingSemantics implements SourceSemantics {
  final sources = <String>[];
  final pending = <Completer<SourceSemanticsResult?>>[];

  @override
  Future<SourceSemanticsResult?> resolve(String source) {
    sources.add(source);
    final completer = Completer<SourceSemanticsResult?>();
    pending.add(completer);
    return completer.future;
  }

  void complete(int index, String source) => pending[index].complete((
    source: source,
    spans: [(start: 0, end: 1, kind: 'anchor', modifiers: <String>[])],
  ));
}

final class _FailingSemantics implements SourceSemantics {
  @override
  Future<SourceSemanticsResult?> resolve(String source) =>
      Future.error(StateError('core unavailable'));
}

void main() {
  testWidgets('semantic failures reach Flutter error reporting', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: IsnEditor(
          draft: _draft('x'),
          displayed: _revision(1, 'x'),
          theme: _theme,
          semantics: _FailingSemantics(),
          semanticsPause: Duration.zero,
          onAction: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(tester.takeException(), isA<StateError>());
  });

  testWidgets('semantic results follow the latest source and provider', (
    tester,
  ) async {
    final provider = _PendingSemantics();
    final selected = ValueNotifier<SourceSemantics?>(provider);
    addTearDown(selected.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<SourceSemantics?>(
            valueListenable: selected,
            builder: (context, semantics, _) => IsnEditor(
              draft: _draft('x'),
              displayed: _revision(1, 'x'),
              theme: _theme,
              semantics: semantics,
              semanticsPause: Duration.zero,
              onAction: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(provider.sources, ['x']);
    await tester.enterText(find.byType(EditableText), 'y');
    await tester.pump(const Duration(milliseconds: 1));
    expect(provider.sources, ['x', 'y']);
    provider.complete(0, 'x');
    await tester.pump();
    TextSpan painted() => _field(tester).controller.buildTextSpan(
      context: tester.element(find.byType(IsnEditor)),
      withComposing: false,
    );
    expect((painted().children!.first as TextSpan).style!.color, _theme.ink);
    provider.complete(1, 'y');
    await tester.pump();
    expect((painted().children!.first as TextSpan).style!.color, _theme.name);
    selected.value = null;
    await tester.pump();
    expect((painted().children!.first as TextSpan).style!.color, _theme.ink);
  });

  testWidgets('shows the source verbatim, tabs and CRLF included', (
    tester,
  ) async {
    final h = _Harness();
    const odd = 'h() {\r\n\t[⇒] :   1·2 +3,  // kept\r\n}';
    h.draft.value = _draft(odd);
    h.displayed.value = _revision(1, odd);
    await h.pump(tester);
    final controller = _field(tester).controller;
    expect(controller.text, odd);
    final span = controller.buildTextSpan(
      context: tester.element(find.byType(IsnEditor)),
      withComposing: false,
    );
    expect(span.toPlainText(), odd);
    expect(h.sent, isEmpty);
  });

  testWidgets('Victor Mono with ligatures off, colours from the tokens', (
    tester,
  ) async {
    final h = _Harness();
    await h.pump(tester);
    final style = _field(tester).style;
    expect(style.fontFamily, 'VictorMono');
    expect(
      style.fontFeatures,
      containsAll(const [
        FontFeature.disable('calt'),
        FontFeature.disable('liga'),
        FontFeature.disable('dlig'),
      ]),
    );
  });

  testWidgets('typing emits EditSource and spells a typed _t tag as ₜ', (
    tester,
  ) async {
    final h = _Harness();
    h.draft.value = _draft('y: [x_t');
    h.displayed.value = _revision(1, 'y: 1');
    await h.pump(tester);
    await tester.enterText(find.byType(EditableText).at(1), 'y: [x_t ');
    await tester.pump();
    expect(h.editor.text, 'y: [xₜ ');
    expect(h.sent, ['y: [xₜ ']);
  });

  testWidgets(
    'keeps an invalid draft, places its diagnostics, and jumps to them',
    (tester) async {
      final h = _Harness();
      await h.pump(tester);
      final invalid = _valid.replaceFirst('10 − t', '10 − ');
      await tester.enterText(find.byType(EditableText).at(1), invalid);
      await tester.pump();
      expect(h.sent.last, invalid);
      // The session answers the keystroke with diagnostics.
      final at = invalid.indexOf(',');
      h.draft.value = _draft(
        invalid,
        generation: 1,
        diagnostics: [
          _error('syntax', 'expected a value, found `,`', at, at + 1),
        ],
      );
      await tester.pump();
      expect(h.editor.text, invalid);
      expect(h.editor.placedDiagnostics.single.start, at);
      expect(
        find.text('Showing revision 1 · draft has 1 error', findRichText: true),
        findsOneWidget,
      );

      _select(tester, 0);
      await tester.pump();
      await tester.tap(
        find.text('Showing revision 1 · draft has 1 error', findRichText: true),
      );
      await tester.pump();
      expect(
        _field(tester).controller.selection,
        TextSelection(baseOffset: at, extentOffset: at + 1),
      );
      expect(find.textContaining('expected a value'), findsOneWidget);

      // A stale draft's diagnostics are never placed on newer text.
      await tester.enterText(find.byType(EditableText).at(1), '$invalid ');
      await tester.pump();
      expect(h.editor.placedDiagnostics, isEmpty);
      expect(find.textContaining('Showing revision'), findsNothing);
    },
  );

  testWidgets('an older echo is ignored; a restore replaces the text', (
    tester,
  ) async {
    final h = _Harness();
    await h.pump(tester);
    final field = find.byType(EditableText).at(1);
    await tester.enterText(field, '${_valid}a');
    await tester.enterText(field, '${_valid}ab');
    await tester.pump();
    h.draft.value = _draft('${_valid}a', generation: 1);
    await tester.pump();
    expect(h.editor.text, '${_valid}ab');
    h.draft.value = _draft('${_valid}ab', generation: 2);
    await tester.pump();
    expect(h.editor.text, '${_valid}ab');
    final sent = h.sent.length;
    // Undo or a return: the session puts a different source in the draft.
    h.draft.value = _draft(_valid, generation: 3);
    await tester.pump();
    expect(h.editor.text, _valid);
    expect(h.sent.length, sent, reason: 'a replacement is not an edit');
  });

  testWidgets('Tab indents; Escape then Tab leaves the editor', (tester) async {
    final h = _Harness();
    await h.pump(tester);
    _select(tester, _valid.indexOf('}'));
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.tab);
    expect(h.editor.text, _valid.replaceFirst('}', '\t}'));
    await _key(tester, LogicalKeyboardKey.tab, shift: true);
    expect(h.editor.text, _valid);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(find.text('Tab leaves the editor.'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.tab);
    expect(h.focus.hasFocus, isFalse);
    expect(h.editor.text, _valid);
  });

  testWidgets('F8 goes to the problem and Ctrl+. fixes it', (tester) async {
    final h = _Harness();
    const source = 'y: a/2v\n';
    h.displayed.value = _revision(1, 'y: 1\n');
    h.draft.value = _draft(
      source,
      diagnostics: [_error('juxtaposition', 'two values side by side', 5, 7)],
    );
    await h.pump(tester);
    _select(tester, 0);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.f8);
    expect(_field(tester).controller.selection.start, 5);
    await _key(tester, LogicalKeyboardKey.period, control: true);
    expect(find.text('Write the product as 2·v'), findsOneWidget);
    expect(find.text('Restore revision 1'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(h.editor.text, 'y: a/2·v\n');
    expect(h.sent.last, 'y: a/2·v\n');
  });

  testWidgets('Ctrl+. applies the core\'s fix for a hint as an edit', (
    tester,
  ) async {
    final h = _Harness();
    const source = 'y: [0ₜ ⇒ ∞ₜ] : 1\n';
    h.displayed.value = _revision(1, source);
    h.draft.value = _draft(
      source,
      diagnostics: [
        (
          severity: DiagnosticSeverity.hint,
          code: 'long-form',
          message: 'the end is already open',
          range: (document: 'draft', start: 6, end: 11),
          fixes: const [
            (
              title: 'Write [0ₜ ⇒]',
              range: (document: 'draft', start: 6, end: 11),
              replacement: ' ⇒',
            ),
          ],
        ),
      ],
    );
    await h.pump(tester);
    _select(tester, 9);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.period, control: true);
    expect(find.text('Write [0ₜ ⇒]'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(h.editor.text, 'y: [0ₜ ⇒] : 1\n');
    expect(h.sent.last, 'y: [0ₜ ⇒] : 1\n');
  });

  testWidgets('Restore revision brings back the displayed source', (
    tester,
  ) async {
    final h = _Harness();
    h.draft.value = _draft(
      'y: ,\n',
      diagnostics: [_error('syntax', 'expected a value', 3, 4)],
    );
    h.displayed.value = _revision(4, 'y: 1\n');
    await h.pump(tester);
    _select(tester, 3);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.period, control: true);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('Restore revision 4'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(h.editor.text, 'y: 1\n');
    expect(h.sent.last, 'y: 1\n');
  });

  testWidgets('Ctrl+Space suggests names and spellings in README notation', (
    tester,
  ) async {
    final h = _Harness();
    const source = 'speed: 2\ny: sp';
    h.draft.value = _draft(source);
    await h.pump(tester);
    _select(tester, source.length);
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.space, control: true);
    expect(find.text('speed'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.tab);
    expect(h.editor.text, 'speed: 2\ny: speed');
  });

  testWidgets('Ctrl+F finds and Ctrl+/ comments lines', (tester) async {
    final h = _Harness();
    await h.pump(tester);
    await _key(tester, LogicalKeyboardKey.keyF, control: true);
    await tester.enterText(find.byType(EditableText).at(1), 't');
    await tester.pump();
    expect(find.text('1 of 2'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(h.focus.hasFocus, isTrue);
    _select(tester, 0);
    await _key(tester, LogicalKeyboardKey.slash, control: true);
    expect(h.editor.text, '// $_valid');
  });

  testWidgets('diagnostics are drawn as wavy underlines at their spans', (
    tester,
  ) async {
    final h = _Harness();
    h.draft.value = _draft(
      'y: a b\n',
      diagnostics: [_error('juxtaposition', 'two values', 3, 6)],
    );
    await h.pump(tester);
    final controller = _field(tester).controller as SourceController;
    final span = controller.buildTextSpan(
      context: tester.element(find.byType(IsnEditor)),
      withComposing: false,
    );
    final underlined = <String>[];
    span.visitChildren((child) {
      if (child is TextSpan &&
          child.style?.decorationStyle == TextDecorationStyle.wavy) {
        underlined.add(child.text!);
      }

      return true;
    });
    expect(underlined.join(), 'a b');
  });

  testWidgets('a hint fades its text instead of underlining it', (
    tester,
  ) async {
    final h = _Harness();
    const source = 'y: [0ₜ ⇒ ∞ₜ] : 1\n';
    h.draft.value = _draft(
      source,
      diagnostics: [
        (
          fixes: const <DiagnosticFix>[],
          severity: DiagnosticSeverity.hint,
          code: 'long-form',
          message: 'write [0ₜ ⇒]',
          range: (document: 'draft', start: 9, end: 11),
        ),
      ],
    );
    await h.pump(tester);
    final controller = _field(tester).controller as SourceController;
    final span = controller.buildTextSpan(
      context: tester.element(find.byType(IsnEditor)),
      withComposing: false,
    );
    final faded = <String>[];
    span.visitChildren((child) {
      if (child is TextSpan) {
        expect(child.style?.decoration, isNot(TextDecoration.underline));
        if ((child.style?.color?.a ?? 1) < 0.9) faded.add(child.text!);
      }
      return true;
    });
    expect(faded.join(), source.substring(9, 11));
  });

  test('suggestions write README notation', () {
    const source = 'r: 10\nh() {\n\t[⇒] : r\n}';
    final offered = suggestions(source, caret: source.length);
    final labels = offered.map((s) => s.label).toList();
    expect(labels.first, 'r');
    expect(labels, containsAll(['⇒', 'ₜ', '[0ₜ ⇒ 1ₜ] :', '[⇒] :']));
    final interval = offered.firstWhere((s) => s.label == '[0ₜ ⇒ 1ₜ] :');
    expect(interval.insert, '[0ₜ ⇒ 1ₜ] : ');
    expect(interval.select, (1, 2));
  });
}
