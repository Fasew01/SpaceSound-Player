import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/audio_bitrate_policy.dart';
import 'package:spacesound/core/audio/media_handler.dart';
import 'package:spacesound/core/audio/smtc_bridge.dart';
import 'package:spacesound/core/audio/stream_resolution.dart';
import 'package:spacesound/core/audio/transition_wake_lock.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/player/listen_tracker.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart'
    show isLowResArtworkUrl;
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
    this.sleepTimerRemaining,
    this.wave = false,
    this.volume = 1.0,
    this.muted = false,
    this.disliked = false,
    this.seekSerial = 0,
    this.connectionLost = false,
    this.pending = false,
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

  /// `true` when the current track is disliked.
  final bool disliked;

  /// Text of the last playback error, if any.
  final String? error;

  /// Repeat mode.
  final RepeatMode repeat;

  /// Shuffle enabled.
  final bool shuffle;

  /// Sleep timer.
  final SleepTimer sleepTimer;

  /// Time left until the sleep timer pauses playback, when known.
  final Duration? sleepTimerRemaining;

  /// `true` when the queue comes from the My Space wave.
  final bool wave;

  /// Player volume from 0.0 to 1.0.
  final double volume;

  /// `true` when the player is muted.
  final bool muted;

  /// Increments on every manual seek, so lyrics can reset their scroll state.
  final int seekSerial;

  /// `true` when auto-advance stopped because no source works (no network).
  final bool connectionLost;

  /// `true` while a new track is being resolved; the UI shows only loading
  /// and never flashes a broken candidate track.
  final bool pending;

  /// Current track, if any.
  SourceTrack? get current =>
      pending || queue.isEmpty || index >= queue.length ? null : queue[index];

  /// Track that should stay on screen while a new one is loading.
  ///
  /// During [pending] the committed [current] is `null` so a broken candidate
  /// never flashes, but the previous (or in-flight) track keeps the UI,
  /// controls and backdrop visible until the new track is fully loaded.
  SourceTrack? get displayTrack =>
      current ??
      (queue.isNotEmpty && index >= 0 && index < queue.length
          ? queue[index]
          : null);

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
    bool? disliked,
    String? error,
    bool clearError = false,
    RepeatMode? repeat,
    bool? shuffle,
    SleepTimer? sleepTimer,
    Duration? sleepTimerRemaining,
    bool clearSleepTimerRemaining = false,
    bool? wave,
    double? volume,
    bool? muted,
    int? seekSerial,
    bool? connectionLost,
    bool? pending,
  }) {
    return PlaybackSnapshot(
      queue: queue ?? this.queue,
      index: index ?? this.index,
      playing: playing ?? this.playing,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      processing: processing ?? this.processing,
      liked: liked ?? this.liked,
      disliked: disliked ?? this.disliked,
      error: clearError ? null : (error ?? this.error),
      repeat: repeat ?? this.repeat,
      shuffle: shuffle ?? this.shuffle,
      sleepTimer: sleepTimer ?? this.sleepTimer,
      sleepTimerRemaining: clearSleepTimerRemaining
          ? null
          : (sleepTimerRemaining ?? this.sleepTimerRemaining),
      wave: wave ?? this.wave,
      volume: volume ?? this.volume,
      muted: muted ?? this.muted,
      seekSerial: seekSerial ?? this.seekSerial,
      connectionLost: connectionLost ?? this.connectionLost,
      pending: pending ?? this.pending,
    );
  }
}

/// Player state: queue, transport controls, history and queue persistence.
final class PlaybackController extends Notifier<PlaybackSnapshot> {
  /// Number of wave tracks kept ready ahead of the current one.
  static const int _waveAhead = 5;

  /// Upcoming tracks prefetched in the background (next[1] and next[2]).
  static const int _prefetchAhead = 2;

  /// Background prefetch starts only once the current track has played this
  /// long, so start-up resolution is never crowded out by future tracks.
  static const Duration _prefetchMinPosition = Duration(milliseconds: 500);

  /// Time ExoPlayer gets to rebuffer before a quiet retry or source recovery.
  static const Duration _bufferingGrace = Duration(milliseconds: 300);

  AudioEngine? _engine;
  SmtcBridge? _smtc;
  TransitionWakeLock? _wakeLock;
  late AudioBitratePolicy _bitratePolicy;
  double _volume = 1.0;
  double _previousVolume = 1.0;
  bool _muted = false;
  Timer? _volumeSaveTimer;
  final ListenTracker _listenTracker = ListenTracker();
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _sleepTimer;
  Timer? _sleepTick;
  DateTime? _sleepEndsAt;
  Timer? _errorTimer;
  Timer? _startWatchdog;
  Stopwatch? _trackWatch;
  bool _playingLogged = false;
  bool _hasStartedAudio = false;
  bool _loadingStream = false;
  bool _playRequested = false;

  /// Buffering grace for an already started track: a brief stall must not
  /// skip the track; after a short grace one quiet retry seeks back to the
  /// last audible position before normal mid-stream recovery runs.
  Timer? _bufferingGraceTimer;
  bool _bufferingSeekRetried = false;
  Duration _lastAudiblePosition = Duration.zero;
  Duration _bufferingAnchorPosition = Duration.zero;
  String? _bufferingReason;

  /// Track key whose background prefetch was already started at >= 500 ms.
  String? _prefetchStartedForKey;

  /// Sources already tried for the current track (failed load or 3 s start).
  final Set<String> _triedSources = <String>{};
  final Set<String> _retriedSources = <String>{};
  String? _currentSource;
  String? _preloadedKey;
  _PreloadedNext? _preloadedNext;

  /// Tracks whose every source failed in a row with a real network error.
  /// [_connectionLostThreshold] in a row stop playback with the connection
  /// banner. A host cooldown is not a network error and never counts.
  int _consecutiveFailedTracks = 0;

  /// Failed tracks in a row that mean a real lost connection.
  static const int _connectionLostThreshold = 6;

  /// A host cooldown or a recent successful request means the network is up.
  static const Duration _networkSuccessWindow = Duration(seconds: 30);

  /// Last time a stream request or an audible position proved the network up.
  DateTime? _lastNetworkSuccessAt;

  /// `true` when the current stream broke (engine error, HLS bridge stall).
  /// Such an end is never a normal track end, even past 75%.
  bool _streamInterrupted = false;

  /// Mid-stream recovery protection: at most 2 attempts per track, and never
  /// a second attempt within 3 seconds after a recovery.
  int _recoveryAttempts = 0;
  DateTime? _lastRecoveryAt;

  /// Keys of tracks marked unavailable after failed recovery or start.
  final Set<String> _unavailableKeys = <String>{};
  int _prefetchEpoch = 0;

  /// Queue indexes of tracks that really started, for the Previous button.
  final List<int> _navHistory = <int>[];

  /// Candidate track of the load in progress. It is committed to [state]
  /// only after a stream is loaded and playing has been requested.
  int? _pendingIndex;
  SourceTrack? _pendingTrack;

  /// Generation token for [_loadCurrent]. Every async step checks it so a
  /// slow load from a skipped track can never overwrite the active one.
  int _loadToken = 0;

  /// Load token whose completion event was already handled, so a repeated
  /// completion from the engine cannot reload or restart the next track.
  int _handledCompletionToken = -1;

  /// `true` while an automatic track change (end of track) is loading the
  /// next track. The new track must republish a ready/playing state.
  bool _autoTransition = false;

