import 'dart:async';

import 'package:just_audio/just_audio.dart' as ja;
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/playlist_advance_tracker.dart';
import 'package:spacesound/core/audio/stream_request_headers.dart';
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
  final StreamController<void> _completedController =
      StreamController<void>.broadcast();
  final PlaylistAdvanceTracker _advanceTracker = PlaylistAdvanceTracker();
  StreamSubscription<int?>? _indexSubscription;
  StreamSubscription<ja.ProcessingState>? _stateSubscription;
  bool _completionPending = false;
  bool _initialized = false;
  int _operationId = 0;
  // ignore: deprecated_member_use
  ja.ConcatenatingAudioSource? _playlist;
  int _playlistIndex = 0;
  int? _nativeAdvancedIndex;
  int? _queuedNextIndex;
  Uri? _queuedNextUri;
  static const Duration _timeout = NetworkLimits.streamLoadTimeout;

  /// Browser headers with the Referer expected by SoundCloud and RusMp3.
  static Map<String, String> _httpHeadersFor(Uri uri) =>
      StreamRequestHeaders.forUri(uri);

  @override
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    // A native playlist switches to its next child on its own at the end of
    // an item. `just_audio` does not emit `completed` in that case, so detect
    // the index jump and turn it into a regular completion event. This is what
    // keeps metadata, lyrics and the Android notification in sync during
    // automatic track changes while the app is in the background.
    _indexSubscription = _player.currentIndexStream.listen((index) {
      if (index == null) return;
      if (_advanceTracker.observe(index)) {
        _playlistIndex = index;
        _nativeAdvancedIndex = index;
        // Pause the preloaded item until the controller commits its metadata
        // and MediaItem; the next load resumes it without a restart.
        if (_player.playing) unawaited(_player.pause());
        _emitCompleted();
      } else {
        _playlistIndex = index;
      }
    });
    _stateSubscription = _player.processingStateStream.listen((state) {
      if (state == ja.ProcessingState.completed) _emitCompleted();
    });
  }

  /// Emits one completion event per track, even when both the playlist index
  /// and the processing state report the end. The flag is cleared once the
  /// controller loads the next item.
  void _emitCompleted() {
    if (_completionPending) return;
    _completionPending = true;
    if (!_completedController.isClosed) _completedController.add(null);
  }

  @override
  Future<void> dispose() async {
    await _indexSubscription?.cancel();
    await _stateSubscription?.cancel();
    _indexSubscription = null;
    _stateSubscription = null;
    await _completedController.close();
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
    await loadPrepared(ref, uri, startAt: startAt);
  }

  @override
  Future<void> loadPrepared(TrackRef ref, Uri uri, {Duration? startAt}) async {
    await init();
    final op = ++_operationId;
    // The preloaded next track is already buffered in the playlist: switch
    // to it natively instead of re-opening the stream.
    final existing = _playlist;
    if (existing != null && _queuedNextUri == uri && startAt == null) {
      final target = _queuedNextIndex ?? (_playlistIndex + 1);
      if (target < existing.length) {
        final advancedNatively = _nativeAdvancedIndex == target;
        _queuedNextUri = null;
        _queuedNextIndex = null;
        _nativeAdvancedIndex = null;
        _playlistIndex = target;
        // A natural playlist advance already moved the native index; the
        // tracker must not report that programmatic seek as a second
        // completion.
        _advanceTracker.jumpTo(target);
        if (!advancedNatively) {
          await _player.seek(Duration.zero, index: target).timeout(_timeout);
          if (op != _operationId) throw const LoadCancelledException();
        }
        // After a native auto-advance the new track already started from its
        // own beginning: resume it in place instead of seeking to 0:00 and
        // causing a visible restart/stutter.
        _completionPending = false;
        return;
      }
    }
    // ignore: deprecated_member_use
    final playlist = ja.ConcatenatingAudioSource(
      useLazyPreparation: false,
      children: [ja.AudioSource.uri(uri, headers: _httpHeadersFor(uri))],
    );
    _playlist = playlist;
    _playlistIndex = 0;
    _nativeAdvancedIndex = null;
    _queuedNextIndex = null;
    _queuedNextUri = null;
    _advanceTracker.jumpTo(0);
    await _player
        .setAudioSource(playlist, initialPosition: startAt)
        .timeout(_timeout);
    if (op != _operationId) {
      throw const LoadCancelledException();
    }
    _completionPending = false;
  }

  @override
  void preloadNext(Uri? uri) {
    if (uri == null) {
      _queuedNextUri = null;
      _queuedNextIndex = null;
      _nativeAdvancedIndex = null;
      return;
    }
    final playlist = _playlist;
    if (playlist == null) {
      _queuedNextUri = uri;
      _queuedNextIndex = null;
      return;
    }
    unawaited(() async {
      try {
        if (_queuedNextUri == uri) return;
        // A newer playlist replaced this one while the queue mutation was in
        // flight: drop the stale preload instead of touching the old player.
        if (!identical(_playlist, playlist)) return;
        while (playlist.length > _playlistIndex + 1) {
          await playlist.removeAt(playlist.length - 1);
          if (!identical(_playlist, playlist)) return;
        }
        await playlist.add(
          ja.AudioSource.uri(uri, headers: _httpHeadersFor(uri)),
        );
        if (!identical(_playlist, playlist)) return;
        _queuedNextUri = uri;
        _queuedNextIndex = playlist.length - 1;
      } catch (_) {
        // Native preload is best effort; normal load still works.
      }
    }());
  }

  @override
  Future<void> play() async {
    // A new play request starts a fresh pass; a previous completion must not
    // swallow the end of this track even if it was never followed by a load
    // (for example the sleep timer paused right at the end of a track).
    _completionPending = false;
    try {
      // just_audio's play() future resolves only when playback ends or pauses.
      // Never await it here: the caller must continue right after the start
      // request (metadata, watchdog, background auto-advance).
      unawaited(_player.play().catchError((Object _) {}));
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
    // Keep the preloaded next item: the controller calls stop() right before
    // loadPrepared() for the same URI. Pausing keeps the native playlist
    // (and its buffered preloaded child) alive, so the transition only seeks
    // to the next index and resumes. Without a preload there is nothing to
    // keep and the decoders are released as before.
    try {
      if (_queuedNextUri != null) {
        await _player.pause().timeout(_timeout);
      } else {
        await _player.stop().timeout(_timeout);
      }
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> seek(Duration position) {
    _completionPending = false;
    return _player.seek(position);
  }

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
  Stream<void> get completedStream => _completedController.stream;

  ProcessingState _mapState(ja.ProcessingState state) => switch (state) {
    ja.ProcessingState.idle => ProcessingState.idle,
    ja.ProcessingState.loading => ProcessingState.loading,
    ja.ProcessingState.buffering => ProcessingState.buffering,
    ja.ProcessingState.ready => ProcessingState.ready,
    ja.ProcessingState.completed => ProcessingState.completed,
  };
}
