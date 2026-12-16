import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';

/// Repeat modes for the player.
enum RepeatMode { off, all, one }

/// Sleep timer options.
enum SleepTimer { off, m15, m30, m45, m60, endOfTrack }

/// Everything the player UI needs to draw itself.
final class PlaybackSnapshot {
  /// Creates a snapshot.
  const PlaybackSnapshot({
    this.queue = const <SourceTrack>[],
    this.index = 0,
    this.playing = false,
    this.position = Duration.zero,
    this.duration,
    this.processing = ProcessingState.idle,
    this.liked = false,
    this.error,
    this.repeat = RepeatMode.off,
    this.shuffle = false,
    this.sleepTimer = SleepTimer.off,
    this.wave = false,
    this.volume = 1.0,
    this.seekSerial = 0,
  });

  /// Tracks in play order.
  final List<SourceTrack> queue;

  /// Index of the current track.
  final int index;

  /// `true` while sound is playing.
  final bool playing;

  /// Current position.
  final Duration position;

  /// Length of the current track.
  final Duration? duration;

  /// Engine state.
  final ProcessingState processing;

  /// `true` when the current track is liked.
  final bool liked;

  /// Text of the last playback error, if any.
  final String? error;

  /// Repeat mode.
  final RepeatMode repeat;

  /// Shuffle enabled.
  final bool shuffle;

  /// Sleep timer.
  final SleepTimer sleepTimer;

  /// `true` when the queue comes from the My Space wave.
  final bool wave;

  /// Player volume from 0.0 to 1.0.
  final double volume;

  /// Increments on every manual seek, so lyrics can reset their scroll state.
  final int seekSerial;

  /// Current track, if any.
  SourceTrack? get current =>
      queue.isEmpty || index >= queue.length ? null : queue[index];

  /// Progress from 0 to 1.
  double get progress {
    final total = duration;
    if (total == null || total.inMilliseconds == 0) return 0;
    return (position.inMilliseconds / total.inMilliseconds).clamp(0, 1);
  }

  /// Copy with changed fields.
  PlaybackSnapshot copyWith({
    List<SourceTrack>? queue,
    int? index,
    bool? playing,
    Duration? position,
    Duration? duration,
    ProcessingState? processing,
    bool? liked,
    String? error,
    bool clearError = false,
    RepeatMode? repeat,
    bool? shuffle,
    SleepTimer? sleepTimer,
    bool? wave,
    double? volume,
    int? seekSerial,
  }) {
    return PlaybackSnapshot(
      queue: queue ?? this.queue,
      index: index ?? this.index,
      playing: playing ?? this.playing,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      processing: processing ?? this.processing,
      liked: liked ?? this.liked,
      error: clearError ? null : (error ?? this.error),
      repeat: repeat ?? this.repeat,
      shuffle: shuffle ?? this.shuffle,
      sleepTimer: sleepTimer ?? this.sleepTimer,
      wave: wave ?? this.wave,
      volume: volume ?? this.volume,
      seekSerial: seekSerial ?? this.seekSerial,
    );
  }
}

/// Player state: queue, transport controls, history and queue persistence.
final class PlaybackController extends Notifier<PlaybackSnapshot> {
  /// Number of wave tracks kept ready ahead of the current one.
  static const int _waveAhead = 5;

  AudioEngine? _engine;
  double _volume = 1.0;
  double _previousVolume = 1.0;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _sleepTimer;
  Timer? _errorTimer;
  Stopwatch? _trackWatch;
  bool _playingLogged = false;

  @override
  PlaybackSnapshot build() {
    ref.onDispose(() {
      _sleepTimer?.cancel();
      _errorTimer?.cancel();
      for (final subscription in _subscriptions) {
        unawaited(subscription.cancel());
      }
      unawaited(_engine?.dispose());
    });
    return const PlaybackSnapshot();
  }