  /// The native engine pauses the preloaded item during a native playlist
  /// advance. Its delayed `playing: false` event must not reach the media
  /// session while the controller already resumes the new track.
  bool _suppressNativePause = false;
  Timer? _nativePauseGuard;
  @override
  PlaybackSnapshot build() {
    try {
      _smtc = ref.read(smtcBridgeProvider);
    } catch (_) {
      _smtc = null;
    }
    try {
      _bitratePolicy = ref.read(audioBitratePolicyProvider);
    } catch (_) {
      _bitratePolicy = AudioBitratePolicy();
    }
    try {
      _wakeLock = ref.read(transitionWakeLockProvider);
    } catch (_) {
      _wakeLock = null;
    }
    // Restore the saved volume and mute state before the first track starts.
    try {
      final saved = ref.read(settingsRepositoryProvider).load();
      final stored = SettingsRepository.sanitizeVolume(saved.volume);
      _previousVolume = stored > 0 ? stored : SettingsRepository.defaultVolume;
      _muted = saved.muted;
      _volume = _muted ? 0.0 : stored;
    } catch (_) {
      _volume = SettingsRepository.defaultVolume;
      _previousVolume = _volume;
      _muted = false;
    }
    ref.onDispose(() {
      _sleepTimer?.cancel();
      _sleepTick?.cancel();
      _errorTimer?.cancel();
      _startWatchdog?.cancel();
      _volumeSaveTimer?.cancel();
      _nativePauseGuard?.cancel();
      for (final subscription in _subscriptions) {
        unawaited(subscription.cancel());
      }
      unawaited(_engine?.dispose());
    });
    return PlaybackSnapshot(volume: _volume, muted: _muted);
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
    final target = index.clamp(0, initial.length - 1);
    _navHistory.clear();
    _unavailableKeys.clear();
    state = state.copyWith(
      queue: List<SourceTrack>.unmodifiable(initial),
      index: target,
      position: Duration.zero,
      duration: tracks[index].duration,
      playing: false,
      wave: wave,
      pending: true,
      clearError: true,
    );
    await _loadIndex(target);
  }

  /// Starts or resumes the current track.
  Future<void> togglePlay() async {
    final track = state.current;
    if (track == null) return;
    final engine = _engine ?? await _ensureEngine();
    // Flip the flag first: the button and the UI never lag behind the engine.
    final resume = !state.playing;
    _playRequested = resume;
    state = state.copyWith(playing: resume);
    _syncPlaybackState(playing: resume);
    _updateSmtcStatus(playing: resume);
    if (resume) {
      await engine.play();
    } else {
      await engine.pause();
    }
  }

  /// Goes to the next track.
  Future<void> next() async {
    if (state.queue.isEmpty) return;
    _finishCurrentTrack(manualSkip: true);
    await _nextTrack();
    if (state.wave) await _ensureWaveQueue();
  }

  /// Grades the current track and sends its listening signal to My Space.
  void _finishCurrentTrack({required bool manualSkip}) {
    final track = state.current;
    if (track == null) return;
    final playedSeconds = _listenTracker.played.inSeconds;
    final signal = _listenTracker.evaluate(completed: !manualSkip);
    if (signal == null) return;
    final spamGuard = _listenTracker.lastGuardActive;
    _log(
      'listen: "${track.title}" signal=${signal.name} '
      'played=${playedSeconds}s guard=$spamGuard',
    );
    try {
      ref
          .read(mySpaceProvider.notifier)
          .handleListenSignal(track, signal, spamGuard: spamGuard);
    } catch (_) {
      // My Space may be unavailable in isolated player tests.
    }
  }

