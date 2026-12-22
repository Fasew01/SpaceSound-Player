/// Detects when a native playlist advances to the next item on its own.
///
/// `just_audio` plays a `ConcatenatingAudioSource` to the end of the current
/// item and then silently switches to the next child. In that case the player
/// never reports the `completed` processing state: metadata, lyrics and the
/// notification would otherwise stay on the previous track while the next one
/// is already audible.
///
/// The tracker compares the native playlist index with the index the app
/// expects. A forward jump that was not requested through [jumpTo] means the
/// current item has finished and the app must commit the next track.
final class PlaylistAdvanceTracker {
  /// Creates a tracker positioned at [index].
  PlaylistAdvanceTracker([int index = 0]) : _index = index;

  int _index;

  /// Index the app believes is current.
  int get currentIndex => _index;

  /// Records a programmatic index change (load, seek, new playlist).
  ///
  /// It never counts as a completed track.
  void jumpTo(int index) {
    _index = index;
  }

  /// Feeds one native `currentIndex` value.
  ///
  /// Returns `true` only for a forward move that the app did not request.
  /// Backward moves (a user seek or a new playlist) update the position
  /// silently.
  bool observe(int? index) {
    if (index == null) return false;
    if (index == _index) return false;
    final advanced = index > _index;
    _index = index;
    return advanced;
  }
}
