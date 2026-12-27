import 'share_identity.dart';

String identity(String fragment) =>
    'shared:${DateTime.now().microsecondsSinceEpoch}';

void remember(OpenedTrailResume value, {bool clearAddress = false}) {}
OpenedTrailResume? resume() => null;
