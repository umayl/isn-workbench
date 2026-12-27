import 'package:flutter/material.dart';

import '../orbit_theme.dart';
import 'orbit_reading_button.dart' show unboxedActionStyle;

class GapSlip extends StatelessWidget {
  const GapSlip({
    super.key,
    required this.palette,
    required this.stream,
    required this.coordinate,
    required this.onClose,
    this.onOpenSource,
    this.compact = false,
  });

  final OrbitTheme palette;
  final String stream;
  final String coordinate;
  final VoidCallback onClose;
  final VoidCallback? onOpenSource;
  final bool compact;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    label: '$stream has no value at coordinate $coordinate',
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: palette.ground,
        border: Border.all(color: palette.secondary, width: palette.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (compact)
              Text(
                '$stream · no value · $coordinate',
                style: TextStyle(
                  fontFamily: palette.uiFont,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              )
            else ...[
              Text(
                '$stream has no value here',
                style: TextStyle(
                  fontFamily: palette.uiFont,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Coordinate $coordinate',
                style: TextStyle(
                  fontFamily: palette.notationFont,
                  color: palette.gap,
                ),
              ),
            ],
            Wrap(
              spacing: 12,
              children: [
                if (onOpenSource != null)
                  TextButton(
                    onPressed: onOpenSource,
                    style: unboxedActionStyle(palette),
                    child: const Text('Show source'),
                  ),
                TextButton(
                  onPressed: onClose,
                  style: unboxedActionStyle(palette),
                  child: const Text('Close'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
