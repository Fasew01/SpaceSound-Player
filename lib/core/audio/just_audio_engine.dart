import 'package:just_audio/just_audio.dart' as ja;
import 'package:spacesound/core/audio/audio_engine.dart';

/// Turns a track reference into a playable stream URL.
typedef StreamUriResolver = Future<Uri> Function(TrackRef ref);

/// [AudioEngine] on top of `just_audio`.
///
/// Android and iOS use the native player; Windows uses the WinRT backend from
/// `just_audio_windows` (gate Г2: `media_kit` cannot open HLS).
final class JustAudioEngine implements AudioEngine {
  /// Creates the engine. [resolveStream] must return a fresh stream URL.
    JustAudioEngine({required this.resolveStream});

  /// Turns a track reference into a fresh stream URL.
  final StreamUriResolver resolveStream;
  final ja.AudioPlayer _player = ja.AudioPlayer();
  bool _initialized = false;

  @override
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
  }

  @override
  Future<void> dispose() async {
    await _player.dispose();
    _initialized = false;
  }

  @override
  Future<void> load(TrackRef ref, {Duration? startAt}) async {
    await init();
    final uri = await resolveStream(ref);
    await _player.setUrl(uri.toString(), initialPosition: startAt);
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) =>
      _player.setVolume(volume.clamp(0, 1).toDouble());

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  @override
  Stream<Duration> get positionStream => _player.positionStream;

  @override
  Stream<Duration?> get durationStream => _player.durationStream;

  @override
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;

  @override
  Stream<bool> get playingStream => _player.playingStream;

  @override
  Stream<ProcessingState> get processingStateStream =>
      _player.processingStateStream.map(_mapState);

  @override
  Stream<Object> get errorStream => _player.errorStream;

  @override
  Stream<void> get completedStream => _player.processingStateStream
      .where((state) => state == ja.ProcessingState.completed)
      .map((_) {});

  ProcessingState _mapState(ja.ProcessingState state) => switch (state) {
    ja.ProcessingState.idle => ProcessingState.idle,
    ja.ProcessingState.loading => ProcessingState.loading,
    ja.ProcessingState.buffering => ProcessingState.buffering,
    ja.ProcessingState.ready => ProcessingState.ready,
    ja.ProcessingState.completed => ProcessingState.completed,
  };
}