  /// Plays [tracks] starting at [index].
  Future<void> playAll(
    List<SourceTrack> tracks, {
    int index = 0,
    bool wave = false,
  }) async {
    if (tracks.isEmpty) return;
    // The wave is a sliding window: keep the current track and a few ahead.
    final initial = wave && tracks.length > _waveAhead + 1
        ? tracks.take(_waveAhead + 1).toList(growable: false)
        : tracks;
    state = state.copyWith(
      queue: List<SourceTrack>.unmodifiable(initial),
      index: index.clamp(0, initial.length - 1),
      position: Duration.zero,
      duration: tracks[index].duration,
      playing: false,
      wave: wave,
      clearError: true,
    );
    await _loadCurrent();
  }

  /// Starts or resumes the current track.
  Future<void> togglePlay() async {
    final track = state.current;
    if (track == null) return;
    final engine = _engine ?? await _ensureEngine();
    // Flip the flag first: the button and the UI never lag behind the engine.
    final resume = !state.playing;
    state = state.copyWith(playing: resume);
    _syncPlaybackState(playing: resume);
    if (resume) {
      await engine.play();
    } else {
      await engine.pause();
    }
  }

  /// Goes to the next track.
  Future<void> next() async {
    if (state.queue.isEmpty) return;
    await _nextTrack();
    if (state.wave) await _ensureWaveQueue();
  }

  Future<void> _nextTrack() async {
    if (state.shuffle && state.queue.length > 1) {
      var nextIndex = state.index;
      while (nextIndex == state.index) {
        nextIndex = math.Random().nextInt(state.queue.length);
      }
      state = state.copyWith(index: nextIndex, position: Duration.zero);
      await _loadCurrent();
      return;
    }
    if (state.index + 1 >= state.queue.length) {
      if (state.repeat == RepeatMode.all) {
        state = state.copyWith(index: 0, position: Duration.zero);
        await _loadCurrent();
        return;
      }
      if (state.wave && state.index + 1 < state.queue.length) {
        state = state.copyWith(index: state.index + 1, position: Duration.zero);
        await _loadCurrent();
        return;
      }
      await _engine?.stop();
      state = state.copyWith(playing: false, position: Duration.zero);
      return;
    }
    state = state.copyWith(index: state.index + 1, position: Duration.zero);
    await _loadCurrent();
  }

  /// Appends unique tracks to the current queue without interrupting playback.
  void appendToQueue(List<SourceTrack> tracks) {
    final keys = state.queue.map(trackKey).toSet();
    final toAdd = <SourceTrack>[];
    for (final track in tracks) {
      if (keys.add(trackKey(track))) toAdd.add(track);
    }
    if (toAdd.isNotEmpty) {
      state = state.copyWith(queue: [...state.queue, ...toAdd]);
    }
  }

  /// Keeps exactly [_waveAhead] tracks ahead of the current one.
  Future<void> _ensureWaveQueue() async {
    if (!state.wave) return;
    final remaining = state.queue.length - state.index - 1;
    if (remaining >= _waveAhead) return;
    try {
      final fresh = await ref
          .read(mySpaceProvider.notifier)
          .upcoming(count: _waveAhead - remaining);
      appendToQueue(fresh);
    } catch (_) {
      // A network error must not break playback.
    }
  }

  /// Replaces every track after the current one with [tracks].
  ///
  /// The current track and the played history never change.
  void replaceUpcoming(List<SourceTrack> tracks) {
    if (!state.wave) return;
    final queue = state.queue.take(state.index + 1).toList();
    final keys = queue.map(trackKey).toSet();
    for (final track in tracks) {
      if (keys.add(trackKey(track))) queue.add(track);
    }
    state = state.copyWith(queue: List<SourceTrack>.unmodifiable(queue));
    unawaited(ref.read(queueRepositoryProvider).save(state.queue));
  }

  /// Drops every track after the current one.
  ///
  /// In a My Space wave the controller refills the upcoming list at once, so
  /// the user does not have to skip a track to get new music.
  Future<void> clearUpcoming() async {
    if (state.queue.isEmpty) return;
    final queue = state.queue.take(state.index + 1).toList(growable: false);
    state = state.copyWith(queue: List<SourceTrack>.unmodifiable(queue));
    await ref.read(queueRepositoryProvider).save(state.queue);
  }

