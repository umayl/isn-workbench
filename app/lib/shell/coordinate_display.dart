import 'dart:async';

import 'package:flutter/material.dart';

/// Shows the complete coordinate as one accessible value while allowing the
/// fractional part to sit below the whole-number baseline.
class CoordinateDisplay extends StatefulWidget {
  const CoordinateDisplay({
    super.key,
    required this.value,
    required this.unit,
    required this.style,
  });

  final String value;
  final String unit;
  final TextStyle style;

  @override
  State<CoordinateDisplay> createState() => _CoordinateDisplayState();
}

class _CoordinateDisplayState extends State<CoordinateDisplay> {
  Timer? _settle;
  double _direction = 0;
  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _settle?.cancel();
      _direction = 0;
    }
  }

  @override
  void didUpdateWidget(CoordinateDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_reducedMotion || oldWidget.value == widget.value) return;
    final before = double.tryParse(oldWidget.value.replaceAll('−', '-'));
    final after = double.tryParse(widget.value.replaceAll('−', '-'));
    if (before == null ||
        after == null ||
        !before.isFinite ||
        !after.isFinite) {
      _settle?.cancel();
      _direction = 0;
      return;
    }
    if (before == after) return;
    _direction = after > before ? -1 : 1;
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 110), () {
      if (!mounted) return;
      setState(() => _direction = 0);
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dot = widget.value.indexOf('.');
    final whole = dot < 0 ? widget.value : widget.value.substring(0, dot);
    final fraction = dot < 0 ? '' : widget.value.substring(dot);
    final size = widget.style.fontSize!;
    final scaledSize = MediaQuery.textScalerOf(context).scale(size);
    final drop = fraction.isEmpty ? 0.0 : scaledSize * 44 / 210;
    return Semantics(
      container: true,
      label: 'Coordinate ${widget.value}${widget.unit}',
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(bottom: drop),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _direction),
              duration: _reducedMotion
                  ? Duration.zero
                  : Duration(milliseconds: _direction == 0 ? 180 : 120),
              curve: Curves.easeOutCubic,
              builder: (context, direction, child) => Transform.translate(
                key: const ValueKey('coordinate-motion'),
                offset: Offset(0, direction * scaledSize * 0.012),
                child: child,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(whole, maxLines: 1, style: widget.style),
                  if (fraction.isNotEmpty) ...[
                    SizedBox(width: scaledSize * 4 / 210),
                    Transform.translate(
                      offset: Offset(0, drop),
                      child: Text(
                        fraction,
                        maxLines: 1,
                        style: widget.style.copyWith(
                          fontSize: size * 0.62,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