  Future<void> _nextTrack() async {
    final currentIndex = _pendingIndex ?? state.index;
    if (state.shuffle && state.queue.length > 1) {
      var nextIndex = currentIndex;
      while (nextIndex == currentIndex) {
        nextIndex = math.Random().nextInt(state.queue.length);
      }
      await _loadIndex(nextIndex);
      return;
    }
    if (currentIndex + 1 >= state.queue.length) {
      if (state.repeat == RepeatMode.all) {
        await _loadIndex(0);
        return;
      }
      await _engine?.stop();
      _autoTransition = false;
      _pendingIndex = null;
      _pendingTrack = null;
      state = state.copyWith(
        playing: false,
        pending: false,
        position: Duration.zero,
      );
      _updateSmtcStatus(playing: false);
      return;
    }
    await _loadIndex(currentIndex + 1);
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

  /// Replaces the wave tail after the current one with [tracks].
  ///
  /// When [keepNext] is `true` and a next track already exists, it stays in
  /// place so the pre-resolved transition has no pause. The current track and
  /// the played history never change.
  void replaceUpcoming(List<SourceTrack> tracks, {bool keepNext = false}) {
    if (!state.wave) return;
    final keep = state.index + 1 + (keepNext ? 1 : 0);
    final end = keep.clamp(0, state.queue.length);
    final queue = state.queue.take(end).toList();
    final keys = queue.map(trackKey).toSet();
    for (final track in tracks) {
      if (keys.add(trackKey(track))) queue.add(track);
    }
    state = state.copyWith(queue: List<SourceTrack>.unmodifiable(queue));
    // A tail rebuild may replace the upcoming track; warm the new next track
    // immediately so liking/disliking never causes a pause on the next skip.
    _prefetchNext();
    unawaited(
      ref.read(queueRepositoryProvider).save(state.queue).catchError((_) {}),
    );
  }

  /// Upgrades the cover of every queued copy of a track when a catalogue
  /// lookup found a higher-resolution official artwork.
  void updateArtwork(String source, String id, String artworkUrl) {
    if (artworkUrl.isEmpty) return;
    var changed = false;
    final queue = <SourceTrack>[];
    for (final item in state.queue) {
      if (item.source == source &&
          item.id == id &&
          item.artworkUrl != artworkUrl &&
          isLowResArtworkUrl(item.artworkUrl)) {
        changed = true;
        queue.add(item.copyWith(artworkUrl: artworkUrl));
      } else {
        queue.add(item);
      }
    }
    if (!changed) return;
    state = state.copyWith(queue: List<SourceTrack>.unmodifiable(queue));
    unawaited(
      ref.read(queueRepositoryProvider).save(state.queue).catchError((_) {}),
    );
  }

  /// Drops upcoming tracks by the same primary artist as [artist] from the
  /// queue tail, keeping the current track and everything before it.
  ///
  /// Used when the user dislikes an artist: other songs by that artist must
  /// not follow consecutively in the live wave.
  void removeUpcomingByArtist(String artist) {
    final wanted = <String>{...artistKeysOf(artist), primaryArtistKey(artist)}
      ..remove('');
    if (wanted.isEmpty || state.queue.isEmpty) return;
    final keep = state.index + 1;
    if (keep >= state.queue.length) return;
    final tail = state.queue.sublist(keep);
    bool sameArtist(SourceTrack track) {
      final keys = <String>{
        ...artistKeysOf(track.artist),
        primaryArtistKey(track.artist),
      };
      return keys.any(wanted.contains);
    }

    final filtered = [
      for (final track in tail)
        if (!sameArtist(track)) track,
    ];
    if (filtered.length == tail.length) return;
    final queue = List<SourceTrack>.unmodifiable([
      ...state.queue.take(keep),
      ...filtered,
    ]);
    state = state.copyWith(queue: queue);
    _prefetchNext();
    unawaited(
      ref.read(queueRepositoryProvider).save(state.queue).catchError((_) {}),
    );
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
  ///
  /// Only tracks that really played are reachable: skipped or broken tracks
  /// are removed from the navigation history.
  Future<void> previous() async {
    if (state.queue.isEmpty) return;
    // A pending load is cancelled by the new load token, so Previous works
    // even while a track is still resolving or hung on a blocked source.
    final currentIndex = _pendingIndex ?? state.index;
    final target = _previousIndex(currentIndex);
    if (target == null) return;
    // Trim the played history and let the successful load re-add the target.
    final historyPos = _navHistory.lastIndexOf(target);
    if (historyPos >= 0) {
      _navHistory.removeRange(historyPos, _navHistory.length);
    } else {
      _navHistory.removeWhere((index) => index == currentIndex);
    }
    // Reset a stuck loading/error state before starting the previous track.
    _cancelStartWatchdog();
    _cancelErrorTimer();
    _loadingStream = false;
    _playRequested = false;
    _finishCurrentTrack(manualSkip: true);
    await _loadIndex(target);
  }

  int? _previousIndex(int currentIndex) {
    final queue = state.queue;
    if (queue.isEmpty) return null;
    bool usable(int index) {
      if (index < 0 || index >= queue.length) return false;
      final track = queue[index];
      return !_unavailableKeys.contains('${track.source}:${track.id}');
    }

    for (var i = _navHistory.length - 1; i >= 0; i--) {
      final candidate = _navHistory[i];
      if (candidate == currentIndex) continue;
      if (usable(candidate)) return candidate;
    }
    for (var i = currentIndex - 1; i >= 0; i--) {
      if (usable(i)) return i;
    }
    return null;
  }

  /// Clears the My Space wave and stops the sound.
  ///
  /// Used when the user changes a filter: the old queue must not keep playing
  /// while the new selection loads.
  Future<void> clearWaveQueue() async {
    if (!state.wave) return;
    _cancelBufferingGrace(resetRetry: true);
    _prefetchStartedForKey = null;
    _loadToken++;
    _pendingIndex = null;
    _pendingTrack = null;
    _navHistory.clear();
    _loadingStream = false;
    _playRequested = false;
    try {
      await _engine?.stop();
    } catch (_) {
      // The engine may not be ready yet.
    }
    state = state.copyWith(
      queue: const <SourceTrack>[],
      index: 0,
      playing: false,
      pending: false,
      position: Duration.zero,
      processing: ProcessingState.idle,
      wave: true,
      clearError: true,
    );
    try {
      await _smtc?.close();
    } catch (_) {}
  }

  /// Stops playback.
  Future<void> pause() async {
    // Flip the flag first: the button and the UI never lag behind the engine.
    _cancelBufferingGrace(resetRetry: true);
    _playRequested = false;
    state = state.copyWith(playing: false);
    _syncPlaybackState(playing: false);
    _updateSmtcStatus(playing: false);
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
    // A seek resets the listening baseline: the jumped time is not listened.
    _listenTracker.onSeek();
    state = state.copyWith(position: target, seekSerial: state.seekSerial + 1);
    _syncPlaybackState(position: target);
    await _engine?.seek(target);
    // A slow engine must not overwrite the chosen position with stale ticks.
    state = state.copyWith(position: target);
    _syncPlaybackState(position: target);
  }

  /// Seeks forward by [delta], for hotkeys.
  Future<void> seekForward([Duration delta = const Duration(seconds: 5)]) =>
      seek(state.position + delta);

  /// Seeks backward by [delta], for hotkeys.
  Future<void> seekBackward([Duration delta = const Duration(seconds: 5)]) =>
      seek(state.position - delta);

  /// Sets the volume, from 0.0 to 1.0.
  ///
  /// The value is clamped and saved with a short debounce, so dragging the
  /// slider does not write to disk on every change.
  Future<void> setVolume(double volume, {bool immediateSave = false}) async {
    final value = SettingsRepository.sanitizeVolume(volume);
    if (value <= 0) {
      _muted = true;
      _volume = 0.0;
    } else {
      _muted = false;
      _volume = value;
      _previousVolume = value;
    }
    state = state.copyWith(volume: _volume, muted: _muted);
    await _engine?.setVolume(_volume);
    if (immediateSave) {
      _volumeSaveTimer?.cancel();
      _volumeSaveTimer = null;
      await _savePlaybackSettings();
    } else {
      _scheduleVolumeSave();
    }
  }

  /// Raises or lowers the volume by [delta] (for example 0.05).
  Future<void> nudgeVolume(double delta) async {
    final base = _muted ? 0.0 : _volume;
    await setVolume(base + delta, immediateSave: true);
  }

  /// Toggles mute: zeroes the volume and restores it later.
  Future<void> toggleMute() async {
    if (_muted || _volume <= 0) {
      _muted = false;
      _volume = _previousVolume > 0
          ? _previousVolume
          : SettingsRepository.defaultVolume;
    } else {
      _previousVolume = _volume;
      _muted = true;
      _volume = 0.0;
    }
    state = state.copyWith(volume: _volume, muted: _muted);
    await _engine?.setVolume(_volume);
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = null;
    await _savePlaybackSettings();
  }

  void _scheduleVolumeSave() {
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = Timer(const Duration(milliseconds: 400), () {
      _volumeSaveTimer = null;
      unawaited(_savePlaybackSettings());
    });
  }

  Future<void> _savePlaybackSettings() async {
    try {
      await ref
          .read(settingsRepositoryProvider)
          .savePlaybackVolume(
            volume: _volume > 0 ? _volume : _previousVolume,
            muted: _muted,
          );
    } catch (_) {
      // Settings storage may be absent in isolated tests.
    }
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
  ///
  /// A like clears a dislike of the same track. The wave tail is reshaped in
  /// background; the current track keeps playing without a pause.
  Future<void> toggleLike() async {
    final track = state.current;
    if (track == null) return;
    final liked = await ref.read(likesRepositoryProvider).toggle(track);
    state = state.copyWith(
      liked: liked,
      disliked: liked ? false : state.disliked,
    );
    _syncPlaybackState();
    ref.invalidate(likesProvider);
    ref.invalidate(likesWithArtworkProvider);
    ref.invalidate(dislikesProvider);
    unawaited(
      ref.read(mySpaceProvider.notifier).handleLike(track, liked: liked),
    );
  }

  /// Adds or removes a dislike of the current track.
  ///
  /// A dislike clears the like and skips to the next track at once, after
  /// removing the disliked track and its reuploads from the rest of the queue.
  Future<void> toggleDislike() async {
    final track = state.current;
    if (track == null) return;
    final disliked = await ref.read(dislikesRepositoryProvider).toggle(track);
    state = state.copyWith(
      liked: disliked ? false : state.liked,
      disliked: disliked,
    );
    _syncPlaybackState();
    ref.invalidate(likesProvider);
    ref.invalidate(likesWithArtworkProvider);
    ref.invalidate(dislikesProvider);
    if (!disliked) {
      unawaited(ref.read(mySpaceProvider.notifier).handleDislikeRemoved(track));
      return;
    }
    unawaited(ref.read(mySpaceProvider.notifier).handleDislike(track));
    await _removeDislikedAndSkip(track);
  }

  /// Removes [track], its reuploads and every other queued track by the same
  /// primary artist, then starts the next one.
  Future<void> _removeDislikedAndSkip(SourceTrack track) async {
    final oldQueue = state.queue;
    final oldIndex = state.index;
    final dislikedArtist = primaryArtistKey(track.artist);
    bool matches(SourceTrack item) =>
        (item.source == track.source && item.id == track.id) ||
        areLikelySameTrack(item, track) ||
        (dislikedArtist.isNotEmpty &&
            primaryArtistKey(item.artist) == dislikedArtist);
    var nextTrackIndex = -1;
    for (var i = oldIndex + 1; i < oldQueue.length; i++) {
      if (!matches(oldQueue[i])) {
        nextTrackIndex = i;
        break;
      }
    }
    final remaining = <SourceTrack>[
      for (final item in oldQueue)
        if (!matches(item)) item,
    ];
    if (nextTrackIndex >= 0) {
      final nextTrack = oldQueue[nextTrackIndex];
      final newIndex = remaining.indexWhere(
        (item) => item.source == nextTrack.source && item.id == nextTrack.id,
      );
      _navHistory.clear();
      state = state.copyWith(
        queue: List<SourceTrack>.unmodifiable(remaining),
        position: Duration.zero,
        disliked: false,
        liked: false,
        pending: true,
      );
      await _loadIndex(newIndex >= 0 ? newIndex : 0);
      if (state.wave) await _ensureWaveQueue();
      return;
    }
    if (state.wave) {
      try {
        final fresh = await ref
            .read(mySpaceProvider.notifier)
            .upcoming(count: 3);
        if (fresh.isNotEmpty) {
          await playAll(fresh, index: 0, wave: true);
          return;
        }
      } catch (_) {
        // Fall through to stop when no fresh track is available.
      }
    }
    await _engine?.stop();
    state = state.copyWith(
      queue: const <SourceTrack>[],
      index: 0,
      playing: false,
      position: Duration.zero,
      processing: ProcessingState.idle,
      disliked: false,
      liked: false,
    );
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
    _cancelSleepTimer();
    if (value == SleepTimer.off) {
      state = state.copyWith(sleepTimer: value, clearSleepTimerRemaining: true);
      return;
    }
    if (value == SleepTimer.endOfTrack) {
      state = state.copyWith(sleepTimer: value, clearSleepTimerRemaining: true);
      return;
    }
    final minutes = switch (value) {
      SleepTimer.m15 => 15,
      SleepTimer.m30 => 30,
      SleepTimer.m45 => 45,
      SleepTimer.m60 => 60,
      _ => 0,
    };
    final total = Duration(minutes: minutes);
    _sleepEndsAt = DateTime.now().add(total);
    state = state.copyWith(sleepTimer: value, sleepTimerRemaining: total);
    _sleepTimer = Timer(total, () {
      _sleepTimer = null;
      _sleepTick?.cancel();
      _sleepTick = null;
      _sleepEndsAt = null;
      unawaited(_pauseForSleepTimer());
    });
    _sleepTick = Timer.periodic(const Duration(seconds: 1), (_) {
      final endsAt = _sleepEndsAt;
      if (endsAt == null) return;
      final remaining = endsAt.difference(DateTime.now());
      state = state.copyWith(
        sleepTimerRemaining: remaining.isNegative ? Duration.zero : remaining,
      );
    });
  }

  Future<void> _pauseForSleepTimer() async {
    await pause();
    state = state.copyWith(
      sleepTimer: SleepTimer.off,
      clearSleepTimerRemaining: true,
    );
  }

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTick?.cancel();
    _sleepTick = null;
    _sleepEndsAt = null;
  }

  /// Releases the audio engine and stops playback. Used on app exit.
  Future<void> shutdown() async {
    try {
      await _smtc?.close();
    } catch (_) {
      // The media session is best effort.
    }
    _cancelSleepTimer();
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = null;
    _cancelBufferingGrace(resetRetry: true);
    _prefetchStartedForKey = null;
    _loadToken++;
    _pendingIndex = null;
    _pendingTrack = null;
    _navHistory.clear();
    _loadingStream = false;
    _playRequested = false;
    await _savePlaybackSettings();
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
    await _loadIndex(index);
  }

  /// Removes the track at [index] from the queue.
  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    final oldQueue = state.queue;
    final queue = [...oldQueue]..removeAt(index);
    if (queue.isEmpty) {
      await _engine?.stop();
      _navHistory.clear();
      state = const PlaybackSnapshot();
      await ref.read(queueRepositoryProvider).save(const <SourceTrack>[]);
      return;
    }
    // Remap the played history to the new queue positions.
    List<int> remap(int removed) {
      final out = <int>[];
      for (final oldIndex in _navHistory) {
        if (oldIndex == removed) continue;
        final track = oldQueue[oldIndex];
        final idx = queue.indexWhere(
          (item) => item.source == track.source && item.id == track.id,
        );
        if (idx >= 0) out.add(idx);
      }
      return out;
    }

    var newIndex = state.index;
    if (index < newIndex) newIndex -= 1;
    if (index == state.index) {
      newIndex = newIndex.clamp(0, queue.length - 1);
      final kept = remap(index);
      _navHistory
        ..clear()
        ..addAll(kept);
      state = state.copyWith(
        queue: queue,
        position: Duration.zero,
        pending: true,
      );
      await _loadIndex(newIndex);
    } else {
      final kept = remap(index);
      _navHistory
        ..clear()
        ..addAll(kept);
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

  /// Returns whether the current track has played long enough to start
  /// background prefetching.
  bool get _canPrefetch =>
      _playRequested &&
      !_loadingStream &&
      !state.pending &&
      _pendingIndex == null &&
      state.current != null &&
      state.position >= _prefetchMinPosition;

  /// Resolves the next two wave tracks in the background while this one plays.
  ///
  /// At most two upcoming tracks are prefetched and only after the current
  /// track is past its first half second, so startup is not starved and the
  /// queue is not validated five tracks ahead at once.
  void _prefetchNext({bool invalidateInFlight = true}) {
    if (!_canPrefetch) return;
    if (invalidateInFlight) _prefetchEpoch++;
    final epoch = _prefetchEpoch;
    final queue = state.queue;
    for (var offset = 1; offset <= _prefetchAhead; offset++) {
      final index = state.index + offset;
      if (index >= queue.length) break;
      final track = queue[index];
      _log(
        'prefetch next[$offset]: ${track.source}:${track.id} after '
        '${state.current?.source}:${state.current?.id}',
      );
      unawaited(_prefetchQueueItem(track, index, epoch));
    }
  }

  void _maybeStartPrefetch(Duration position) {
    if (!_playRequested || _loadingStream || state.pending) return;
    if (position < _prefetchMinPosition) return;
    final track = state.current;
    if (track == null) return;
    final key = '${track.source}:${track.id}';
    if (_prefetchStartedForKey == key) return;
    _prefetchStartedForKey = key;
    _prefetchNext();
  }

  Future<void> _prefetchQueueItem(
    SourceTrack track,
    int index,
    int epoch,
  ) async {
    var ok = false;
    try {
      ok = await ref.read(streamPrefetcherProvider)(track.ref);
    } catch (_) {
      ok = false;
    }
    if (ok) return;
    if (epoch != _prefetchEpoch) return;
    _removeUnavailableUpcoming(track, index);
  }

  /// Drops an unavailable future queue track without interrupting the
  /// current one. The queue is persisted so it stays gone after a restart.
  void _removeUnavailableUpcoming(SourceTrack track, int originalIndex) {
    // Never mutate queue indexes while a transition is in flight: the pending
    // load already holds its target index and must not reload or report a
    // false track-exhausted error when a prefetch result arrives late.
    if (state.pending || _loadingStream || _pendingIndex != null) return;
    var index = originalIndex;
    final queue = [...state.queue];
    bool sameAt(int at) =>
        at >= 0 &&
        at < queue.length &&
        queue[at].source == track.source &&
        queue[at].id == track.id;
    if (!sameAt(index)) {
      // Earlier future-track removals may have shifted this item while its
      // prefetch was still running: find it by identity instead of trusting
      // the old index.
      index = queue.indexWhere(
        (item) => item.source == track.source && item.id == track.id,
      );
    }
    if (index <= state.index || index >= queue.length) return;
    final item = queue[index];
    if (item.source != track.source || item.id != track.id) return;
    queue.removeAt(index);
    final unavailableKey = '${track.source}:${track.id}';
    _unavailableKeys.add(unavailableKey);
    _navHistory.removeWhere((entry) => entry == index);
    for (var i = 0; i < _navHistory.length; i++) {
      if (_navHistory[i] > index) _navHistory[i] -= 1;
    }
    // Defensive: a pending index can only be ahead when not in a load, but
    // keep it aligned with the shifted queue instead of corrupting the next
    // track selection.
    final pending = _pendingIndex;
    if (pending != null && pending != index) {
      _pendingIndex = pending > index ? pending - 1 : pending;
    }
    state = state.copyWith(queue: List<SourceTrack>.unmodifiable(queue));
    _log(
      'prefetch: removed unavailable upcoming ${track.source}:${track.id} '
      'at $index (was $originalIndex)',
    );
    unawaited(
      ref.read(queueRepositoryProvider).save(state.queue).catchError((_) {}),
    );
    // Warm the shifted tail without invalidating prefetches that are still in
    // flight for other future tracks: their results must be validated too.
    _prefetchNext(invalidateInFlight: false);
    if (state.wave) unawaited(_ensureWaveQueue());
  }

  /// Loads the track at [targetIndex] and publishes it as current only after
  /// its stream is loaded and playing has been requested.
  ///
  /// While the stream is resolved the UI sees `pending: true` (loading only),
  /// so a broken track that is skipped never flashes in the UI.
  ///
  /// The Android partial wake lock covers the whole transition: resolving the
  /// next URL, starting the new stream and publishing the system `MediaItem`.
  Future<void> _loadIndex(int targetIndex) async {
    if (targetIndex < 0 || targetIndex >= state.queue.length) return;
    await _wakeLock?.acquire();
    try {
      await _loadIndexUnlocked(targetIndex);
    } finally {
      await _wakeLock?.release();
    }
  }

  Future<void> _loadIndexUnlocked(int targetIndex) async {
    if (targetIndex < 0 || targetIndex >= state.queue.length) return;
    final track = state.queue[targetIndex];
    final token = ++_loadToken;
    final queueIndex = targetIndex;
    _pendingIndex = queueIndex;
    _pendingTrack = track;
    try {
      _bitratePolicy.startTrack('${track.source}:${track.id}');
      _bitratePolicy.noteDataSaver(ref.read(settingsProvider).mobileDataSaver);
    } catch (_) {
      // Settings may be absent in isolated tests.
    }
    // A new track resets stale data: position, like flag and error.
    _cancelErrorTimer();
    _cancelStartWatchdog();
    _triedSources.clear();
    _retriedSources.clear();
    _currentSource = null;
    _preloadedKey = null;
    if (_preloadedNext?.key != '${track.source}:${track.id}') {
      // Skipped past the preloaded track: never reuse its resolved URL for a
      // different track or many minutes later when the signed URL may expire.
      _preloadedNext = null;
    }
    _recoveryAttempts = 0;
    _lastRecoveryAt = null;
    _streamInterrupted = false;
    _cancelBufferingGrace(resetRetry: true);
    _hasStartedAudio = false;
    _lastAudiblePosition = Duration.zero;
    _prefetchStartedForKey = null;
    _trackWatch = Stopwatch()..start();
    _playingLogged = false;
    _loadingStream = true;
    _playRequested = false;
    _log('track select: ${track.source}:${track.id} "${track.title}"');
    state = state.copyWith(
      pending: true,
      processing: ProcessingState.loading,
      duration: track.duration,
      playing: false,
      position: Duration.zero,
      liked: false,
      disliked: false,
      clearError: true,
      connectionLost: false,
    );
    _listenTracker.startTrack(track, duration: track.duration);
    final engine = await _ensureEngine();
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    try {
      await engine.stop();
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      final loaded = await _loadFirstAvailableSource(
        engine,
        track,
        token,
        queueIndex,
      );
      if (!loaded || !_isCurrentLoad(token, track, queueIndex)) return;
      _log(
        'track start: ${track.source}:${track.id} load done in '
        '${_trackWatch?.elapsedMilliseconds ?? 0} ms '
        'source=$_currentSource',
      );
      // Only playing events from the new load count: a stale `true` emitted
      // by the previous media before the engine stopped must not log a false
      // "playing in 0 ms".
      _loadingStream = false;
      _playRequested = true;
      await engine.play();
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _log(
        'track start: ${track.source}:${track.id} play requested in '
        '${_trackWatch?.elapsedMilliseconds ?? 0} ms',
      );
      // Commit the candidate only now: the UI moves straight from the last
      // working track (or the loading indicator) to this verified track.
      _pendingIndex = null;
      _pendingTrack = null;
      _unavailableKeys.remove('${track.source}:${track.id}');
      if (_navHistory.isEmpty || _navHistory.last != queueIndex) {
        _navHistory.add(queueIndex);
      }
      state = state.copyWith(index: queueIndex, pending: false, playing: true);
      _syncPlaybackState(playing: true);
      // Publish metadata immediately after the play request: the system
      // notification (Android) and SMTC (Windows) update even when the app
      // is in the background.
      _publishMediaItem(track);
      if (_autoTransition) {
        _autoTransition = false;
        // After an automatic track change the Android media session must not
        // keep a Play button or a frozen position: send a ready, playing
        // state with the current position right after the new MediaItem.
        state = state.copyWith(processing: ProcessingState.ready);
        _syncPlaybackState(
          position: state.position,
          playing: true,
          processing: ProcessingState.ready,
        );
        unawaited(
          Future<void>.microtask(() {
            if (!_isCurrentLoad(token, track, queueIndex)) return;
            _syncPlaybackState(
              position: state.position,
              playing: true,
              processing: ProcessingState.ready,
            );
          }),
        );
      }
      _armStartWatchdog(token, track, queueIndex);
      _prefetchNext();
    } catch (error) {
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _loadingStream = false;
      _playRequested = false;
      if (error is LoadCancelledException) {
        return;
      }
      await _onTrackExhausted(token, track, queueIndex, reason: '$error');
      return;
    }
    _syncPlaybackState(
      position: Duration.zero,
      playing: true,
      processing: ProcessingState.loading,
    );
    // Taste profile isolation: a play from a filtered My Space wave (for
    // example Sleep) is not written to the recent history, so it never
    // becomes a seed for the standard wave.
    if (!_isFilteredWave) {
      await ref.read(historyRepositoryProvider).record(track);
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      ref.invalidate(recentHistoryProvider);
    }
    await ref.read(queueRepositoryProvider).save(state.queue);
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    var liked = false;
    var disliked = false;
    try {
      liked = await ref.read(likesRepositoryProvider).isTrackLiked(track);
      disliked = await ref.read(dislikesRepositoryProvider).isDisliked(track);
    } catch (_) {
      // Repositories may be absent in isolated tests.
    }
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    state = state.copyWith(liked: liked && !disliked, disliked: disliked);
    _syncPlaybackState();
  }

  /// Resolves a stream for [track], skipping already failed [exclude] sources.
  ///
  /// A stream that was preloaded for this track is reused once.
  Future<ResolvedStream> _resolveTrackStream(
    SourceTrack track, {
    Set<String> exclude = const <String>{},
  }) async {
    final key = '${track.source}:${track.id}';
    if (exclude.isEmpty && _preloadedNext?.key == key) {
      final pre = _preloadedNext!;
      _preloadedNext = null;
      _log('track start: using preloaded source ${pre.stream.source}');
      return pre.stream;
    }
    return ref.read(sourcedStreamResolverProvider)(track.ref, exclude: exclude);
  }

  /// Loads the first working source for [track], trying every fallback.
  Future<bool> _loadFirstAvailableSource(
    AudioEngine engine,
    SourceTrack track,
    int token,
    int queueIndex,
  ) async {
    while (true) {
      if (!_isCurrentLoad(token, track, queueIndex)) return false;
      final ResolvedStream resolved;
      try {
        resolved = await _resolveTrackStream(track, exclude: _triedSources);
      } catch (error) {
        if (!_isCurrentLoad(token, track, queueIndex)) return false;
        await _onTrackExhausted(token, track, queueIndex, reason: '$error');
        return false;
      }
      if (!_isCurrentLoad(token, track, queueIndex)) return false;
      if (_triedSources.contains(resolved.source)) {
        await _onTrackExhausted(
          token,
          track,
          queueIndex,
          reason: 'No other audio source',
        );
        return false;
      }
      _currentSource = resolved.source;
      final ok = await _loadResolved(
        engine,
        track,
        resolved,
        token,
        // Only one fast URL refresh per track: once it is spent, later
        // sources are tried without another retry so a dead track moves on.
        allowSameRetry: _retriedSources.isEmpty,
      );
      if (!_isCurrentLoad(token, track, queueIndex)) return false;
      if (ok) return true;
      _triedSources.add(resolved.source);
      if (_currentSource != null) _triedSources.add(_currentSource!);
      // The fresh URL retry for this source failed: try the next source once
      // without another retry, and let the resolver tell us when nothing is
      // left so the queue moves on instead of stalling on an error banner.
      _log(
        'track retry: ${track.source}:${track.id} source '
        '${resolved.source} failed, trying next source',
      );
    }
  }

  /// Loads [resolved] into the engine; on failure retries once with a fresh
  /// URL from the same source before the caller moves to the next source.
  Future<bool> _loadResolved(
    AudioEngine engine,
    SourceTrack track,
    ResolvedStream resolved,
    int token, {
    required bool allowSameRetry,
  }) async {
    try {
      await engine
          .loadPrepared(track.ref, resolved.uri)
          .timeout(NetworkLimits.streamLoadTimeout);
      // A loaded stream proves that the network is up.
      _lastNetworkSuccessAt = DateTime.now();
      return true;
    } catch (error) {
      if (token != _loadToken || error is LoadCancelledException) return false;
      _evictStreamCache(track.ref);
      if (!allowSameRetry || _retriedSources.contains(resolved.source)) {
        _log(
          'track failed: ${track.source}:${track.id} load '
          '${resolved.source} failed: $error',
        );
        return false;
      }
      _retriedSources.add(resolved.source);
      _log(
        'track retry: ${track.source}:${track.id} fresh URL from '
        '${resolved.source}: $error',
      );
      try {
        await engine.stop();
        if (token != _loadToken) return false;
        // One fast retry: ask the same source for a fresh URL (the cache entry
        // was evicted above). If that fails too, the caller moves on to the
        // next source, and then to the next queue track instead of hanging.
        final fresh = await _resolveTrackStream(track, exclude: _triedSources);
        _currentSource = fresh.source;
        await engine
            .loadPrepared(track.ref, fresh.uri)
            .timeout(NetworkLimits.streamRetryTimeout);
        return true;
      } catch (retryError) {
        if (token != _loadToken) return false;
        _log(
          'track retry: ${track.source}:${track.id} failed again: $retryError',
        );
        return false;
      }
    }
  }

  /// Switches the current track to the next untried source and starts it.
  Future<void> _switchToNextSource(
    AudioEngine engine,
    SourceTrack track,
    int token,
    int queueIndex,
  ) async {
    while (true) {
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      final ResolvedStream next;
      try {
        next = await _resolveTrackStream(track, exclude: _triedSources);
      } catch (error) {
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        await _onTrackExhausted(token, track, queueIndex, reason: '$error');
        return;
      }
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      if (_triedSources.contains(next.source)) {
        await _onTrackExhausted(
          token,
          track,
          queueIndex,
          reason: 'No other audio source',
        );
        return;
      }
      _currentSource = next.source;
      _loadingStream = true;
      _playRequested = false;
      try {
        await engine.stop();
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        await engine
            .loadPrepared(track.ref, next.uri)
            .timeout(NetworkLimits.streamLoadTimeout);
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        _loadingStream = false;
        _playRequested = true;
        await engine.play();
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        _log(
          'track start: ${track.source}:${track.id} play requested in '
          '${_trackWatch?.elapsedMilliseconds ?? 0} ms source=${next.source}',
        );
        state = state.copyWith(
          playing: true,
          processing: ProcessingState.loading,
        );
        _syncPlaybackState(playing: true);
        _armStartWatchdog(token, track, queueIndex);
        return;
      } catch (error) {
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        _loadingStream = false;
        _playRequested = false;
        if (error is LoadCancelledException) return;
        _evictStreamCache(track.ref);
        _triedSources.add(next.source);
        _log(
          'track retry: ${track.source}:${track.id} source '
          '${next.source} failed: $error',
        );
      }
    }
  }

  void _publishMediaItem(SourceTrack track) {
    try {
      final handler = ref.read(mediaHandlerProvider);
      handler?.mediaItem.add(
        MediaItem(
          id: track.ref.toString(),
          title: track.title,
          artist: track.artist,
          album: track.album,
          artUri: track.artworkUrl != null
              ? Uri.tryParse(track.artworkUrl!)
              : null,
          duration: track.duration ?? state.duration,
          extras: <String, dynamic>{'source': track.source, 'id': track.id},
        ),
      );
    } catch (_) {
      // Media handler is not available in tests.
    }
    _updateSmtcStatus(playing: true, track: track);
  }

  /// Sends the current track, playback status and button state to the system
  /// media session (Windows SMTC). Never throws.
  void _updateSmtcStatus({bool? playing, SourceTrack? track}) {
    final bridge = _smtc;
    if (bridge == null) return;
    final current = track ?? state.current;
    if (current == null) {
      unawaited(bridge.close().catchError((Object _) {}));
      return;
    }
    final isPlaying = playing ?? state.playing;
    final info = SmtcPlaybackInfo(
      title: current.title,
      artist: current.artist,
      album: current.album ?? '',
      artworkUrl: current.artworkUrl ?? '',
      status: isPlaying ? 'playing' : 'paused',
      canNext:
          state.index + 1 < state.queue.length ||
          state.repeat != RepeatMode.off ||
          state.wave,
      canPrevious: state.index > 0,
      position: state.position,
      duration: state.duration ?? current.duration,
    );
    unawaited(bridge.update(info).catchError((Object _) {}));
  }

  void _cancelStartWatchdog() {
    _startWatchdog?.cancel();
    _startWatchdog = null;
  }

  /// Starts the 3-second start timer only after play was requested. It is
  /// cancelled on the first playing event or audible position update.
  void _armStartWatchdog(int token, SourceTrack track, int queueIndex) {
    _cancelStartWatchdog();
    _startWatchdog = Timer(NetworkLimits.streamStartTimeout, () {
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      if (_playingLogged) return;
      unawaited(_handleStartupStall(token, track, queueIndex));
    });
  }

  Future<void> _handleStartupStall(
    int token,
    SourceTrack track,
    int queueIndex,
  ) async {
    if (!_isCurrentLoad(token, track, queueIndex) || _playingLogged) return;
    final engine = _engine;
    if (engine == null) return;
    // A stream that breaks within 3 seconds after a recovery must not loop:
    // stop recovery attempts and move to the next track.
    final lastRecovery = _lastRecoveryAt;
    if (lastRecovery != null &&
        DateTime.now().difference(lastRecovery) < const Duration(seconds: 3)) {
      _log(
        'recovery: ${track.source}:${track.id} stalled right after recovery, '
        'skipping',
      );
      await _markUnavailableAndNext(track);
      return;
    }
    final failed = _currentSource;
    if (failed != null) _triedSources.add(failed);
    _evictStreamCache(track.ref);
    _log(
      'track retry: ${track.source}:${track.id} source $failed did not start '
      'in ${NetworkLimits.streamStartTimeout.inSeconds} s '
      '(${_trackWatch?.elapsedMilliseconds ?? 0} ms), trying next source',
    );
    await _switchToNextSource(engine, track, token, queueIndex);
  }

  /// Called when every available source for [track] failed.
  ///
  /// Three failed tracks in a row (all sources down) stop auto-advance and
  /// pause with a clear "no connection" state instead of skipping the queue.
  Future<void> _onTrackExhausted(
    int token,
    SourceTrack track,
    /*dbg*/
    int queueIndex, {
    required String reason,
  }) async {
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    _cancelBufferingGrace(resetRetry: true);
    _loadingStream = false;
    _playRequested = false;
    _cancelStartWatchdog();
    // A host cooldown is a local skip, not a lost connection. The same is
    // true while a stream request succeeded in the last 30 seconds: the
    // player must not show the "no connection" screen or pause for it.
    final cooldownOnly =
        _isCooldownReason(reason) || _hadRecentNetworkSuccess();
    if (!cooldownOnly) _consecutiveFailedTracks++;
    _log(
      'track failed: ${track.source}:${track.id} all sources exhausted '
      '(consecutive=$_consecutiveFailedTracks, cooldownOnly=$cooldownOnly): '
      '$reason',
    );
    final unavailableIndex = _removeSkippedTrack(track, queueIndex);
    if (!cooldownOnly && _consecutiveFailedTracks >= _connectionLostThreshold) {
      _consecutiveFailedTracks = 0;
      try {
        await _engine?.stop();
      } catch (_) {}
      _pendingIndex = null;
      _pendingTrack = null;
      state = state.copyWith(
        index: queueIndex,
        playing: false,
        pending: false,
        position: Duration.zero,
        processing: ProcessingState.idle,
        connectionLost: true,
        error: 'no connection',
      );
      _syncPlaybackState(playing: false);
      _updateSmtcStatus(playing: false);
      return;
    }
    // A cooldown skip stays silent: no banner and no false pause.
    if (!cooldownOnly) _showError(reason);
    if (unavailableIndex + 1 < state.queue.length) {
      await _loadIndex(unavailableIndex + 1);
    } else {
      _pendingIndex = null;
      _pendingTrack = null;
      state = state.copyWith(
        index: queueIndex,
        playing: false,
        pending: false,
        position: Duration.zero,
      );
    }
  }

  /// Marks a skipped track unavailable, removes it from the play history and
  /// returns its queue index.
  int _removeSkippedTrack(SourceTrack track, int queueIndex) {
    _unavailableKeys.add('${track.source}:${track.id}');
    _navHistory.removeWhere((index) => index == queueIndex);
    // A broken track must not stay in "Recent tracks".
    unawaited(_removeFromHistory(track));
    if (_pendingTrack != null && _pendingIndex == queueIndex) {
      _pendingIndex = null;
      _pendingTrack = null;
    }
    return queueIndex;
  }

  Future<void> _removeFromHistory(SourceTrack track) async {
    try {
      await ref.read(historyRepositoryProvider).remove(track.source, track.id);
      ref.invalidate(recentHistoryProvider);
    } catch (_) {
      // History storage may be absent in isolated tests.
    }
  }

  /// Marks [track] unavailable after repeated recovery failures and skips it.
  Future<void> _markUnavailableAndNext(SourceTrack track) async {
    final current = state.current ?? _pendingTrack;
    if (current == null ||
        current.source != track.source ||
        current.id != track.id) {
      return;
    }
    _cancelBufferingGrace(resetRetry: true);
    final queueIndex = state.current != null
        ? state.index
        : (_pendingIndex ?? state.index);
    _cancelStartWatchdog();
    _loadingStream = false;
    _playRequested = false;
    _log(
      'track unavailable: ${track.source}:${track.id} '
      '(recovery attempts=$_recoveryAttempts)',
    );
    try {
      await _engine?.stop();
    } catch (_) {}
    final skippedIndex = _removeSkippedTrack(track, queueIndex);
    _showError('Track unavailable');
    if (skippedIndex + 1 < state.queue.length) {
      await _loadIndex(skippedIndex + 1);
    } else {
      _pendingIndex = null;
      _pendingTrack = null;
      state = state.copyWith(
        playing: false,
        pending: false,
        position: Duration.zero,
      );
    }
  }

  /// Mid-stream recovery: resume at the saved position from a fresh source.
  ///
  /// Hard loop protection: never retry within 3 seconds after a recovery or
  /// right after a start; at most 2 recovery attempts per track.
  Future<void> _recoverMidStream(String reason, {int maxAttempts = 2}) async {
    _cancelBufferingGrace(resetRetry: true);
    final track = state.current;
    if (track == null) return;
    final engine = _engine;
    if (engine == null) return;
    if (_playingLogged && (_trackWatch?.elapsedMilliseconds ?? 0) < 3000) {
      _log(
        'recovery: ${track.source}:${track.id} broke right after start, '
        'skipping',
      );
      await _markUnavailableAndNext(track);
      return;
    }
    final now = DateTime.now();
    final lastRecovery = _lastRecoveryAt;
    final sinceRecovery = lastRecovery == null
        ? null
        : now.difference(lastRecovery);
    if (_recoveryAttempts >= maxAttempts ||
        (sinceRecovery != null && sinceRecovery < const Duration(seconds: 3))) {
      _log(
        'recovery: giving up on ${track.source}:${track.id} '
        '(attempts=$_recoveryAttempts, sinceRecovery='
        '${sinceRecovery?.inMilliseconds ?? -1} ms)',
      );
      await _markUnavailableAndNext(track);
      return;
    }
    final token = _loadToken;
    final queueIndex = state.index;
    final saved = state.position;
    if (_currentSource != null) _triedSources.add(_currentSource!);
    _evictStreamCache(track.ref);
    while (_recoveryAttempts < maxAttempts) {
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _recoveryAttempts++;
      final ResolvedStream resolved;
      try {
        resolved = await _resolveTrackStream(track, exclude: _triedSources);
      } catch (error) {
        _log(
          'recovery: no source left for ${track.source}:${track.id}: $error',
        );
        await _markUnavailableAndNext(track);
        return;
      }
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      if (_triedSources.contains(resolved.source)) {
        await _markUnavailableAndNext(track);
        return;
      }
      _currentSource = resolved.source;
      _loadingStream = true;
      _playRequested = false;
      try {
        await engine.stop();
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        await engine
            .loadPrepared(track.ref, resolved.uri, startAt: saved)
            .timeout(NetworkLimits.streamLoadTimeout);
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        _loadingStream = false;
        _playRequested = true;
        await engine.play();
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        _lastRecoveryAt = DateTime.now();
        _streamInterrupted = false;
        _lastNetworkSuccessAt = _lastRecoveryAt;
        state = state.copyWith(
          playing: true,
          processing: ProcessingState.loading,
          position: saved,
        );
        _syncPlaybackState(playing: true);
        _armStartWatchdog(token, track, queueIndex);
        _log(
          'recovery: resumed ${track.source}:${track.id} at '
          '${saved.inMilliseconds} ms from ${resolved.source} '
          '(attempt $_recoveryAttempts)',
        );
        return;
      } catch (error) {
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        _loadingStream = false;
        _playRequested = false;
        if (error is LoadCancelledException) return;
        _evictStreamCache(track.ref);
        _triedSources.add(resolved.source);
        _lastRecoveryAt = DateTime.now();
        _log('recovery: attempt $_recoveryAttempts failed: $error');
      }
    }
    await _markUnavailableAndNext(track);
  }

  /// `true` for an error that means the stream itself is permanently gone
  /// (for example HTTP 404/410). Only these errors may skip a track at once;
  /// transient buffering errors get a grace period instead.
  /// `true` when [track] reached its end, so a `completed` event is natural.
  bool _reachedTrackEnd(SourceTrack track) {
    final total = state.duration ?? track.duration;
    if (total == null || total <= Duration.zero) return true;
    return state.position >= total - const Duration(seconds: 2);
  }

  /// `true` when [reason] means a host cooldown, not a lost connection.
  bool _isCooldownReason(String reason) {
    final text = reason.toLowerCase();
    return text.contains('cooldown') ||
        text.contains('cooling down') ||
        text.contains('is cooling');
  }

  /// `true` when a stream request succeeded in the last 30 seconds.
  bool _hadRecentNetworkSuccess() {
    final at = _lastNetworkSuccessAt;
    if (at == null) return false;
    return DateTime.now().difference(at) < _networkSuccessWindow;
  }

  bool _isFatalStreamError(Object error) {
    try {
      final dynamic fatal = (error as dynamic).isFatal;
      if (fatal == true) return true;
    } catch (_) {
      // Most error types do not expose an isFatal flag.
    }
    final rawCodes = <Object?>[];
    try {
      rawCodes.add((error as dynamic).code);
    } catch (_) {}
    try {
      rawCodes.add((error as dynamic).errorCode);
    } catch (_) {}
    try {
      rawCodes.add((error as dynamic).statusCode);
    } catch (_) {}
    try {
      rawCodes.add((error as dynamic).responseCode);
    } catch (_) {}
    for (final raw in rawCodes) {
      final code = raw is int ? raw : int.tryParse('$raw');
      if (code == null) continue;
      if (code == 404 || code == 410) return true;
      if (code >= 400 && code < 500 && code != 408 && code != 429) {
        return true;
      }
    }
    final text = error.toString().toLowerCase();
    if (RegExp(r'\b(?:404|410)\b').hasMatch(text)) return true;
    return false;
  }

  void _cancelBufferingGrace({bool resetRetry = false}) {
    _bufferingGraceTimer?.cancel();
    _bufferingGraceTimer = null;
    _bufferingReason = null;
    if (resetRetry) _bufferingSeekRetried = false;
  }

  void _scheduleBufferingGrace() {
    _bufferingGraceTimer?.cancel();
    _bufferingGraceTimer = Timer(_bufferingGrace, () async {
      _bufferingGraceTimer = null;
      final track = state.current;
      if (track == null || !_playRequested || _loadingStream) return;
      final token = _loadToken;
      final queueIndex = state.index;
      if (!_bufferingSeekRetried) {
        _bufferingSeekRetried = true;
        final engine = _engine;
        final saved = _bufferingAnchorPosition;
        if (engine != null) {
          try {
            await engine.seek(saved);
            _log(
              'recovery: quiet seek retry ${track.source}:${track.id} at '
              '${saved.inMilliseconds} ms after buffering stall',
            );
          } catch (_) {
            // The recovery step below handles a failed seek.
          }
        }
        if (!_isCurrentLoad(token, track, queueIndex)) return;
        _scheduleBufferingGrace();
        return;
      }
      final reason = _bufferingReason ?? 'buffering stall';
      _bufferingReason = null;
      _streamInterrupted = true;
      await _recoverMidStream(reason);
    });
  }

  void _onEngineError(Object error) {
    _log('engine error: ${state.current?.source}:${state.current?.id}: $error');
    if (_loadingStream) return;
    if (!_playRequested && !state.playing) return;
    final track = state.current;
    if (track == null) return;
    if (_isFatalStreamError(error)) {
      _log('engine error: fatal ${track.source}:${track.id}: $error, skipping');
      _cancelBufferingGrace(resetRetry: true);
      unawaited(_markUnavailableAndNext(track));
      return;
    }
    final started =
        _hasStartedAudio ||
        _playingLogged ||
        state.position > const Duration(milliseconds: 800);
    // The stream broke: a later `completed` event must not count as a normal
    // track end, even when the position already passed 75%.
    _streamInterrupted = true;
    if (!started) {
      unawaited(_recoverMidStream('$error'));
      return;
    }
    // The track already produced audio. Let ExoPlayer rebuffer: only after a
    // grace period try one quiet seek back to the last audible position, and
    // only if that fails run the regular mid-stream recovery.
    _bufferingReason = '$error';
    if (_bufferingGraceTimer != null) return;
    final anchor = state.position > _lastAudiblePosition
        ? state.position
        : _lastAudiblePosition;
    _bufferingAnchorPosition = anchor;
    _scheduleBufferingGrace();
  }

  /// Warms the next queue track through the native player pipeline when the
  /// current track is 15 seconds away from its end.
  void _maybePreloadNext(Duration position) {
    if (!_playRequested || _loadingStream) return;
    final track = state.current;
    if (track == null) return;
    final total = state.duration ?? track.duration;
    if (total == null || total <= Duration.zero) return;
    final remaining = total - position;
    if (remaining > const Duration(seconds: 15)) return;
    final nextIndex = state.index + 1;
    if (nextIndex >= state.queue.length) return;
    final next = state.queue[nextIndex];
    final key = '${next.source}:${next.id}';
    if (_preloadedKey == key) return;
    _preloadedKey = key;
    unawaited(_preloadNextNative(next, key));
  }

  Future<void> _preloadNextNative(SourceTrack next, String key) async {
    await _wakeLock?.acquire();
    try {
      final resolved = await _resolveTrackStream(next);
      if (_preloadedKey != key) return;
      _preloadedNext = _PreloadedNext(key: key, stream: resolved);
      _engine?.preloadNext(resolved.uri);
      _log(
        'preload next: ${next.source}:${next.id} native from '
        '${resolved.source}',
      );
    } catch (error) {
      _log('preload next: ${next.source}:${next.id} failed: $error');
    } finally {
      await _wakeLock?.release();
    }
  }

  /// `true` when the current playback is a My Space wave with any filter on.
  ///
  /// Such a session is isolated from the taste profile: its tracks neither
  /// enter the recent history nor change artist/tag weights.
  bool get _isFilteredWave {
    if (!state.wave) return false;
    try {
      return ref.read(mySpaceProvider).hasActiveFilters;
    } catch (_) {
      return false;
    }
  }

  bool _isCurrentLoad(int token, SourceTrack track, int queueIndex) {
    if (token != _loadToken) return false;
    final pending = _pendingTrack;
    if (pending != null) {
      return _pendingIndex == queueIndex &&
          pending.source == track.source &&
          pending.id == track.id;
    }
    final current = state.current;
    if (current == null || state.index != queueIndex) return false;
    return current.source == track.source && current.id == track.id;
  }

  void _evictStreamCache(TrackRef trackRef) {
    try {
      ref.read(resolvedStreamCacheProvider).invalidate(trackRef);
    } catch (_) {
      // Cache is absent in isolated player tests.
    }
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
      final likeActive = state.liked && !state.disliked;
      final dislikeActive = state.disliked;
      handler?.playbackState.add(
        PlaybackState(
          controls: [
            MediaControl.custom(
              androidIcon: likeActive
                  ? 'drawable/ic_stat_like_filled'
                  : 'drawable/ic_stat_like',
              label: likeActive ? 'Unlike' : 'Like',
              name: mediaActionLike,
            ),
            MediaControl.skipToPrevious,
            MediaControl.play,
            MediaControl.pause,
            MediaControl.skipToNext,
            MediaControl.custom(
              androidIcon: dislikeActive
                  ? 'drawable/ic_stat_dislike_filled'
                  : 'drawable/ic_stat_dislike',
              label: dislikeActive ? 'Undislike' : 'Dislike',
              name: mediaActionDislike,
            ),
          ],
          systemActions: const {
            MediaAction.seek,
            MediaAction.skipToNext,
            MediaAction.skipToPrevious,
          },
          // Indexes into the native notification actions (custom like/dislike
          // controls are added as custom actions, not native actions).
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
    await engine.setVolume(_volume);
    _subscriptions
      ..add(
        engine.positionStream.listen((position) {
          if (position > Duration.zero) {
            _cancelStartWatchdog();
            if (position > const Duration(milliseconds: 800)) {
              _hasStartedAudio = true;
            }
            if (_playRequested && !_loadingStream) {
              _playingLogged = true;
              _hasStartedAudio = true;
              _consecutiveFailedTracks = 0;
              _lastNetworkSuccessAt = DateTime.now();
              if (state.connectionLost) {
                state = state.copyWith(connectionLost: false, clearError: true);
              }
            }
          }
          if (position > _lastAudiblePosition) {
            _lastAudiblePosition = position;
            if (_bufferingGraceTimer != null &&
                position > _bufferingAnchorPosition) {
              _cancelBufferingGrace(resetRetry: true);
            }
          }
          _listenTracker.onPosition(position, playing: state.playing);
          state = state.copyWith(position: position);
          _syncPlaybackState(position: position);
          _maybeStartPrefetch(position);
          _maybePreloadNext(position);
        }),
      )
      ..add(
        engine.durationStream.listen((duration) {
          _listenTracker.updateDuration(duration);
          state = state.copyWith(duration: duration);
        }),
      )
      ..add(
        engine.playingStream.listen((playing) {
          if (_loadingStream || !_playRequested) return;
          if (!playing && _suppressNativePause) return;
          state = state.copyWith(playing: playing);
          _syncPlaybackState(playing: playing);
          if (playing && !_loadingStream && _playRequested) {
            _consecutiveFailedTracks = 0;
            _hasStartedAudio = true;
            if (_bufferingGraceTimer != null) {
              _cancelBufferingGrace(resetRetry: true);
            }
            if (!_playingLogged && _trackWatch != null) {
              _playingLogged = true;
              _cancelStartWatchdog();
              final track = state.current;
              _log(
                'track start: ${track?.source}:${track?.id} playing in '
                '${_trackWatch!.elapsedMilliseconds} ms',
              );
            }
          }
        }),
      )
      ..add(
        engine.processingStateStream.listen((processing) {
          final wasBuffering = state.processing == ProcessingState.buffering;
          if (processing == ProcessingState.buffering &&
              !wasBuffering &&
              !state.pending &&
              _playingLogged &&
              state.current != null) {
            // Count only mid-track rebuffers, not the initial load.
            _bitratePolicy.noteRebuffer();
            _log(
              'bitrate: rebuffer on ${state.current!.source}:'
              '${state.current!.id} (low=${_bitratePolicy.lowWindowActive})',
            );
          }
          state = state.copyWith(processing: processing);
          _syncPlaybackState(processing: processing);
          if (processing == ProcessingState.ready &&
              _bufferingGraceTimer != null) {
            _cancelBufferingGrace(resetRetry: true);
          }
        }),
      )
      ..add(engine.completedStream.listen((_) => unawaited(_onCompleted())))
      ..add(engine.errorStream.listen(_onEngineError));
    return engine;
  }

  Future<void> _onCompleted() async {
    // A transition is already in flight: ignore a second completion event that
    // would reload or double-start the next track.
    if (state.pending) return;
    // A broken stream (engine error, HLS bridge end) must not look like a
    // natural end and must not count as completed75. One recovery of the same
    // track from another source, at the last position, is tried first.
    final brokenTrack = state.current;
    if (_streamInterrupted &&
        brokenTrack != null &&
        !_reachedTrackEnd(brokenTrack)) {
      _streamInterrupted = false;
      _log(
        'recovery: ${brokenTrack.source}:${brokenTrack.id} stream broke at '
        '${state.position.inSeconds}s, not a normal end',
      );
      await _recoverMidStream('stream broke', maxAttempts: 1);
      return;
    }
    _cancelBufferingGrace(resetRetry: true);
    final token = _loadToken;
    if (_handledCompletionToken == token) return;
    _handledCompletionToken = token;
    _autoTransition = true;
    _suppressNativePause = true;
    _nativePauseGuard?.cancel();
    _nativePauseGuard = Timer(const Duration(seconds: 1), () {
      _suppressNativePause = false;
    });
    _finishCurrentTrack(manualSkip: false);
    if (state.repeat == RepeatMode.one) {
      await _loadIndex(state.index);
      return;
    }
    if (state.sleepTimer == SleepTimer.endOfTrack) {
      _autoTransition = false;
      _cancelSleepTimer();
      await pause();
      state = state.copyWith(
        position: Duration.zero,
        sleepTimer: SleepTimer.off,
        clearSleepTimerRemaining: true,
      );
      return;
    }
    if (state.index + 1 < state.queue.length ||
        state.repeat == RepeatMode.all ||
        state.wave) {
      await next();
    } else {
      _autoTransition = false;
      state = state.copyWith(playing: false, position: Duration.zero);
      _syncPlaybackState(playing: false, position: Duration.zero);
    }
  }
}

/// Current playback state.
final playbackProvider = NotifierProvider<PlaybackController, PlaybackSnapshot>(
  PlaybackController.new,
);

final class _PreloadedNext {
  const _PreloadedNext({required this.key, required this.stream});

  final String key;
  final ResolvedStream stream;
}