  /// Goes to the previous track.
  Future<void> previous() async {
    if (state.queue.isEmpty || state.index == 0) return;
    state = state.copyWith(index: state.index - 1, position: Duration.zero);
    await _loadCurrent();
  }

  /// Clears the My Space wave and stops the sound.
  ///
  /// Used when the user changes a filter: the old queue must not keep playing
  /// while the new selection loads.
  Future<void> clearWaveQueue() async {
    if (!state.wave) return;
    try {
      await _engine?.stop();
    } catch (_) {
      // The engine may not be ready yet.
    }
    state = state.copyWith(
      queue: const <SourceTrack>[],
      index: 0,
      playing: false,
      position: Duration.zero,
      processing: ProcessingState.idle,
      wave: true,
      clearError: true,
    );
  }

  /// Stops playback.
  Future<void> pause() async {
    // Flip the flag first: the button and the UI never lag behind the engine.
    state = state.copyWith(playing: false);
    _syncPlaybackState(playing: false);
    final engine = _engine;
    if (engine != null) await engine.pause();
  }

  /// Seeks to [position].
  ///
  /// The new position is published at once, before the engine call, so the
  /// progress bar and the lyrics line react without waiting for the engine.
  Future<void> seek(Duration position) async {
    final total = state.duration;
    var target = position < Duration.zero ? Duration.zero : position;
    if (total != null && total > Duration.zero && target > total) {
      target = total;
    }
    state = state.copyWith(position: target, seekSerial: state.seekSerial + 1);
    _syncPlaybackState(position: target);
    await _engine?.seek(target);
    // A slow engine must not overwrite the chosen position with stale ticks.
    state = state.copyWith(position: target);
    _syncPlaybackState(position: target);
  }

