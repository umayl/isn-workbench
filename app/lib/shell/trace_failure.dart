String traceFailureMessage(Object error) {
  final detail = '$error';
  if (detail.contains('RangeError: Maximum call stack size exceeded')) {
    return 'Could not draw the full trace: a sample exceeded the evaluation '
        'stack. The current reading may still be available.';
  }
  return 'Could not draw the view trace. $detail';
}
