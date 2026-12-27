import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/shell/trace_failure.dart';

void main() {
  test(
    'trace overflow reports the missing trace without hiding the reading',
    () {
      expect(
        traceFailureMessage(
          StateError('RangeError: Maximum call stack size exceeded'),
        ),
        'Could not draw the full trace: a sample exceeded the evaluation '
        'stack. The current reading may still be available.',
      );
      expect(
        traceFailureMessage(StateError('worker disconnected')),
        contains('worker disconnected'),
      );
    },
  );
}
