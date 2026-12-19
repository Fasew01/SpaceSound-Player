/// Reference to a track in a source. Only identifiers are stored: stream URLs
/// live for minutes and are resolved right before playback (section 4.6).
final class TrackRef {
  /// Creates a track reference from a source name and its own track id.
  ///
  /// [title], [artist] and [duration] are optional metadata. They let the
  /// resolver find the same track in another source (SoundCloud cross-match)
  /// when the original source cannot provide a stream.
  const TrackRef({
    required this.source,
    required this.sourceId,
    this.title,
    this.artist,
    this.duration,
  });

  /// Source name, for example `youtube` or `soundcloud`.
  final String source;

  /// Track id inside that source.
  final String sourceId;

  /// Track title, when known.
  final String? title;

  /// Track artist, when known.
  final String? artist;

  /// Track length, when known.
  final Duration? duration;

  @override
  String toString() => '$source:$sourceId';
}

/// Thrown when a newer load supersedes the current one.
class LoadCancelledException implements Exception {
  /// Creates the exception.
  const LoadCancelledException();
}

/// Player state, independent of the audio package.
enum ProcessingState { idle, loading, buffering, ready, completed }

/// The audio "socket": the rest of the app knows nothing about the player
/// package behind it (section 3.2).
abstract interface class AudioEngine {
  /// Prepares the player. Call once before the first [load].
  Future<void> init();

  /// Releases native resources.
  Future<void> dispose();

  /// Loads a track and optionally starts at [startAt].
  Future<void> load(TrackRef ref, {Duration? startAt});

  /// Loads an already resolved stream URL for [ref].
  Future<void> loadPrepared(TrackRef ref, Uri uri, {Duration? startAt});

  /// Warms the next stream URL through the native player pipeline.
  ///
  /// The native engine buffers it (playlist / concatenating source), so the
  /// transition to the next track starts without a network wait. Pass `null`
  /// to drop an outdated preload.
  void preloadNext(Uri? uri);

  /// Starts or resumes playback.
  Future<void> play();

  /// Pauses playback.
  Future<void> pause();

  /// Stops playback and clears the current source.
  Future<void> stop();

  /// Jumps to [position].
  Future<void> seek(Duration position);

  /// Sets the player volume, from 0.0 to 1.0.
  Future<void> setVolume(double volume);

  /// Sets the playback speed, 1.0 is normal.
  Future<void> setSpeed(double speed);

  /// Current playback position.
  Stream<Duration> get positionStream;

  /// Track duration, `null` until the player knows it.
  Stream<Duration?> get durationStream;

  /// How far the player has buffered.
  Stream<Duration> get bufferedPositionStream;

  /// `true` while sound is playing.
  Stream<bool> get playingStream;

  /// Current player state.
  Stream<ProcessingState> get processingStateStream;

  /// Playback errors, already usable for the UI.
  Stream<Object> get errorStream;

  /// Emits once each time a track reaches its end.
  Stream<void> get completedStream;
}
