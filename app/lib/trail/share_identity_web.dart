import 'dart:js_interop';
import 'dart:math';

import 'share_identity.dart';

@JS('window.history')
external _History get _history;

extension type _History._(JSObject _) implements JSObject {
  external JSAny? get state;
  external void replaceState(JSAny? data, JSString unused, [JSString? url]);
}

String identity(String fragment) {
  final data = _history.state?.dartify();
  final existing = data is Map ? data : const {};
  if (existing['isnShareFragment'] == fragment &&
      existing['isnShareStudy'] is String) {
    return existing['isnShareStudy'] as String;
  }
  final id =
      'shared:${DateTime.now().microsecondsSinceEpoch}:${Random().nextInt(0x7fffffff)}';
  _history.replaceState(
    {...existing, 'isnShareFragment': fragment, 'isnShareStudy': id}.jsify(),
    ''.toJS,
  );
  return id;
}

void remember(OpenedTrailResume value, {bool clearAddress = false}) {
  final previous = _history.state?.dartify();
  final existing = previous is Map ? previous : const {};
  final state = {
    ...existing,
    'isnOpenedTrail': encodeOpenedTrailResume(value),
  }.jsify();
  if (clearAddress) {
    _history.replaceState(
      state,
      ''.toJS,
      Uri.base.replace(query: '', fragment: '').toString().toJS,
    );
  } else {
    _history.replaceState(state, ''.toJS);
  }
}

OpenedTrailResume? resume() {
  final data = _history.state?.dartify();
  if (data is! Map || !data.containsKey('isnOpenedTrail')) return null;
  try {
    return decodeOpenedTrailResume(data['isnOpenedTrail'] as Map);
  } on Object {
    throw const FormatException('The opened trail cannot be resumed.');
  }
}
