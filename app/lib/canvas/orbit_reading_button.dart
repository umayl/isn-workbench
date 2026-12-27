import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../contracts/workbench.dart';
import '../history/history_panel.dart';
import '../orbit_theme.dart';

class OrbitReadingButton extends StatefulWidget {
  const OrbitReadingButton({
    super.key,
    required this.palette,
    required this.frame,
    required this.onInspect,
    this.onReadAcrossEdits,
    this.focusNode,
    this.desktop = false,
  });

  final OrbitTheme palette;
  final ReadFrame? frame;
  final VoidCallback onInspect;
  final void Function(String stream, ReadFrame frame)? onReadAcrossEdits;
  final FocusNode? focusNode;
  final bool desktop;

  @override
  State<OrbitReadingButton> createState() => _OrbitReadingButtonState();
}

class _OrbitReadingButtonState extends State<OrbitReadingButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    final entry = frame?.readings.entries.firstOrNull;
    if (frame == null || entry == null) return const SizedBox.shrink();
    final reading = entry.value;
    final shown = presentReading(reading);
    final full = reading.exact == true && reading.key != null
        ? reading.key!
        : reading.display;
    final detail = _readingDetail(reading, frame, condensed: shown.condensed);
    final spoken = shown.condensed
        ? '${entry.key}, ${shown.rounded ? 'approximately ' : ''}'
              '${shown.text.replaceFirst('≈ ', '')}, '
              '${reading.exact == true ? 'exact value' : 'full value'} $full'
              '${detail == null ? '' : ', $detail'}'
        : null;
    final button = TextButton(
      focusNode: widget.focusNode,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onPressed: () {
        widget.onInspect();
        if (shown.condensed) {
          _showFullReading(context, entry.key, full, reading.exact == true);
        }
      },
      style: TextButton.styleFrom(
        foregroundColor: widget.palette.ink,
        backgroundColor: Colors.transparent,
        overlayColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: widget.desktop ? Alignment.centerLeft : Alignment.center,
      ),
      child: Semantics(
        label: spoken,
        excludeSemantics: spoken != null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${entry.key}  ',
                    style: TextStyle(
                      color: widget.palette.secondary,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                  TextSpan(
                    text: shown.text,
                    style: TextStyle(
                      fontFamily: widget.palette.notationFont,
                      fontSize: widget.desktop ? 20 : null,
                    ),
                  ),
                ],
                style: TextStyle(
                  decoration: _focused ? TextDecoration.underline : null,
                  decorationColor: widget.palette.secondary,
                ),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (detail != null)
              Text(
                detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: widget.palette.secondary),
              ),
          ],
        ),
      ),
    );
    final onRead = widget.onReadAcrossEdits;
    return onRead == null
        ? button
        : ReadAcrossEditsTarget(
            stream: entry.key,
            onRead: () => onRead(entry.key, frame),
            child: button,
          );
  }

  void _showFullReading(
    BuildContext context,
    String stream,
    String value,
    bool exact,
  ) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: widget.palette.ground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
          side: BorderSide(color: widget.palette.secondary),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$stream · ${exact ? 'exact value' : 'full value'}',
                  style: TextStyle(color: widget.palette.ink),
                ),
                const SizedBox(height: 12),
                Semantics(
                  label: '${exact ? 'Exact' : 'Full'} value: $value',
                  child: ExcludeSemantics(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SelectableText(
                        value,
                        style: TextStyle(
                          fontFamily: widget.palette.notationFont,
                          color: widget.palette.ink,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: () =>
                          Clipboard.setData(ClipboardData(text: value)),
                      style: unboxedActionStyle(widget.palette),
                      child: const Text('Copy value'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      style: unboxedActionStyle(widget.palette),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

ButtonStyle unboxedActionStyle(OrbitTheme palette) =>
    TextButton.styleFrom(
      foregroundColor: palette.ink,
      overlayColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      shape: const RoundedRectangleBorder(),
    ).copyWith(
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: palette.secondary)
            : BorderSide.none,
      ),
    );

typedef PresentedReading = ({String text, bool condensed, bool rounded});

PresentedReading presentReading(ReadingValue reading) {
  final text = switch (reading.kind) {
    ReadingKind.value => reading.display,
    ReadingKind.gap => 'No value',
    ReadingKind.empty => '∅',
    ReadingKind.unfinished => 'Unfinished',
    ReadingKind.depends => 'Depends on an input',
    ReadingKind.error => 'Reading unavailable',
  };
  if (reading.kind != ReadingKind.value ||
      (text.length <= 18 && (reading.key?.length ?? 0) <= 18)) {
    return (text: text, condensed: false, rounded: false);
  }
  final ratio = _numericRatio(
    reading.exact == true && reading.key != null ? reading.key! : text,
  );
  if (ratio == null) {
    return (text: 'Value available', condensed: true, rounded: false);
  }
  final decimal = _conciseDecimal(ratio.$1, ratio.$2);
  final approximate = decimal.rounded || reading.exact == false;
  return (
    text: '${approximate ? '≈ ' : ''}${decimal.text}',
    condensed: true,
    rounded: approximate,
  );
}

(BigInt, BigInt)? _numericRatio(String value) {
  if (value.length > 2000) return null;
  final fraction = RegExp(r'^([+-]?\d+)/(\d+)$').firstMatch(value);
  if (fraction != null) {
    final numerator = BigInt.tryParse(fraction[1]!);
    final denominator = BigInt.tryParse(fraction[2]!);
    if (numerator == null ||
        denominator == null ||
        denominator == BigInt.zero) {
      return null;
    }
    return (numerator, denominator);
  }
  final decimal = RegExp(r'^([+-]?)(\d+)(?:\.(\d*))?(?:[eE]([+-]?\d+))?$')
      .firstMatch(value);
  if (decimal == null) return null;
  final exponent = int.tryParse(decimal[4] ?? '0');
  if (exponent == null || exponent.abs() > 2000) return null;
  final fractional = decimal[3] ?? '';
  var numerator = BigInt.parse('${decimal[1]}${decimal[2]}$fractional');
  final scale = fractional.length - exponent;
  if (scale < 0) numerator *= BigInt.from(10).pow(-scale);
  return (numerator, scale > 0 ? BigInt.from(10).pow(scale) : BigInt.one);
}

({String text, bool rounded}) _conciseDecimal(
  BigInt numerator,
  BigInt denominator,
) {
  if (numerator == BigInt.zero) return (text: '0', rounded: false);
  final negative = numerator.isNegative;
  final n = numerator.abs();
  final ten = BigInt.from(10);
  var exponent = n.toString().length - denominator.toString().length;
  if (exponent >= 0
      ? n < denominator * ten.pow(exponent)
      : n * ten.pow(-exponent) < denominator) {
    exponent--;
  }
  final shift = 7 - exponent;
  final scaledNumerator = shift >= 0 ? n * ten.pow(shift) : n;
  final scaledDenominator = shift < 0
      ? denominator * ten.pow(-shift)
      : denominator;
  final division = scaledNumerator ~/ scaledDenominator;
  final remainder = scaledNumerator.remainder(scaledDenominator);
  var digits =
      division +
      (remainder * BigInt.two >= scaledDenominator ? BigInt.one : BigInt.zero);
  if (digits >= ten.pow(8)) {
    digits ~/= ten;
    exponent++;
  }
  final raw = digits.toString().padLeft(8, '0');
  String text;
  if (exponent >= 8 || exponent <= -5) {
    final tail = raw.substring(1).replaceFirst(RegExp(r'0+$'), '');
    text =
        '${raw[0]}${tail.isEmpty ? '' : '.$tail'}e${exponent >= 0 ? '+' : ''}$exponent';
  } else {
    final position = exponent + 1;
    if (position <= 0) {
      text = '0.${'0' * -position}$raw';
    } else if (position >= raw.length) {
      text = '$raw${'0' * (position - raw.length)}';
    } else {
      text = '${raw.substring(0, position)}.${raw.substring(position)}';
    }
    if (text.contains('.')) {
      text = text
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
  }
  return (
    text: '${negative ? '-' : ''}$text',
    rounded: remainder != BigInt.zero,
  );
}

String? _readingDetail(
  ReadingValue reading,
  ReadFrame frame, {
  required bool condensed,
}) {
  final parts = <String>[];
  if (reading.kind == ReadingKind.value) {
    if (condensed) {
      parts.add(
        reading.exact == true ? 'exact value on inspection' : 'inspect value',
      );
    } else {
      if (reading.exact == true &&
          reading.key != null &&
          reading.key != reading.display) {
        parts.add('= ${reading.key}');
      }
      if (reading.exact == true) parts.add('exact');
      if (reading.exact == false) parts.add('≈');
    }
  }
  final range = reading.from;
  final model = frame.request.context.model;
  if (range != null &&
      range.document == '${model.study}:${model.id}' &&
      range.start >= 0 &&
      range.start <= model.source.length) {
    final line =
        '\n'.allMatches(model.source.substring(0, range.start)).length + 1;
    parts.add('from line $line');
  }
  return parts.isEmpty ? null : parts.join('  ·  ');
}
