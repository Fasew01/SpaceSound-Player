import 'dart:async';

import 'package:media_kit/media_kit.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/just_audio_engine.dart'
    show StreamUriResolver;
import 'package:spacesound/core/audio/stream_request_headers.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/proxy_config.dart';

/// [AudioEngine] on top of `media_kit` (libmpv).
///
/// Windows uses this engine so the WinRT `just_audio_windows` plugin never
/// runs there. Every native call is guarded by an operation id and a timeout,
/// so a slow or broken stream cannot hang the UI thread.
final class MediaKitAudioEngine implements AudioEngine {
  /// Creates the engine. [resolveStream] must return a fresh stream URL.
  MediaKitAudioEngine({required this.resolveStream, this.proxy, this.log});

  /// Turns a track reference into a fresh stream URL.
  final StreamUriResolver resolveStream;

  /// Optional user proxy. libmpv opens its own connections, so the proxy is
  /// passed to it as the `http-proxy` property.
  final ProxyConfig? proxy;

  /// Optional log sink for stream diagnostics.
  final void Function(String message)? log;

  static Player? _sharedPlayer;
  Player? _player;
  bool _initialized = false;
  int _operationId = 0;
  bool _loading = false;
  bool _hasMedia = false;
  bool _buffering = false;
  bool _completed = false;
  Uri? _currentUri;
  Uri? _queuedNextUri;
  ProcessingState _lastState = ProcessingState.idle;

  static const Duration _timeout = NetworkLimits.streamLoadTimeout;

  /// Browser headers with the Referer expected by SoundCloud and RusMp3.
  /// Local file URLs never send a network Referer.
  static Map<String, String> _httpHeadersFor(Uri uri) {
    if (uri.scheme == 'file') {
      return {
        'User-Agent': NetworkLimits.browserUserAgent,
        'Accept': '*/*',
        'Referer': 'https://soundcloud.com/',
      };
    }
    return StreamRequestHeaders.forUri(uri);
  }

  final StreamController<ProcessingState> _stateController =
      StreamController<ProcessingState>.broadcast();
  final StreamController<void> _completedController =
      StreamController<void>.broadcast();
  final StreamController<Object> _errorController =
      StreamController<Object>.broadcast();
  final List<StreamSubscription<Object?>> _subscriptions =
      <StreamSubscription<Object?>>[];

  @override
  Future<void> init() async {
    if (_initialized) return;
    final player = _sharedPlayer ?? Player();
    _sharedPlayer = player;
    _player = player;
    // Keep the libmpv demuxer cache small so streamed audio cannot fill RAM.
    final native = player.platform;
    if (native is NativePlayer) {
      // The audio engine must never allocate a video texture or touch the
      // window's graphics context: re-opening a track would otherwise flash
      // the whole window. Force libmpv into audio-only mode.
      try {
        await native.setProperty('vo', 'null');
      } catch (_) {
        // Older libmpv builds may reject the property; ignore.
      }
      try {
        await native.setProperty('vid', 'no');
      } catch (_) {
        // Older libmpv builds may reject the property; ignore.
      }
      await native.setProperty('demuxer-max-bytes', '16777216');
      await native.setProperty('demuxer-max-back-bytes', '16777216');
      final configured = proxy;
      if (configured != null && configured.isEnabled) {
        final scheme = configured.kind == ProxyKind.socks5 ? 'socks5' : 'http';
        try {
          await native.setProperty(
            'http-proxy',
            '$scheme://${configured.host}:${configured.port}',
          );
        } catch (_) {
          // A proxy that libmpv rejects must not block playback.
        }
      }
    }
    _subscriptions.addAll(<StreamSubscription<Object?>>[
      player.stream.buffering.listen((buffering) {
        _buffering = buffering;
        _emitState();
      }),
      player.stream.playing.listen((_) => _emitState()),
      player.stream.completed.listen((completed) {
        final wasCompleted = _completed;
        _completed = completed;
        _emitState();
        // Emit one completion per track: repeated completed=true events must
        // not reload or restart the next track.
        if (completed && !wasCompleted) _completedController.add(null);
      }),
      player.stream.error.listen(_errorController.add),
    ]);
    _initialized = true;
    _emitState();
  }

  @override
  Future<void> dispose() async {
    ++_operationId;
    final player = _player;
    _player = null;
    _initialized = false;
    _hasMedia = false;
    _loading = false;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    if (player != null) {
      try {
        await player.dispose().timeout(_timeout);
      } catch (_) {
        // A native shutdown failure must never crash the app.
      }
      if (_sharedPlayer == player) _sharedPlayer = null;
    }
    await _stateController.close();
    await _completedController.close();
    await _errorController.close();
  }

