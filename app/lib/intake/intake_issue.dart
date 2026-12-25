import 'package:isn_core/isn_core.dart';

/// Why intake could not produce a preview. Each kind is one of the states every intake route
/// shows (design record §75 F); the message is the words shown to the user.
enum IntakeProblem {
  /// The link is not a GitHub file link, a manifest entry or a workbench example link.
  invalidLink,

  /// The repository, path or commit does not exist, or is private.
  notFound,

  /// The item is not something the chosen destination accepts, such as a folder for a view.
  wrongKind,

  /// The content cannot be read as text, or the core could not answer about it.
  unreadable,

  /// No network, and no exact cached copy of the pinned revision.
  offline,

  /// GitHub refused the request for its unauthenticated rate limit.
  rateLimited,

  /// A required argument was not written, such as a solver input; nothing is defaulted.
  missingArgument,

  /// The preview's base revision is no longer the displayed one.
  stale,
}

final class IntakeIssue implements Exception {
  const IntakeIssue(this.problem, this.message);

  final IntakeProblem problem;
  final String message;

  @override
  String toString() => message;
}

/// One line of requests to the ISN core in the shape of docs/json.md, answered with its JSON text.
typedef CoreRespond = Future<String> Function(String request);

/// Adapts an [IsnCore] to [CoreRespond]. Intake should open its own core: a core's latest
/// request wins, and intake must not drop the canvas's reads.
CoreRespond respondThrough(IsnCore core) => (request) async {
  final answer = await core.respond(request);
  return switch (answer) {
    Responded(:final json) => json,
    Unreadable(:final reason) => throw IntakeIssue(
      IntakeProblem.unreadable,
      reason,
    ),
    Failed(:final message) => throw IntakeIssue(
      IntakeProblem.unreadable,
      'The core stopped while checking this import: $message',
    ),
    Dropped() => throw const IntakeIssue(
      IntakeProblem.unreadable,
      'A newer check replaced this one.',
    ),
  };
};
