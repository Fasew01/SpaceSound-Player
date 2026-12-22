import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/playlist_advance_tracker.dart';

void main() {
  group('PlaylistAdvanceTracker', () {
    test('detects a native auto-advance to the preloaded next item', () {
      final tracker = PlaylistAdvanceTracker();
      expect(tracker.observe(0), isFalse);
      expect(tracker.observe(1), isTrue);
      expect(tracker.currentIndex, 1);
    });

    test('a programmatic load or seek is not reported as completion', () {
      final tracker = PlaylistAdvanceTracker();
      tracker.observe(1); // end of track one
      tracker.jumpTo(1);
      expect(tracker.observe(1), isFalse);
      tracker.jumpTo(0);
      expect(tracker.observe(0), isFalse);
      expect(tracker.observe(null), isFalse);
    });

    test('backward index changes update silently', () {
      final tracker = PlaylistAdvanceTracker(2);
      expect(tracker.observe(1), isFalse);
      expect(tracker.currentIndex, 1);
    });
  });
}
