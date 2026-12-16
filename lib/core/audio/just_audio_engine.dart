import 'package:just_audio/just_audio.dart' as ja;
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';

/// Turns a track reference into a playable stream URL.
typedef StreamUriResolver = Future<Uri> Function(TrackRef ref);

/// [AudioEngine] on top of `just_audio`.
///
/// Android and iOS use the native player. Windows uses
/// [MediaKitAudioEngine] instead, so this engine never runs on Windows.

final class JustAudioEngine implements AudioEngine {
  /// Creates the engine. [resolveStream] must return a fresh stream URL.
  JustAudioEngine({required this.resolveStream});

  /// Turns a track reference into a fresh stream URL.
  final StreamUriResolver resolveStream;
  final ja.AudioPlayer _player = ja.AudioPlayer();
  bool _initialized = false;
  int _operationId = 0;
  static const Duration _timeout = NetworkLimits.streamLoadTimeout;

  /// Browser headers. The SoundCloud referer is sent only to SoundCloud.
  static Map<String, String> _httpHeadersFor(Uri uri) {
    final host = uri.host.toLowerCase();
    final soundCloud = host.contains('soundcloud') || host.contains('sndcdn');
    return {
      'User-Agent': NetworkLimits.browserUserAgent,
      'Accept': '*/*',
      if (soundCloud) 'Referer': 'https://soundcloud.com/',
    };
  }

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
    final op = ++_operationId;
    final uri = await resolveStream(ref);
    if (op != _operationId) {
      throw const LoadCancelledException();
    }
    await _player
        .setAudioSource(
          ja.AudioSource.uri(uri, headers: _httpHeadersFor(uri)),
          initialPosition: startAt,
        )
        .timeout(_timeout);
    if (op != _operationId) {
      throw const LoadCancelledException();
    }
  }

  @override
  Future<void> play() async {
    try {
      await _player.play().timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> pause() async {
    try {
      await _player.pause().timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _player.stop().timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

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