  /// Sets the volume, from 0.0 to 1.0.
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    _previousVolume = _volume;
    state = state.copyWith(volume: _volume);
    await _engine?.setVolume(_volume);
  }

  /// Toggles mute: zeroes the volume and restores it later.
  Future<void> toggleMute() async {
    if (_volume > 0) {
      _volume = 0.0;
    } else {
      _volume = _previousVolume;
    }
    state = state.copyWith(volume: _volume);
    await _engine?.setVolume(_volume);
  }

  /// Adds [track] to the end of the queue, or starts it when the queue is empty.
  Future<void> enqueue(SourceTrack track) async {
    if (state.queue.isEmpty) {
      await playAll([track]);
      return;
    }
    state = state.copyWith(queue: [...state.queue, track]);
    await ref.read(queueRepositoryProvider).save(state.queue);
  }

  /// Adds or removes the current track from likes.
  Future<void> toggleLike() async {
    final track = state.current;
    if (track == null) return;
    final liked = await ref.read(likesRepositoryProvider).toggle(track);
    state = state.copyWith(liked: liked);
    ref.invalidate(likesProvider);
    ref.invalidate(likesWithArtworkProvider);
    // A fresh like reshapes the wave at once; the current track keeps playing.
    if (liked && state.wave) {
      unawaited(ref.read(mySpaceProvider.notifier).refreshUpcoming());
    }
  }

  /// Sets the repeat mode.
  void setRepeat(RepeatMode mode) {
    state = state.copyWith(repeat: mode);
  }

  /// Toggles shuffle.
  void toggleShuffle() {
    state = state.copyWith(shuffle: !state.shuffle);
  }

  /// Sets the sleep timer.
  void setSleepTimer(SleepTimer value) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (value == SleepTimer.off) {
      state = state.copyWith(sleepTimer: value);
      return;
    }
    if (value == SleepTimer.endOfTrack) {
      state = state.copyWith(sleepTimer: value);
      return;
    }
    final minutes = switch (value) {
      SleepTimer.m15 => 15,
      SleepTimer.m30 => 30,
      SleepTimer.m45 => 45,
      SleepTimer.m60 => 60,
      _ => 0,
    };
    state = state.copyWith(sleepTimer: value);
    _sleepTimer = Timer(Duration(minutes: minutes), () async {
      await _engine?.pause();
      state = state.copyWith(playing: false, sleepTimer: SleepTimer.off);
    });
  }

  /// Releases the audio engine and stops playback. Used on app exit.
  Future<void> shutdown() async {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    final engine = _engine;
    if (engine != null) {
      try {
        await engine.stop();
      } catch (_) {}
      try {
        await engine.dispose();
      } catch (_) {}
      _engine = null;
    }
    state = const PlaybackSnapshot();
  }

  /// Plays the track at [index] in the current queue.
  Future<void> playAt(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    state = state.copyWith(index: index, position: Duration.zero);
    await _loadCurrent();
  }

  /// Removes the track at [index] from the queue.
  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    final queue = [...state.queue]..removeAt(index);
    if (queue.isEmpty) {
      await _engine?.stop();
      state = const PlaybackSnapshot();
      await ref.read(queueRepositoryProvider).save(const <SourceTrack>[]);
      return;
    }
    var newIndex = state.index;
    if (index < state.index) newIndex -= 1;
    if (index == state.index) {
      newIndex = newIndex.clamp(0, queue.length - 1);
      state = state.copyWith(
        queue: queue,
        index: newIndex,
        position: Duration.zero,
      );
      await _loadCurrent();
    } else {
      state = state.copyWith(
        queue: queue,
        index: newIndex.clamp(0, queue.length - 1),
      );
    }
    await ref.read(queueRepositoryProvider).save(state.queue);
  }

  void _log(String message) {
    try {
      ref.read(loggerProvider).info(message);
    } catch (_) {
      // Logger is unavailable in isolated controller tests.
    }
  }

  /// Resolves the next queue track in the background while this one plays.
  void _prefetchNext() {
    final queue = state.queue;
    final nextIndex = state.index + 1;
    if (nextIndex >= queue.length) return;
    final next = queue[nextIndex];
    _log(
      'prefetch next: ${next.source}:${next.id} after '
      '${state.current?.source}:${state.current?.id}',
    );
    unawaited(
      ref.read(streamPrefetcherProvider)(next.ref).catchError((Object _) {}),
    );
  }

  Future<void> _loadCurrent() async {
    final track = state.current;
    if (track == null) return;
    // A new track resets stale data: position, like flag and error.
    _cancelErrorTimer();
    _trackWatch = Stopwatch()..start();
    _playingLogged = false;
    _log('track select: ${track.source}:${track.id} "${track.title}"');
    state = state.copyWith(
      processing: ProcessingState.loading,
      duration: track.duration,
      playing: false,
      position: Duration.zero,
      liked: false,
      clearError: true,
    );
    final engine = await _ensureEngine();
    await engine.stop();
    try {
      await engine.load(track.ref).timeout(NetworkLimits.streamLoadTimeout);
      _log(
        'track start: ${track.source}:${track.id} load done in '
        '${_trackWatch?.elapsedMilliseconds ?? 0} ms',
      );
      await engine.play();
      _log(
        'track start: ${track.source}:${track.id} play requested in '
        '${_trackWatch?.elapsedMilliseconds ?? 0} ms',
      );
      state = state.copyWith(playing: true);
      _syncPlaybackState(playing: true);
      _prefetchNext();
    } catch (error) {
      if (error is LoadCancelledException) {
        return;
      }
      _showError('$error');
      final queue = [...state.queue];
      if (queue.length > 1) {
        queue.removeAt(state.index.clamp(0, queue.length - 1));
        if (queue.isEmpty) {
          state = const PlaybackSnapshot();
          return;
        }
        state = state.copyWith(
          queue: queue,
          index: state.index.clamp(0, queue.length - 1),
          position: Duration.zero,
        );
        await _loadCurrent();
      }
      return;
    }
    try {
      final handler = ref.read(mediaHandlerProvider);
      handler?.mediaItem.add(
        MediaItem(
          id: track.ref.toString(),
          title: track.title,
          artist: track.artist,
          artUri: track.artworkUrl != null
              ? Uri.tryParse(track.artworkUrl!)
              : null,
          duration: track.duration ?? state.duration,
        ),
      );
    } catch (_) {
      // Media handler is not available in tests.
    }
    _syncPlaybackState(
      position: Duration.zero,
      playing: true,
      processing: ProcessingState.loading,
    );
    await ref.read(historyRepositoryProvider).record(track);
    ref.invalidate(recentHistoryProvider);
    await ref.read(queueRepositoryProvider).save(state.queue);
    final liked = await ref.read(likesRepositoryProvider).isLiked(track.ref);
    state = state.copyWith(liked: liked);
  }

  /// Shows an error and hides the banner automatically after 3 seconds.
  void _showError(String message) {
    state = state.copyWith(
      playing: false,
      processing: ProcessingState.idle,
      error: message,
    );
    _errorTimer?.cancel();
    _errorTimer = Timer(const Duration(seconds: 3), () {
      state = state.copyWith(clearError: true);
    });
  }

  /// Cancels the pending automatic hide of an error.
  void _cancelErrorTimer() {
    _errorTimer?.cancel();
    _errorTimer = null;
  }

  AudioProcessingState _mapAudioProcessing(ProcessingState state) =>
      switch (state) {
        ProcessingState.idle => AudioProcessingState.idle,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      };

  void _syncPlaybackState({
    Duration? position,
    bool? playing,
    ProcessingState? processing,
  }) {
    try {
      final handler = ref.read(mediaHandlerProvider);
      handler?.playbackState.add(
        PlaybackState(
          controls: const [
            MediaControl.skipToPrevious,
            MediaControl.play,
            MediaControl.pause,
            MediaControl.skipToNext,
          ],
          systemActions: const {
            MediaAction.seek,
            MediaAction.skipToNext,
            MediaAction.skipToPrevious,
          },
          androidCompactActionIndices: const [0, 1, 3],
          processingState: _mapAudioProcessing(processing ?? state.processing),
          playing: playing ?? state.playing,
          updatePosition: position ?? state.position,
          bufferedPosition: Duration.zero,
          speed: 1.0,
        ),
      );
    } catch (_) {
      // Handler may not be ready yet.
    }
  }

  Future<AudioEngine> _ensureEngine() async {
    final ready = _engine;
    if (ready != null) return ready;
    final engine = ref.read(audioEngineProvider);
    _engine = engine;
    await engine.init();
    _subscriptions
      ..add(
        engine.positionStream.listen((position) {
          state = state.copyWith(position: position);
          _syncPlaybackState(position: position);
        }),
      )
      ..add(
        engine.durationStream.listen(
          (duration) => state = state.copyWith(duration: duration),
        ),
      )
      ..add(
        engine.playingStream.listen((playing) {
          state = state.copyWith(playing: playing);
          _syncPlaybackState(playing: playing);
          if (playing && !_playingLogged && _trackWatch != null) {
            _playingLogged = true;
            final track = state.current;
            _log(
              'track start: ${track?.source}:${track?.id} playing in '
              '${_trackWatch!.elapsedMilliseconds} ms',
            );
          }
        }),
      )
      ..add(
        engine.processingStateStream.listen((processing) {
          state = state.copyWith(processing: processing);
          _syncPlaybackState(processing: processing);
        }),
      )
      ..add(engine.completedStream.listen((_) => unawaited(_onCompleted())))
      ..add(engine.errorStream.listen((error) => _showError('$error')));
    return engine;
  }

  Future<void> _onCompleted() async {
    if (state.repeat == RepeatMode.one) {
      await _loadCurrent();
      return;
    }
    if (state.sleepTimer == SleepTimer.endOfTrack) {
      await _engine?.pause();
      state = state.copyWith(playing: false, position: Duration.zero);
      return;
    }
    if (state.index + 1 < state.queue.length ||
        state.repeat == RepeatMode.all ||
        state.wave) {
      await next();
    } else {
      state = state.copyWith(playing: false, position: Duration.zero);
    }
  }
}

/// Current playback state.
final playbackProvider = NotifierProvider<PlaybackController, PlaybackSnapshot>(
  PlaybackController.new,
);
