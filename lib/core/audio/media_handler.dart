import 'package:audio_service/audio_service.dart';

/// Bridges system media controls (notification, lock screen) to the app's
/// playback controller.
class MediaHandler extends BaseAudioHandler {
  /// Creates the handler with callbacks into the app.
  MediaHandler({
    required this.onPlay,
    required this.onPause,
    required this.onNext,
    required this.onPrevious,
    required this.onSeek,
  });

  /// Starts or resumes playback.
  final Future<void> Function() onPlay;

  /// Pauses playback.
  final Future<void> Function() onPause;

  /// Skips to the next track.
  final Future<void> Function() onNext;

  /// Skips to the previous track.
  final Future<void> Function() onPrevious;

  /// Seeks to [position].
  final Future<void> Function(Duration position) onSeek;

  @override
  Future<void> play() => onPlay();

  @override
  Future<void> pause() => onPause();

  @override
  Future<void> seek(Duration position) => onSeek(position);

  @override
  Future<void> skipToNext() => onNext();

  @override
  Future<void> skipToPrevious() => onPrevious();
}
