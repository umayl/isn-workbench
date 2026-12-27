import '../contracts/workbench.dart';
import 'share_identity_none.dart'
    if (dart.library.io) 'share_identity_io.dart'
    if (dart.library.js_interop) 'share_identity_web.dart'
    as platform;

typedef OpenedTrailResume = ({
  StudyId study,
  TrailId cursor,
  AxisCoordinate coordinate,
  String readingQuery,
  List<String> alsoRead,
  Map<String, String> queries,
});

/// The browser history entry survives reload, but a newly opened link gets
/// a new study. This identity is not put into the shared URL.
String sharedStudyIdentity(String fragment) => platform.identity(fragment);

void rememberOpenedTrail(OpenedTrailResume value) => platform.remember(value);

OpenedTrailResume? resumeOpenedTrail() => platform.resume();

Map<String, Object?> encodeOpenedTrailResume(OpenedTrailResume value) => {
  'study': value.study,
  'cursor': value.cursor,
  'key': value.coordinate.key,
  'display': value.coordinate.display,
  'number': value.coordinate.number?.toString(),
  'readingQuery': value.readingQuery,
  'alsoRead': value.alsoRead,
  'queries': value.queries,
};

OpenedTrailResume decodeOpenedTrailResume(Map value) {
  try {
    return (
      study: value['study'] as String,
      cursor: value['cursor'] as String,
      coordinate: (
        key: value['key'] as String,
        display: value['display'] as String,
        number: value['number'] == null
            ? null
            : double.parse(value['number'] as String),
      ),
      readingQuery: value['readingQuery'] as String,
      alsoRead: List<String>.unmodifiable(
        (value['alsoRead'] as List).cast<String>(),
      ),
      queries: Map<String, String>.unmodifiable(
        (value['queries'] as Map).cast<String, String>(),
      ),
    );
  } on Object {
    throw const FormatException('The opened trail cannot be resumed.');
  }
}