  @override
  Future<void> load(TrackRef ref, {Duration? startAt}) async {
    await init();
    final op = ++_operationId;
    _loading = true;
    _hasMedia = false;
    _completed = false;
    _emitState();

    final resolveWatch = Stopwatch()..start();
    final uri = await resolveStream(ref);
    if (op != _operationId) throw const LoadCancelledException();
    log?.call(
      'media_kit resolved ${ref.source}:${ref.sourceId} '
      'resolveMs=${resolveWatch.elapsedMilliseconds} '
      'source=${uri.host.isEmpty ? uri.scheme : uri.host} '
      '-> ${uri.scheme}://${uri.host}${uri.path}',
    );
    await loadPrepared(ref, uri, startAt: startAt);
  }

  @override
  Future<void> loadPrepared(TrackRef ref, Uri uri, {Duration? startAt}) async {
    await init();
    final op = ++_operationId;
    _loading = true;
    _hasMedia = false;
    _completed = false;
    _emitState();
    final player = _player;
    if (player == null) throw const LoadCancelledException();
    try {
      // The preloaded next entry sits right after the current one in the
      // native libmpv playlist: switch to it without re-opening.
      if (_queuedNextUri == uri && startAt == null && _hasMedia) {
        _queuedNextUri = null;
        _currentUri = uri;
        // The native playlist may already have advanced to this entry when
        // the previous track ended: do not call next() again, which would
        // skip the track and restart playback from zero.
        final playlist = player.state.playlist;
        final nativeUri =
            playlist.index >= 0 && playlist.index < playlist.medias.length
            ? playlist.medias[playlist.index].uri
            : null;
        if (nativeUri != uri.toString()) {
          await player.next().timeout(_timeout);
        }
        if (op != _operationId) throw const LoadCancelledException();
        _loading = false;
        _hasMedia = true;
        _emitState();
        return;
      }
      final openWatch = Stopwatch()..start();
      log?.call('media_kit open ${uri.host}${uri.path}');
      // Build a native playlist so libmpv prefetches the next entry.
      final media = Media(uri.toString(), httpHeaders: _httpHeadersFor(uri));
      _currentUri = uri;
      _queuedNextUri = null;
      await player
          .open(Playlist([media], index: 0), play: false)
          .timeout(_timeout);
      log?.call(
        'media_kit opened ${ref.source}:${ref.sourceId} in '
        '${openWatch.elapsedMilliseconds} ms',
      );
      if (op != _operationId) throw const LoadCancelledException();
      if (startAt != null && startAt > Duration.zero) {
        await player.seek(startAt).timeout(_timeout);
      }
    } catch (_) {
      if (op != _operationId) throw const LoadCancelledException();
      _loading = false;
      _emitState();
      rethrow;
    }
    if (op != _operationId) throw const LoadCancelledException();
    _loading = false;
    _hasMedia = true;
    _emitState();
  }

  @override
  void preloadNext(Uri? uri) {
    final player = _player;
    if (uri == null) {
      _queuedNextUri = null;
      return;
    }
    if (player == null || _currentUri == null) {
      _queuedNextUri = uri;
      return;
    }
    if (_queuedNextUri == uri) return;
    unawaited(() async {
      try {
        await player
            .add(Media(uri.toString(), httpHeaders: _httpHeadersFor(uri)))
            .timeout(_timeout);
        _queuedNextUri = uri;
      } catch (_) {
        // Native preload is best effort; normal load still works.
      }
    }());
  }

  @override
  Future<void> play() async {
    try {
      await _player?.play().timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> pause() async {
    try {
      await _player?.pause().timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> stop() async {
    ++_operationId;
    _loading = false;
    _hasMedia = false;
    _completed = false;
    _queuedNextUri = null;
    _emitState();
    try {
      await _player?.stop().timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> seek(Duration position) async {
    try {
      await _player?.seek(position).timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    try {
      await _player
          ?.setVolume(volume.clamp(0, 1).toDouble() * 100)
          .timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    try {
      await _player?.setRate(speed).timeout(_timeout);
    } catch (_) {
      // Ignore native failures so the UI stays responsive.
    }
  }

  @override
  Stream<Duration> get positionStream =>
      _player?.stream.position ?? const Stream<Duration>.empty();

  @override
  Stream<Duration?> get durationStream =>
      _player?.stream.duration.map(
        (duration) => duration > Duration.zero ? duration : null,
      ) ??
      const Stream<Duration?>.empty();

  @override
  Stream<Duration> get bufferedPositionStream =>
      _player?.stream.buffer ?? const Stream<Duration>.empty();

  @override
  Stream<bool> get playingStream =>
      _player?.stream.playing ?? const Stream<bool>.empty();

  @override
  Stream<ProcessingState> get processingStateStream => _stateController.stream;

  @override
  Stream<Object> get errorStream => _errorController.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  void _emitState() {
    final ProcessingState next;
    if (_completed) {
      next = ProcessingState.completed;
    } else if (_loading) {
      next = ProcessingState.loading;
    } else if (!_hasMedia) {
      next = ProcessingState.idle;
    } else if (_buffering) {
      next = ProcessingState.buffering;
    } else {
      next = ProcessingState.ready;
    }
    if (next == _lastState || _stateController.isClosed) return;
    _lastState = next;
    _stateController.add(next);
  }
}
