import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/player/listen_tracker.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

const _track = SourceTrack(
  source: 'youtube',
  id: 't1',
  title: 'Song',
  artist: 'Artist',
  duration: Duration(seconds: 200),
);

void _feed(ListenTracker tracker, int seconds, {int from = 0}) {
  tracker.onPosition(Duration(seconds: from), playing: true);
  for (var i = 1; i <= seconds; i++) {
    tracker.onPosition(Duration(seconds: from + i), playing: true);
  }
}

void main() {
  test('ignores tracks shorter than 20 seconds and unknown durations', () {
    final tracker = ListenTracker();
    tracker.startTrack(
      const SourceTrack(
        source: 'youtube',
        id: 'short',
        title: 'Short',
        artist: 'A',
        duration: Duration(seconds: 15),
      ),
    );
    _feed(tracker, 15);
    expect(tracker.evaluate(completed: false), isNull);

    tracker.startTrack(
      const SourceTrack(
        source: 'youtube',
        id: 'unknown',
        title: 'X',
        artist: 'A',
      ),
    );
    _feed(tracker, 30);
    expect(tracker.evaluate(completed: false), isNull);
  });

  test('grades 25%, 50% and 75%+ by real played time', () {
    final tracker = ListenTracker();

    tracker.startTrack(_track);
    _feed(tracker, 40); // 20%
    expect(tracker.evaluate(completed: false), ListenSignal.dislike25);

    tracker.startTrack(_track);
    _feed(tracker, 100); // 50%
    expect(tracker.evaluate(completed: false), ListenSignal.neutral);

    tracker.startTrack(_track);
    _feed(tracker, 150); // 75%
    expect(tracker.evaluate(completed: false), ListenSignal.completed75);
  });

  test('a manual seek to the end does not count as a full listen', () {
    final tracker = ListenTracker();
    tracker.startTrack(_track);
    _feed(tracker, 5);
    tracker.onSeek();
    // The user jumps near the end and plays the last 5 seconds.
    tracker.onPosition(const Duration(seconds: 195), playing: true);
    for (var s = 196; s <= 200; s++) {
      tracker.onPosition(Duration(seconds: s), playing: true);
    }
    // Only 10 real seconds were played, so this is a quick skip.
    expect(tracker.played, const Duration(seconds: 10));
    expect(tracker.evaluate(completed: false), ListenSignal.quickSkip);
  });

  test('paused ticks do not add listening time', () {
    final tracker = ListenTracker();
    tracker.startTrack(_track);
    tracker.onPosition(Duration.zero, playing: true);
    for (var s = 1; s <= 30; s++) {
      tracker.onPosition(Duration(seconds: s), playing: false);
    }
    expect(tracker.played, Duration.zero);
  });

  test('quick skip needs less than 15 seconds or 10 percent', () {
    final tracker = ListenTracker();
    tracker.startTrack(_track);
    _feed(tracker, 10);
    expect(tracker.evaluate(completed: false), ListenSignal.quickSkip);

    tracker.startTrack(_track);
    _feed(tracker, 30);
    expect(tracker.evaluate(completed: false), ListenSignal.dislike25);
  });

  test('Skip-Spam Guard activates after 3 quick skips within 60 seconds', () {
    var now = DateTime(2026, 1, 1, 12);
    final tracker = ListenTracker(now: () => now);
    for (var i = 0; i < 2; i++) {
      tracker.startTrack(_track);
      _feed(tracker, 4);
      expect(tracker.evaluate(completed: false), ListenSignal.quickSkip);
      expect(tracker.inSkipSpamGuard(), isFalse);
    }
    tracker.startTrack(_track);
    _feed(tracker, 4);
    expect(tracker.evaluate(completed: false), ListenSignal.quickSkip);
    expect(tracker.inSkipSpamGuard(), isTrue);

    // A deliberate 25% listen right after the spam sees the guard.
    tracker.startTrack(_track);
    _feed(tracker, 40);
    expect(tracker.evaluate(completed: false), ListenSignal.dislike25);
    expect(tracker.lastGuardActive, isTrue);

    // After the 60 second window the guard turns off again.
    now = now.add(const Duration(seconds: 61));
    expect(tracker.inSkipSpamGuard(), isFalse);
  });

  test('a real listen breaks the quick-skip streak', () {
    final now = DateTime(2026, 1, 1, 12);
    final tracker = ListenTracker(now: () => now);
    for (var i = 0; i < 2; i++) {
      tracker.startTrack(_track);
      _feed(tracker, 4);
      tracker.evaluate(completed: false);
    }
    tracker.startTrack(_track);
    _feed(tracker, 100);
    expect(tracker.evaluate(completed: false), ListenSignal.neutral);
    tracker.startTrack(_track);
    _feed(tracker, 4);
    tracker.evaluate(completed: false);
    expect(tracker.inSkipSpamGuard(), isFalse);
  });

  test('natural completion gives the 75%+ signal', () {
    final tracker = ListenTracker();
    tracker.startTrack(_track);
    _feed(tracker, 120);
    expect(tracker.evaluate(completed: true), ListenSignal.completed75);
  });
}
