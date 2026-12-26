import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// The UTF-16 offsets of logical line starts, including an empty final line.
List<int> sourceLineOffsets(String source) => [
  0,
  for (var i = 0; i < source.length; i++)
    if (source.codeUnitAt(i) == 10) i + 1,
];

class SourceGutter extends StatefulWidget {
  const SourceGutter({
    super.key,
    required this.controller,
    required this.scroll,
    required this.editorKey,
    required this.sourceStyle,
    required this.numberStyle,
  });

  final TextEditingController controller;
  final ScrollController scroll;
  final GlobalKey editorKey;
  final TextStyle sourceStyle;
  final TextStyle numberStyle;

  @override
  State<SourceGutter> createState() => _SourceGutterState();
}

class _SourceGutterState extends State<SourceGutter> {
  final _paintKey = GlobalKey();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      key: _paintKey,
      painter: _SourceGutterPainter(
        controller: widget.controller,
        scroll: widget.scroll,
        editorKey: widget.editorKey,
        paintKey: _paintKey,
        sourceStyle: widget.sourceStyle,
        numberStyle: widget.numberStyle,
        textScaler: MediaQuery.textScalerOf(context),
        direction: Directionality.of(context),
      ),
    ),
  );
}

class _SourceGutterPainter extends CustomPainter {
  _SourceGutterPainter({
    required this.controller,
    required this.scroll,
    required this.editorKey,
    required this.paintKey,
    required this.sourceStyle,
    required this.numberStyle,
    required this.textScaler,
    required this.direction,
  }) : super(repaint: Listenable.merge([controller, scroll]));

  final TextEditingController controller;
  final ScrollController scroll;
  final GlobalKey editorKey;
  final GlobalKey paintKey;
  final TextStyle sourceStyle;
  final TextStyle numberStyle;
  final TextScaler textScaler;
  final TextDirection direction;

  String? _source;
  List<int> _starts = const [];

  RenderEditable? _editable() {
    RenderEditable? editable;
    void visit(Element element) {
      if (element is StatefulElement && element.state is EditableTextState) {
        editable = (element.state as EditableTextState).renderEditable;
      } else if (editable == null) {
        element.visitChildren(visit);
      }
    }

    editorKey.currentContext?.visitChildElements(visit);
    return editable;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final editable = _editable();
    final gutter = paintKey.currentContext?.findRenderObject();
    if (editable == null || gutter is! RenderBox || !editable.hasSize) return;
    if (_source != controller.text) {
      _source = controller.text;
      _starts = sourceLineOffsets(controller.text);
    }

    double lineBottom(int i) {
      final point = editable
          .getEndpointsForSelection(TextSelection.collapsed(offset: _starts[i]))
          .first
          .point;
      return gutter.globalToLocal(editable.localToGlobal(point)).dy;
    }

    var low = 0;
    var high = _starts.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (lineBottom(mid) < 0) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }

    final source = TextPainter(
      text: TextSpan(text: 'x', style: sourceStyle),
      textDirection: direction,
      textScaler: textScaler,
    )..layout();
    final sourceBaseline = source.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    source.dispose();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var i = low; i < _starts.length; i++) {
      final bottom = lineBottom(i);
      if (bottom - editable.preferredLineHeight > size.height) break;
      final number = TextPainter(
        text: TextSpan(text: '${i + 1}', style: numberStyle),
        textDirection: direction,
        textScaler: textScaler,
      )..layout();
      number.paint(
        canvas,
        Offset(
          size.width - number.width - 6,
          bottom -
              editable.preferredLineHeight +
              sourceBaseline -
              number.computeDistanceToActualBaseline(TextBaseline.alphabetic),
        ),
      );
      number.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SourceGutterPainter old) =>
      controller != old.controller ||
      scroll != old.scroll ||
      editorKey != old.editorKey ||
      sourceStyle != old.sourceStyle ||
      numberStyle != old.numberStyle ||
      textScaler != old.textScaler ||
      direction != old.direction;
}
