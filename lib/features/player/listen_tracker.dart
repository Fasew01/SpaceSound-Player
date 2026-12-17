import 'package:spacesound/features/sources/models/source_track.dart';

/// Listening outcome for one track, based on the real played time.
enum ListenSignal {
  /// The track was skipped before 15 seconds or 10% of its length.
  quickSkip,

  /// About 25% listened: a mild negative signal.
  dislike25,

  /// About 50% listened: neutral.
  neutral,

  /// 70% or more listened: a positive completion signal.
  completed75,
}

/// Counts the real time the audio was playing and turns it into graded
/// listening signals.
///
/// Position ticks are used only while the player is playing and only small
/// forward deltas are added. A manual seek resets the baseline, so dragging
/// to the end never counts as a full listen.
final class ListenTracker {
  /// Tracks shorter than this are ignored.
  static const Duration minTrackDuration = Duration(seconds: 20);

  /// The minimum real listen time before a skip is not a quick skip.
  static const Duration quickSkipDuration = Duration(seconds: 15);

  /// A skip below this share of the track is also a quick skip.
  static const double quickSkipRatio = 0.10;

  /// Below this share (with enough played time) gives the 25% signal.
  static const double dislike25MinRatio = 0.15;

  /// From this share the signal is 25% negative.
  static const double dislike25MaxRatio = 0.40;

  /// From this share the signal is positive completion.
  static const double completed75Ratio = 0.70;

  /// The sliding window for quick-skip detection.
  static const Duration skipSpamWindow = Duration(seconds: 60);

  /// Number of quick skips that turns on the Skip-Spam Guard.
  static const int skipSpamCount = 3;

  /// The largest position delta treated as real playback instead of a seek.
  static const Duration maxPlaybackDelta = Duration(seconds: 2);

  final List<DateTime> _quickSkips = <DateTime>[];
  SourceTrack? _track;
  Duration? _duration;
  Duration _played = Duration.zero;
  Duration? _lastPosition;
  bool _lastGuardActive = false;
  DateTime Function() _now;

  /// Creates a tracker. [now] is injectable for tests.
  ListenTracker({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Replaces the clock, for tests.
  set clock(DateTime Function() value) => _now = value;

  /// Real played time of the current track.
  Duration get played => _played;

  /// Current track, when a track is active.
  SourceTrack? get current => _track;

  /// `true` when the track is long enough to be graded.
  bool get active {
    final duration = _duration;
    return _track != null &&
        duration != null &&
        duration >= minTrackDuration &&
        duration > Duration.zero;
  }

  /// Starts tracking [track] from zero.
  void startTrack(SourceTrack track, {Duration? duration}) {
    _track = track;
    _duration = duration ?? track.duration;
    _played = Duration.zero;
    _lastPosition = null;
  }

  /// Updates the known duration when the engine reports it.
  void updateDuration(Duration? duration) {
    if (duration != null && duration > Duration.zero) _duration = duration;
  }

  /// Clears the current track without grading it.
  void reset() {
    _track = null;
    _duration = null;
    _played = Duration.zero;
    _lastPosition = null;
  }

  /// Feeds one position tick. Only forward deltas while playing count.
  void onPosition(Duration position, {required bool playing}) {
    if (_track == null) return;
    if (!playing) {
      _lastPosition = null;
      return;
    }
    final last = _lastPosition;
    _lastPosition = position;
    if (last == null) return;
    final delta = position - last;
    if (delta <= Duration.zero) return;
    if (delta > maxPlaybackDelta) {
      // A jump: the user seeked or the stream restarted. Do not count it.
      return;
    }
    _played += delta;
  }

  /// Tells the tracker that a manual seek happened.
  ///
  /// The next tick becomes the new baseline, so the jumped distance is not
  /// counted as listened time.
  void onSeek() {
    _lastPosition = null;
  }

  /// `true` when the Skip-Spam Guard was active when [evaluate] ran.
  ///
  /// The 25% signal must be checked against this value: a real listen clears
  /// the quick-skip streak, but the guard still suppresses that first penalty.
  bool get lastGuardActive => _lastGuardActive;

  /// `true` when [skipSpamCount] quick skips happened inside [skipSpamWindow].
  bool inSkipSpamGuard() {
    final now = _now();
    _quickSkips.removeWhere((at) => now.difference(at) > skipSpamWindow);
    return _quickSkips.length >= skipSpamCount;
  }

  /// Grades the current track and returns its signal.
  ///
  /// Returns `null` for tracks shorter than [minTrackDuration] or without a
  /// known duration. [completed] is `true` for natural track end; a manual
  /// skip can still be a positive signal when enough of the track was heard.
  ListenSignal? evaluate({required bool completed}) {
    _lastGuardActive = inSkipSpamGuard();
    if (!active) {
      reset();
      return null;
    }
    final duration = _duration!;
    final ratio = _played.inMilliseconds / duration.inMilliseconds;
    final quickSkip = _played < quickSkipDuration || ratio < quickSkipRatio;
    final ListenSignal signal;
    if (quickSkip && !completed) {
      signal = ListenSignal.quickSkip;
    } else if (ratio >= completed75Ratio) {
      signal = ListenSignal.completed75;
    } else if (completed) {
      // A completed track is a full listen even if the counter lagged.
      signal = ListenSignal.completed75;
    } else if (ratio >= dislike25MinRatio && ratio < dislike25MaxRatio) {
      signal = ListenSignal.dislike25;
    } else if (ratio >= dislike25MaxRatio && ratio < completed75Ratio) {
      signal = ListenSignal.neutral;
    } else {
      // Below 15% but with 15+ seconds played: still a quick skip.
      signal = ListenSignal.quickSkip;
    }

    if (signal == ListenSignal.quickSkip) {
      final now = _now();
      _quickSkips.removeWhere((at) => now.difference(at) > skipSpamWindow);
      _quickSkips.add(now);
    } else {
      // A real listen breaks the quick-skip streak.
      _quickSkips.clear();
    }
    reset();
    return signal;
  }

  /// `true` when [signal] is a negative signal that the guard must suppress.
  bool suppresses(ListenSignal signal) =>
      signal == ListenSignal.dislike25 && inSkipSpamGuard();

  /// Clears the quick-skip history, for tests and filter restarts.
  void clearSkipHistory() => _quickSkips.clear();
}
