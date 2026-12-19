import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/media_handler.dart';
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
  bool _muted = false;
  Timer? _volumeSaveTimer;
  final ListenTracker _listenTracker = ListenTracker();
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _sleepTimer;
  Timer? _sleepTick;
  DateTime? _sleepEndsAt;
  Timer? _errorTimer;
  Timer? _startWatchdog;
  int _stallRetries = 0;
  Stopwatch? _trackWatch;
  bool _playingLogged = false;
  bool _loadingStream = false;
  bool _playRequested = false;

  /// Generation token for [_loadCurrent]. Every async step checks it so a
  /// slow load from a skipped track can never overwrite the active one.
  int _loadToken = 0;

  @override
  PlaybackSnapshot build() {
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
    _playRequested = resume;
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
  Future<void> previous() async {
    if (state.queue.isEmpty || state.index == 0) return;
    _finishCurrentTrack(manualSkip: true);
    state = state.copyWith(index: state.index - 1, position: Duration.zero);
    await _loadCurrent();
  }

  /// Clears the My Space wave and stops the sound.
  ///
  /// Used when the user changes a filter: the old queue must not keep playing
  /// while the new selection loads.
  Future<void> clearWaveQueue() async {
    if (!state.wave) return;
    _loadToken++;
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
      position: Duration.zero,
      processing: ProcessingState.idle,
      wave: true,
      clearError: true,
    );
  }

  /// Stops playback.
  Future<void> pause() async {
    // Flip the flag first: the button and the UI never lag behind the engine.
    _playRequested = false;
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
      state = state.copyWith(
        queue: List<SourceTrack>.unmodifiable(remaining),
        index: newIndex >= 0 ? newIndex : 0,
        position: Duration.zero,
        disliked: false,
        liked: false,
      );
      await _loadCurrent();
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
    _cancelSleepTimer();
    _volumeSaveTimer?.cancel();
    _volumeSaveTimer = null;
    _loadToken++;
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
    final token = ++_loadToken;
    final queueIndex = state.index;
    // A new track resets stale data: position, like flag and error.
    _cancelErrorTimer();
    _cancelStartWatchdog();
    _stallRetries = 0;
    _trackWatch = Stopwatch()..start();
    _playingLogged = false;
    _loadingStream = true;
    _playRequested = false;
    _log('track select: ${track.source}:${track.id} "${track.title}"');
    state = state.copyWith(
      processing: ProcessingState.loading,
      duration: track.duration,
      playing: false,
      position: Duration.zero,
      liked: false,
      disliked: false,
      clearError: true,
    );
    _listenTracker.startTrack(track, duration: track.duration);
    final engine = await _ensureEngine();
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    try {
      await engine.stop();
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      await _loadWithRetry(engine, track, token);
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _log(
        'track start: ${track.source}:${track.id} load done in '
        '${_trackWatch?.elapsedMilliseconds ?? 0} ms',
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
      state = state.copyWith(playing: true);
      _syncPlaybackState(playing: true);
      _armStartWatchdog(token, track, queueIndex);
      _prefetchNext();
    } catch (error) {
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _loadingStream = false;
      _playRequested = false;
      if (error is LoadCancelledException) {
        return;
      }
      _showError('$error');
      // Keep the failed track in the queue so lists and the wave never blink
      // or lose an entry; just move playback to the next track.
      if (state.index + 1 < state.queue.length) {
        state = state.copyWith(index: state.index + 1, position: Duration.zero);
        await _loadCurrent();
      } else {
        state = state.copyWith(playing: false);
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
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    ref.invalidate(recentHistoryProvider);
    await ref.read(queueRepositoryProvider).save(state.queue);
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    var liked = false;
    var disliked = false;
    try {
      liked = await ref.read(likesRepositoryProvider).isLiked(track.ref);
      disliked = await ref.read(dislikesRepositoryProvider).isDisliked(track);
    } catch (_) {
      // Repositories may be absent in isolated tests.
    }
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    state = state.copyWith(liked: liked && !disliked, disliked: disliked);
    _syncPlaybackState();
  }

  void _cancelStartWatchdog() {
    _startWatchdog?.cancel();
    _startWatchdog = null;
  }

  /// Starts the stall timer only after play was requested. It is cancelled on
  /// the first playing event or audible position update.
  void _armStartWatchdog(int token, SourceTrack track, int queueIndex) {
    _cancelStartWatchdog();
    _startWatchdog = Timer(NetworkLimits.startupWatchdog, () {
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
    if (_stallRetries >= 1) {
      _log('track stall: ${track.source}:${track.id} did not start, skipping');
      await _dropCurrentAndAdvance(token, track, queueIndex, 'Stream stalled');
      return;
    }
    _stallRetries++;
    _log(
      'track retry: ${track.source}:${track.id} after startup stall '
      '(${_trackWatch?.elapsedMilliseconds ?? 0} ms)',
    );
    _evictStreamCache(track.ref);
    _loadingStream = true;
    _playRequested = false;
    try {
      await engine.stop();
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      await _loadWithRetry(engine, track, token);
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _loadingStream = false;
      _playRequested = true;
      await engine.play();
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _log(
        'track start: ${track.source}:${track.id} play requested in '
        '${_trackWatch?.elapsedMilliseconds ?? 0} ms',
      );
      state = state.copyWith(playing: true);
      _syncPlaybackState(playing: true);
      _armStartWatchdog(token, track, queueIndex);
    } catch (error) {
      if (!_isCurrentLoad(token, track, queueIndex)) return;
      _loadingStream = false;
      _playRequested = false;
      if (error is LoadCancelledException) return;
      await _dropCurrentAndAdvance(token, track, queueIndex, '$error');
    }
  }

  Future<void> _dropCurrentAndAdvance(
    int token,
    SourceTrack track,
    int queueIndex,
    String reason,
  ) async {
    if (!_isCurrentLoad(token, track, queueIndex)) return;
    _loadingStream = false;
    _playRequested = false;
    _showError(reason);
    if (state.index + 1 < state.queue.length) {
      state = state.copyWith(index: state.index + 1, position: Duration.zero);
      await _loadCurrent();
    } else {
      state = state.copyWith(playing: false);
    }
  }

  bool _isCurrentLoad(int token, SourceTrack track, int queueIndex) {
    if (token != _loadToken) return false;
    final current = state.current;
    if (current == null || state.index != queueIndex) return false;
    return current.source == track.source && current.id == track.id;
  }

  /// Loads [track] once; on failure evicts the cached URL and retries fresh
  /// immediately so a stale resolved stream cannot cause a silent skip.
  Future<void> _loadWithRetry(
    AudioEngine engine,
    SourceTrack track,
    int token,
  ) async {
    try {
      await engine.load(track.ref).timeout(NetworkLimits.streamLoadTimeout);
    } catch (firstError) {
      if (token != _loadToken) return;
      _evictStreamCache(track.ref);
      _log(
        'track retry: ${track.source}:${track.id} after load failure: '
        '$firstError',
      );
      await engine.stop();
      if (token != _loadToken) return;
      await engine.load(track.ref).timeout(NetworkLimits.streamRetryTimeout);
    }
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
          if (position > Duration.zero) _cancelStartWatchdog();
          _listenTracker.onPosition(position, playing: state.playing);
          state = state.copyWith(position: position);
          _syncPlaybackState(position: position);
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
          state = state.copyWith(playing: playing);
          _syncPlaybackState(playing: playing);
          if (playing && !_playingLogged && _trackWatch != null) {
            _playingLogged = true;
            _cancelStartWatchdog();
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
    _finishCurrentTrack(manualSkip: false);
    if (state.repeat == RepeatMode.one) {
      await _loadCurrent();
      return;
    }
    if (state.sleepTimer == SleepTimer.endOfTrack) {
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
      state = state.copyWith(playing: false, position: Duration.zero);
    }
  }
}

/// Current playback state.
final playbackProvider = NotifierProvider<PlaybackController, PlaybackSnapshot>(
  PlaybackController.new,
);
