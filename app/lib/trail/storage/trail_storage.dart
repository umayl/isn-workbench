import '../../contracts/workbench.dart';
import 'trail_storage_none.dart'
    if (dart.library.io) 'trail_storage_io.dart'
    if (dart.library.js_interop) 'trail_storage_web.dart'
    as platform;

/// A separate namespace for trails made with explicit-coordinate semantics.
const trailStorageNamespace = 'explicit-coordinates-v2';

String webTrailStorageKey(StudyId study) =>
    'isn-workbench.trail.$trailStorageNamespace.$study';

/// Durable text per study. [write] replaces the previous text atomically:
/// a reader sees either the old or the new text, never a mix.
abstract interface class TrailStorage {
  Future<String?> read(StudyId study);
  Future<void> write(StudyId study, String text);

  /// Desktop: a file per study in the user's application data. Web:
  /// `localStorage` for this origin.
  factory TrailStorage.platform() => platform.platformStorage();
}

final class MemoryTrailStorage implements TrailStorage {
  final texts = <StudyId, String>{};

  @override
  Future<String?> read(StudyId study) async => texts[study];

  @override
  Future<void> write(StudyId study, String text) async => texts[study] = text;
}
