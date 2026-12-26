import 'package:flutter/material.dart';

/// Shows the complete coordinate as one accessible value while allowing the
/// fractional part to sit below the whole-number baseline.
class CoordinateDisplay extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final dot = value.indexOf('.');
    final whole = dot < 0 ? value : value.substring(0, dot);
    final fraction = dot < 0 ? '' : value.substring(dot);
    final size = style.fontSize!;
    final scaledSize = MediaQuery.textScalerOf(context).scale(size);
    final drop = fraction.isEmpty ? 0.0 : scaledSize * 44 / 210;
    return Semantics(
      container: true,
      label: 'Coordinate $value$unit',
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(bottom: drop),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(whole, maxLines: 1, style: style),
                if (fraction.isNotEmpty) ...[
                  SizedBox(width: scaledSize * 4 / 210),
                  Transform.translate(
                    offset: Offset(0, drop),
                    child: Text(
                      fraction,
                      maxLines: 1,
                      style: style.copyWith(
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
    );
  }
}
