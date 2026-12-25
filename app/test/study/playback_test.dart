import 'package:flutter_test/flutter_test.dart';
import 'package:isn_workbench/study.dart';

void main() {
  test('one second of playback crosses one unit of the axis', () {
    var now = Duration.zero;
    final playback = Playback(
      from: 25,
      to: 300,
      stepsPerUnit: 100,
      elapsed: () => now,
    );
    expect(playback.next(), 25);
    expect(playback.next(), isNull);
    now = const Duration(milliseconds: 1000);
    expect(playback.next(), 125);
  });

  test('a slow read skips the steps passed while waiting', () {
    var now = Duration.zero;
    final playback = Playback(
      from: 0,
      to: 300,
      stepsPerUnit: 100,
      elapsed: () => now,
    );
    expect(playback.next(), 0);
    now = const Duration(milliseconds: 740);
    expect(playback.next(), 74);
    now = const Duration(milliseconds: 755);
    expect(playback.next(), 75);
  });

  test('playback ends exactly at its last step', () {
    var now = Duration.zero;
    final playback = Playback(
      from: 290,
      to: 300,
      stepsPerUnit: 100,
      elapsed: () => now,
    );
    playback.next();
    expect(playback.finished, isFalse);
    now = const Duration(seconds: 5);
    expect(playback.next(), 300);
    expect(playback.finished, isTrue);
    expect(playback.next(), isNull);
  });

  test('playback toward an earlier step runs backward', () {
    var now = Duration.zero;
    final playback = Playback(
      from: 100,
      to: 0,
      stepsPerUnit: 100,
      elapsed: () => now,
    );
    now = const Duration(milliseconds: 400);
    expect(playback.next(), 60);
    now = const Duration(seconds: 2);
    expect(playback.next(), 0);
    expect(playback.finished, isTrue);
  });
}
