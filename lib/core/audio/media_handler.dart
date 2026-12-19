import 'package:audio_service/audio_service.dart';

/// Custom notification action names handled by [MediaHandler].
const String mediaActionLike = 'spacesound.like';
const String mediaActionDislike = 'spacesound.dislike';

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
    this.onLike,
    this.onDislike,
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

  /// Toggles the like of the current track.
  final Future<void> Function()? onLike;

  /// Toggles the dislike of the current track.
  final Future<void> Function()? onDislike;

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

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    switch (name) {
      case mediaActionLike:
        await onLike?.call();
        return null;
      case mediaActionDislike:
        await onDislike?.call();
        return null;
      default:
        return super.customAction(name, extras);
    }
  }
}
