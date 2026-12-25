import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/domain/cold_start.dart';
import 'package:spacesound/features/my_space/domain/filter_adaptation.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/taste_profile.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/listen_tracker.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';

/// State of the My Space tab.
final class MySpaceState {
  /// Creates a state.
  const MySpaceState({
    this.mood = Mood.any,
    this.genre = '',
    this.vocal = VocalFilter.any,
    this.language = LanguageFilter.any,
    this.familiarity = Familiarity.balance,
    this.tracks = const <SourceTrack>[],
    this.loading = false,
    this.loadingMore = false,
    this.exhausted = false,
    this.error,
  });

  /// Selected mood.
  final Mood mood;

  /// Selected genre key (`''` means any genre).
  final String genre;

  /// Selected vocal character.
  final VocalFilter vocal;

  /// Selected language.
  final LanguageFilter language;

  /// Selected familiarity.
  final Familiarity familiarity;

  /// Recommended tracks, best first.
  final List<SourceTrack> tracks;

  /// First load in progress.
  final bool loading;

  /// Next page in progress.
  final bool loadingMore;

  /// No more new tracks for this mood.
  final bool exhausted;

  /// Last error text.
  final String? error;

  /// `true` when at least one filter differs from its default value.
  bool get hasActiveFilters =>
      mood != Mood.any ||
      genre.isNotEmpty ||
      vocal != VocalFilter.any ||
      language != LanguageFilter.any ||
      familiarity != Familiarity.balance;

  /// Copy with changed fields.
  MySpaceState copyWith({
    Mood? mood,
    String? genre,
    VocalFilter? vocal,
    LanguageFilter? language,
    Familiarity? familiarity,
    List<SourceTrack>? tracks,
    bool? loading,
    bool? loadingMore,
    bool? exhausted,
    String? error,
    bool clearError = false,
  }) => MySpaceState(
    mood: mood ?? this.mood,
    genre: genre ?? this.genre,
    vocal: vocal ?? this.vocal,
    language: language ?? this.language,
    familiarity: familiarity ?? this.familiarity,
    tracks: tracks ?? this.tracks,
    loading: loading ?? this.loading,
    loadingMore: loadingMore ?? this.loadingMore,
    exhausted: exhausted ?? this.exhausted,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Builds the endless recommendation queue for My Space (spec 8.3).
final class MySpaceController extends Notifier<MySpaceState> {
  static const int _pageSize = 20;
  static const int _seedLimit = 6;
  static const int _cycles = 5;
  static const int _ruStartupTracks = 13;
  static const double _ruStartupShare = 0.66;

  /// How long YouTube Music and Piped may hold the first wave. After this
  /// deadline the wave uses a fast open source (Deezer or RusMp3) at once.
  static const Duration _fastSourceDeadline = Duration(milliseconds: 1300);

  /// Tracks kept ready ahead of the current one. The same number the player
  /// uses for the sliding window.
  static const int _queueAhead = 5;
  bool _refillInFlight = false;

  final Set<String> _seen = <String>{};
  final Set<String> _sessionPlayed = <String>{};
  List<RecommendationSourceEntry> _sources = const [];
  String _sourceSignature = '';
  RecommendationSourceEntry? _activeSource;
  final List<SourceTrack> _seedTracks = <SourceTrack>[];
  bool _likedHasInstrumental = false;

  /// Candidate pool scored and waiting to enter the feed.
  final List<_Candidate> _buffer = <_Candidate>[];

  /// Tracks accepted into this wave, used for fuzzy duplicate checks.
  final List<SourceTrack> _accepted = <SourceTrack>[];

  /// Tracks already played or in the live queue, taken from history.
  final List<SourceTrack> _externalTracks = <SourceTrack>[];

  /// Tracks already emitted into the wave, so a duplicate never follows.
  final List<SourceTrack> _emittedTracks = <SourceTrack>[];

  /// Artist keys of the last emitted tracks, for the diversity cap.
  final List<String> _recentArtists = <String>[];
  final Map<String, int> _emittedArtistCounts = <String, int>{};
  final Map<String, int> _batchArtistCounts = <String, int>{};
  int _batchEmitted = 0;
  int _emittedCount = 0;
  int _emittedRussianCount = 0;
  bool _ruStartupPriority = false;
  int _expansions = 0;

  /// How many times a normalized title already entered this wave. Re-uploads
  /// of the same song lose points and stop after two copies.
  final Map<String, int> _titleCounts = <String, int>{};

  /// Current search queries (for tests and debugging).
  List<String> get currentQueries => List<String>.unmodifiable(_queries);

  /// Filter-adapted queries actually sent to the active source.
  List<String> get executedQueries =>
      List<String>.unmodifiable(_executedQueries);

  /// Recommendation source currently feeding the wave, when selected.
  ///
  /// A wave never mixes sources: once a service responds it stays the only
  /// source for that wave until it actually fails or the filters reset it.
  RecommendationSourceKind? get activeRecommendationSource =>
      _activeSource?.kind;
  List<String> _queries = const <String>[];
  final List<String> _executedQueries = <String>[];
  int _cursor = 0;
  Set<String> _likedArtists = <String>{};
  Set<String> _historyArtists = <String>{};
  Set<String> _likedTitles = <String>{};
  Map<String, DateTime> _likedDates = <String, DateTime>{};
  Set<String> _favoriteGenres = <String>{};
  int _likesCount = 0;
  int _totalSignals = 0;
  double _coldStartWeight = 1.0;

  /// Disliked tracks from the local database and the current session.
  final Set<String> _dislikedFingerprints = <String>{};
  final Set<String> _dislikedIds = <String>{};
  final Set<String> _dislikedArtists = <String>{};
  final List<SourceTrack> _dislikedTracks = <SourceTrack>[];

  /// Rebuild token: a newer like/dislike/listen action invalidates older
  /// tail rebuilds, so stale network results never overwrite the queue.
  int _tailToken = 0;
  Future<void> _tailChain = Future<void>.value();

  /// Short pause before the network work starts, so fast chip taps cost one
  /// request instead of many.
  static const Duration _restartDelay = Duration(milliseconds: 250);

  Timer? _restartTimer;
  Completer<void>? _restartDone;
  int _generation = 0;
  bool _pageInFlight = false;

  /// The single page request currently in flight. Repeating [loadMore] while
  /// it runs returns the same future instead of dropping the caller.
  Future<void>? _inFlightLoadMore;

  /// Deadline for slow recommendation sources during the first page load.
  DateTime? _slowSourceDeadline;

  bool _isSlowSource(RecommendationSourceKind kind) =>
      kind == RecommendationSourceKind.youtubeMusic ||
      kind == RecommendationSourceKind.piped;

  /// Time left for YouTube Music / Piped before the fast fallback takes over.
  Duration? _remainingSlowBudget() {
    final deadline = _slowSourceDeadline;
    if (deadline == null) return _fastSourceDeadline;
    final left = deadline.difference(DateTime.now());
    return left > Duration.zero ? left : null;
  }

  @override
  MySpaceState build() {
    // Keep the generated picks and the wave queue alive when the user opens
    // the full-screen player, lyrics or other screens. Only an explicit
    // filter change or a like/dislike may regenerate them.
    ref.keepAlive();
    ref.onDispose(() {
      _restartTimer?.cancel();
      final done = _restartDone;
      if (done != null && !done.isCompleted) done.complete();
    });
    return const MySpaceState();
  }

  /// Appends [missing] fresh wave tracks to the live queue.
  Future<void> refillQueue(int missing) async {
    if (_refillInFlight) return;
    _refillInFlight = true;
    try {
      final fresh = await upcoming(count: missing.clamp(1, _queueAhead));
      if (fresh.isEmpty) {
        _logDebug('refill: no fresh tracks for missing=$missing');
        return;
      }
      ref.read(playbackProvider.notifier).appendToQueue(fresh);
      _logDebug('refill: appended ${fresh.length} tracks for missing=$missing');
    } catch (error) {
      // A network error must not break playback.
      _logWarning('refill failed: $error');
    } finally {
      _refillInFlight = false;
    }
  }

  /// Switches the mood and starts the new wave.
  Future<void> setMood(Mood mood) {
    if (mood == state.mood) return Future<void>.value();
    return setFilters(mood: mood);
  }

  /// Updates the selected filter at once and restarts the wave in background.
  ///
  /// The chip repaints on the same frame: no network wait in the tap handler.
  /// The old wave is cleared and the new one auto-plays after a 250 ms debounce,
  /// so a burst of taps sends only one search.
  Future<void> setFilters({
    Mood? mood,
    String? genre,
    VocalFilter? vocal,
    LanguageFilter? language,
    Familiarity? familiarity,
  }) {
    state = MySpaceState(
      mood: mood ?? state.mood,
      genre: genre ?? state.genre,
      vocal: vocal ?? state.vocal,
      language: language ?? state.language,
      familiarity: familiarity ?? state.familiarity,
      loading: true,
    );
    _reset();

    // A newer tap wins: finish the old waiter and cancel its pending restart.
    _restartTimer?.cancel();
    final previous = _restartDone;
    if (previous != null && !previous.isCompleted) previous.complete();
    final done = Completer<void>();
    _restartDone = done;
    final generation = ++_generation;
    _restartTimer = Timer(_restartDelay, () {
      unawaited(_restartWave(generation, done));
    });
    return done.future;
  }

  /// Loads the recommendation sources for the current settings.
  ///
  /// Source availability is cached by the adaptive scorer. Re-reading the
  /// provider only when the availability mask changes keeps a cached
  /// "YouTube Music is down" state instant: My Space never waits for a fresh
  /// YouTube timeout before selecting the best live fallback.
  Future<List<RecommendationSourceEntry>> _ensureSources() async {
    AdaptiveScorerState scorer;
    try {
      scorer = ref.read(adaptiveSourceScorerProvider);
    } catch (_) {
      // Isolated controller tests may not override the settings/scorer stack.
      scorer = const AdaptiveScorerState();
    }
    SourcePriority priority;
    try {
      priority = ref.read(settingsProvider).sourcePriority;
    } catch (_) {
      priority = SourcePriority.auto;
    }
    final signature = <String>[
      priority.name,
      '${scorer.lastChecked?.millisecondsSinceEpoch ?? 0}',
      for (final kind in RecommendationSourceKind.values)
        scorer.isAvailable(adaptiveKindForRecommendationSource(kind))
            ? '1'
            : '0',
    ].join('|');
    if (_sources.isEmpty || signature != _sourceSignature) {
      final loaded = await ref.read(recommendationSourcesProvider.future);
      // RusMp3 and open MP3 mirrors must never generate recommendation lists,
      // not even as a fallback. Filtering here protects against an override or
      // a stale provider list supplying one.
      _sources = loaded.entries
          .where((entry) => entry.kind != RecommendationSourceKind.rusmp3)
          .toList(growable: false);
      _sourceSignature = signature;
      // A pinned source that just went down (or was filtered out by the
      // cache) must not block the cascade.
      final active = _activeSource;
      if (active != null &&
          !_sources.any((entry) => entry.kind == active.kind)) {
        _activeSource = null;
      }
    }
    return _sources;
  }

  /// Clears the old queue, loads a new selection and starts playback.
  Future<void> _restartWave(int generation, Completer<void> done) async {
    try {
      // Let an earlier request finish first, so state updates do not interleave.
      await _waitForIdle();
      if (generation != _generation) return;
      await ref.read(playbackProvider.notifier).clearWaveQueue();
      if (generation != _generation) return;
      await loadMore();
      if (generation != _generation) return;
      final tracks = state.tracks;
      if (tracks.isEmpty) return;
      final playback = ref.read(playbackProvider.notifier);
      await playback.playAll(tracks, index: 0, wave: true);
      // A filter change must start the music as soon as the first track is
      // ready; never leave the player paused after the wave restarts.
      if (generation == _generation &&
          ref.read(playbackProvider).current != null &&
          !ref.read(playbackProvider).playing) {
        await playback.togglePlay();
      }
    } catch (error) {
      _logWarning('wave restart failed: $error');
      if (generation == _generation) {
        state = state.copyWith(loading: false, error: '$error');
      }
    } finally {
      if (generation == _generation) {
        if (!done.isCompleted) done.complete();
      }
    }
  }

  /// Waits for an in-flight page, up to a few seconds.
  ///
  /// The fresh `loading` flag is not a page in flight, so it must be ignored;
  /// otherwise every filter tap would wait for its own timeout.
  Future<void> _waitForIdle() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (_pageInFlight && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Loads the next page.
  ///
  /// A call while a page is already loading returns the same future, so a
  /// planet tap during the background first load waits for it and starts
  /// playback instead of dropping the request.
  Future<void> loadMore() {
    final running = _inFlightLoadMore;
    if (running != null) return running;
    if (state.exhausted) return Future<void>.value();
    late Future<void> tracked;
    tracked = _loadMorePage().whenComplete(() {
      if (identical(_inFlightLoadMore, tracked)) _inFlightLoadMore = null;
    });
    _inFlightLoadMore = tracked;
    return tracked;
  }

  Future<void> _loadMorePage() async {
    _pageInFlight = true;
    final firstPage = state.tracks.isEmpty || state.loading;
    if (firstPage) {
      _slowSourceDeadline = DateTime.now().add(_fastSourceDeadline);
    }
    state = firstPage
        ? state.copyWith(loading: true, clearError: true)
        : state.copyWith(loadingMore: true, clearError: true);

    try {
      final sources = await _ensureSources();
      if (sources.isEmpty) {
        throw StateError('No recommendation source available');
      }
      if (_queries.isEmpty) await _buildPlan();
      if (_hasUnusedSeeds) await _consumeSeedTracks();
      final selected = <SourceTrack>[];
      var attempts = 0;
      while (selected.length < 12 && attempts < 32) {
        attempts++;
        if (_hasUnusedSeeds) await _consumeSeedTracks();
        final before = selected.length;
        selected.addAll(_takeDiverse(12 - selected.length));
        if (selected.length >= 12) break;
        if (_isDone) {
          if (_buffer.isNotEmpty) {
            // The buffer holds tracks blocked by the diversity cap. Keep them
            // for the next wave; do not insert a random track now.
            break;
          }
          if (!_expandStrictQueries()) break;
          continue;
        }
        await _fetchPage(sources);
        _cursor++;
        if (selected.length == before && _isDone && _buffer.isEmpty) {
          if (!_expandStrictQueries()) break;
        }
      }
      if (selected.length < 12) {
        selected.addAll(_takeDiverse(12 - selected.length));
      }
      final tracks = [if (!firstPage) ...state.tracks, ...selected];
      state = state.copyWith(
        tracks: List<SourceTrack>.unmodifiable(tracks),
        loading: false,
        loadingMore: false,
        exhausted: _isDone && selected.isEmpty && _buffer.isEmpty,
        clearError: true,
      );
    } catch (error) {
      _logWarning('loadMore failed: $error');
      state = state.copyWith(
        loading: false,
        loadingMore: false,
        error: '$error',
      );
    } finally {
      _pageInFlight = false;
      if (firstPage) _slowSourceDeadline = null;
    }
  }

  /// Returns up to [count] new tracks from the current wave plan.
  ///
  /// The queue uses this to keep only a few tracks ahead of the current one.
  Future<List<SourceTrack>> upcoming({int count = 2}) async {
    final sources = await _ensureSources();
    if (sources.isEmpty) return const <SourceTrack>[];
    if (_queries.isEmpty) await _buildPlan();
    if (_hasUnusedSeeds) await _consumeSeedTracks();
    final out = <SourceTrack>[];
    var attempts = 0;
    while (out.length < count && attempts < 24) {
      attempts++;
      if (_hasUnusedSeeds) await _consumeSeedTracks();
      final before = out.length;
      out.addAll(_takeDiverse(count - out.length));
      if (out.length >= count) break;
      if (_isDone) {
        if (!_expandStrictQueries()) break;
        if (out.length == before && _buffer.isNotEmpty) break;
        continue;
      }
      await _fetchPage(sources);
      _cursor++;
    }
    if (out.length < count) out.addAll(_takeDiverse(count - out.length));
    return out.take(count).toList(growable: false);
  }

  /// Rebuilds the next few wave tracks after a fresh like.
  ///
  /// The current track and the played history stay untouched.
  Future<void> refreshUpcoming({int count = 5, bool keepNext = false}) async {
    final playback = ref.read(playbackProvider);
    if (!playback.wave || playback.current == null) return;
    try {
      await _buildPlan();
      final next = await upcoming(count: count);
      ref
          .read(playbackProvider.notifier)
          .replaceUpcoming(next, keepNext: keepNext);
    } catch (error) {
      // A network error must not replace the queue or surface as a crash.
      _logWarning('refreshUpcoming failed: $error');
    }
  }

  /// Updates seeds and weights after the user likes or unlikes [track].
  ///
  /// The current track keeps playing; the wave tail is rebuilt in background.
  Future<void> handleLike(SourceTrack track, {required bool liked}) async {
    final artistKeys = _artistKeysOf(track.artist);
    final primaryKey = primaryArtistKey(track.artist);
    // A like inside a filtered wave still saves the track to Favorites (the
    // repository does that), but it must not teach the standard wave unless
    // the track is a normal song from a non-Sleep filter.
    final isolated = _isFilteredWave;
    final seedAllowed =
        !isolated || (state.mood != Mood.sleep && !isBackgroundTrack(track));
    if (liked) {
      if (seedAllowed) {
        _likedArtists
          ..addAll(artistKeys)
          ..add(primaryKey);
        _likedTitles.add(normalizeText(track.title));
      }
      if (!isolated) {
        _taste.addArtist(track.artist, 6);
        _taste.addTags(track, 3);
      }
    } else {
      _likedArtists
        ..removeAll(artistKeys)
        ..remove(primaryKey);
      _likedTitles.remove(normalizeText(track.title));
      if (!isolated) {
        _taste.addArtist(track.artist, -4);
        _taste.addTags(track, -2);
      }
    }
    if (isolated) {
      _logDebug(
        'like update isolated: "${track.title}" — ${track.artist} '
        'mood=${state.mood.name} seedAllowed=$seedAllowed',
      );
    }
    _rescoreBuffer();
    _logDebug('like update: "${track.title}" — ${track.artist} liked=$liked');
    await requestTailRebuild(reason: liked ? 'like' : 'unlike');
  }

  /// Words that mark a soundscape or background recording.
  static const List<String> _backgroundWords = <String>[
    'rain',
    'noise',
    'sleep',
    'ambient',
    'asmr',
    'ocean',
    'waves',
    'thunder',
    'storm',
    'fireplace',
    'nature sounds',
    'soundscape',
    'lullaby',
    'meditation',
    'дождь',
    'шум',
    'сон',
    'волны',
    'гроза',
    'камин',
    'природа',
    'релакс',
    'колыбельная',
    'медитац',
  ];

  /// `true` when the current playback is a My Space wave with any filter on.
  ///
  /// Such plays must not change the taste profile: a Sleep or mood wave is a
  /// separate listening session, not a signal about the user's music taste.
  bool get _isFilteredWave {
    if (!state.hasActiveFilters) return false;
    try {
      return ref.read(playbackProvider).wave;
    } catch (_) {
      return false;
    }
  }

  /// `true` for long or soundscape tracks: noise, rain, ambient, 8 minutes
  /// and more. Such a track is never a seed for the standard wave.
  static bool isBackgroundTrack(SourceTrack track) {
    final duration = track.duration;
    if (duration != null && duration >= const Duration(minutes: 8)) {
      return true;
    }
    return looksLikeBackgroundText(
      [track.title, track.artist, track.genre ?? '', ...track.tags].join(' '),
    );
  }

  /// `true` when the text names rain, noise, sleep or another soundscape.
  static bool looksLikeBackgroundText(String text) {
    final lower = text.toLowerCase();
    return _backgroundWords.any(lower.contains);
  }

  /// Applies an explicit like of an artist page to the recommendations.
  Future<void> handleArtistLike(String artist, {required bool liked}) async {
    final keys = _artistKeysOf(artist);
    if (keys.isEmpty) return;
    if (liked) {
      _likedArtists.addAll(keys);
      _dislikedArtists.removeAll(keys);
      _taste.addArtist(artist, 10);
    } else {
      _likedArtists.removeAll(keys);
      _taste.addArtist(artist, -6);
    }
    _rescoreBuffer();
    _logDebug('artist like update: "$artist" liked=$liked');
    await requestTailRebuild(reason: liked ? 'artist-like' : 'artist-unlike');
  }

  /// Applies an explicit dislike of an artist page: all tracks of that
  /// artist are excluded from the wave at once.
  Future<void> handleArtistDislike(
    String artist, {
    required bool disliked,
  }) async {
    final keys = _artistKeysOf(artist);
    if (keys.isEmpty) return;
    if (disliked) {
      _dislikedArtists.addAll(keys);
      _likedArtists.removeAll(keys);
      _taste.addArtist(artist, -60);
      bool blocked(SourceTrack track) => _isArtistBlocked(track.artist);
      _buffer.removeWhere((candidate) => blocked(candidate.track));
      _accepted.removeWhere(blocked);
      _seedTracks.removeWhere(blocked);
      state = state.copyWith(
        tracks: List<SourceTrack>.unmodifiable(
          state.tracks.where((t) => !blocked(t)).toList(),
        ),
      );
      try {
        for (final key in keys) {
          ref.read(playbackProvider.notifier).removeUpcomingByArtist(key);
        }
      } catch (_) {
        // Playback may be unavailable in isolated tests.
      }
    } else {
      _dislikedArtists.removeAll(keys);
      _taste.addArtist(artist, 8);
    }
    _rescoreBuffer();
    _logDebug('artist dislike update: "$artist" disliked=$disliked');
    await requestTailRebuild(
      reason: disliked ? 'artist-dislike' : 'artist-undislike',
      keepNext: !disliked,
    );
  }

  /// Refreshes the dislike state from the database after a dislike is removed
  /// in the settings or browser list.
  Future<void> handleDislikeRemoved(SourceTrack track) async {
    await _reloadDislikes();
    _rescoreBuffer();
    _logDebug('undislike: "${track.title}" — ${track.artist}');
    await requestTailRebuild(reason: 'undislike');
  }

  /// Applies a dislike: the track and its reuploads never enter the wave, and
  /// the artist/tags lose weight in the session and in the taste profile.
  Future<void> handleDislike(SourceTrack track) async {
    final primaryArtist = primaryArtistKey(track.artist);
    _dislikedFingerprints.addAll(trackFingerprints(track));
    _dislikedIds.add('${track.source}:${track.id}');
    if (primaryArtist.isNotEmpty) _dislikedArtists.add(primaryArtist);
    _dislikedTracks.add(track);
    _removeDislikedFromPool(track);
    // A first dislike puts the artist at -30, repeated dislikes push further.
    final taste = _taste;
    final old = taste.artistWeight(track.artist);
    final delta = old <= -25 ? -25 : -(old + 30);
    taste.addArtist(track.artist, delta);
    taste.addTags(track, -8);
    _rescoreBuffer();
    _logDebug(
      'dislike: "${track.title}" — ${track.artist} '
      'artistBias=${taste.artistWeight(track.artist)} '
      'fingerprint=${trackFingerprint(track)}',
    );
    // Remove the recording and every other track by the same primary artist
    // from the visible wave, the live queue tail and the buffer.
    state = state.copyWith(
      tracks: List<SourceTrack>.unmodifiable(
        state.tracks
            .where((t) => !_matchesDislikedArtist(t, primaryArtist))
            .toList(),
      ),
    );
    try {
      ref.read(playbackProvider.notifier).removeUpcomingByArtist(primaryArtist);
    } catch (_) {
      // Playback may be unavailable in isolated My Space tests.
    }
    await requestTailRebuild(reason: 'dislike', keepNext: false);
  }

  /// Applies a graded listening signal from the player.
  void handleListenSignal(
    SourceTrack track,
    ListenSignal signal, {
    bool spamGuard = false,
  }) {
    // Taste profile isolation: a play from a filtered My Space wave changes
    // nothing in the standard profile — no artist or tag weights, no tail
    // rebuild. The wave keeps its own session history for de-duplication.
    if (_isFilteredWave) {
      _logDebug(
        'listen isolated: "${track.title}" — ${track.artist} '
        'signal=${signal.name} mood=${state.mood.name}',
      );
      return;
    }
    if (signal == ListenSignal.quickSkip) {
      _logDebug('listen: quick skip "${track.title}" — ${track.artist}');
      return;
    }
    if (spamGuard && signal == ListenSignal.dislike25) {
      _logDebug(
        'listen: skip-spam guard suppresses 25% penalty for '
        '"${track.title}" — ${track.artist}',
      );
      return;
    }
    switch (signal) {
      case ListenSignal.dislike25:
        _taste.addArtist(track.artist, -6);
        _taste.addTags(track, -3);
        _logDebug('listen: 25% penalty "${track.title}" — ${track.artist}');
        _rescoreBuffer();
        unawaited(requestTailRebuild(reason: 'listen25'));
      case ListenSignal.completed75:
        _taste.addArtist(track.artist, 8);
        _taste.addTags(track, 4);
        _logDebug('listen: 75%+ bonus "${track.title}" — ${track.artist}');
        _rescoreBuffer();
        unawaited(requestTailRebuild(reason: 'listen75'));
      case ListenSignal.neutral:
      case ListenSignal.quickSkip:
        break;
    }
  }

  TasteStore get _taste {
    try {
      return ref.read(tasteStoreProvider);
    } catch (_) {
      return _fallbackTaste ??= TasteStore();
    }
  }

  TasteStore? _fallbackTaste;

  /// Recomputes buffered candidate scores from the current taste weights.
  void _rescoreBuffer() {
    if (_buffer.isEmpty) return;
    final taste = _taste;
    for (final candidate in _buffer) {
      final bias =
          taste.artistWeight(candidate.track.artist) +
          taste.tagBiasFor(candidate.track);
      candidate.score += bias - candidate.tasteBias;
      candidate.tasteBias = bias;
    }
    _buffer.sort((a, b) => b.score.compareTo(a.score));
  }

  /// Drops [track], its reuploads and every track by the same disliked artist
  /// from the buffer, accepted list and seed list.
  void _removeDislikedFromPool(SourceTrack track) {
    final artist = primaryArtistKey(track.artist);
    bool matches(SourceTrack candidate) =>
        _sameRecording(candidate, track) ||
        _matchesDislikedArtist(candidate, artist) ||
        _isArtistBlocked(candidate.artist);
    _buffer.removeWhere((candidate) => matches(candidate.track));
    _accepted.removeWhere(matches);
    _seedTracks.removeWhere(matches);
  }

  /// Normalised keys of a credit line: every co-artist plus the full line.
  Set<String> _artistKeysOf(String artist) {
    final keys = <String>{
      normalizeText(artist),
      for (final part in splitArtists(artist)) normalizeText(part),
    };
    keys.remove('');
    return keys;
  }

  bool _isArtistLiked(String artist) {
    if (_likedArtists.isEmpty) return false;
    final keys = _artistKeysOf(artist);
    keys.add(primaryArtistKey(artist));
    return keys.any(_likedArtists.contains);
  }

  bool _isHistoryArtist(String artist) {
    if (_historyArtists.isEmpty) return false;
    final keys = _artistKeysOf(artist);
    keys.add(primaryArtistKey(artist));
    return keys.any(_historyArtists.contains);
  }

  bool _isArtistBlocked(String artist) {
    if (_dislikedArtists.isEmpty) return false;
    final keys = _artistKeysOf(artist);
    keys.add(primaryArtistKey(artist));
    return keys.any(_dislikedArtists.contains);
  }

  bool _matchesDislikedArtist(SourceTrack track, String primaryArtist) {
    if (_isArtistBlocked(track.artist)) return true;
    if (primaryArtist.isEmpty) return false;
    return primaryArtistKey(track.artist) == primaryArtist;
  }

  bool _sameRecording(SourceTrack a, SourceTrack b) {
    if (a.source == b.source && a.id == b.id) return true;
    return areLikelySameTrack(a, b);
  }

  bool _isDislikedTrack(SourceTrack track) {
    if (_dislikedIds.contains('${track.source}:${track.id}')) return true;
    if (_isArtistBlocked(track.artist)) return true;
    final fingerprints = trackFingerprints(track);
    for (final fingerprint in fingerprints) {
      if (_dislikedFingerprints.contains(fingerprint)) return true;
    }
    for (final disliked in _dislikedTracks) {
      if (areLikelySameTrack(disliked, track)) return true;
    }
    return false;
  }

  /// Rebuilds the wave tail after a like, dislike or listening signal.
  ///
  /// Only the current track and (when ready) the pre-resolved next track are
  /// kept; everything after them is replaced. The token makes sure a slow
  /// older request cannot overwrite a newer state.
  Future<void> requestTailRebuild({String reason = '', bool keepNext = true}) {
    final playback = ref.read(playbackProvider);
    if (!playback.wave || playback.current == null) {
      return Future<void>.value();
    }
    final token = ++_tailToken;
    final done = Completer<void>();
    _tailChain = _tailChain.then((_) async {
      try {
        if (token != _tailToken) return;
        await _rebuildTail(token, reason: reason, keepNext: keepNext);
      } catch (error) {
        _logWarning('tail rebuild ($reason) failed: $error');
      } finally {
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  Future<void> _rebuildTail(
    int token, {
    required String reason,
    required bool keepNext,
  }) async {
    if (token != _tailToken) return;
    // A fresh plan picks up the new like/dislike state from the database.
    await _buildPlan();
    if (token != _tailToken) return;
    final playback = ref.read(playbackProvider);
    if (!playback.wave || playback.current == null) return;
    final hasNext = playback.index + 1 < playback.queue.length;
    final keptNext = keepNext && hasNext;
    final ahead = keptNext ? _queueAhead - 1 : _queueAhead;
    // Snapshot the buffer: a stale rebuild must not keep tracks that its
    // own fetch added to the shared buffer.
    final bufferBefore = List<_Candidate>.of(_buffer);
    final fresh = await upcoming(count: ahead);
    if (token != _tailToken) {
      final beforeKeys = bufferBefore.map((c) => trackKey(c.track)).toSet();
      _buffer.removeWhere(
        (candidate) => !beforeKeys.contains(trackKey(candidate.track)),
      );
      _logDebug('tail rebuild ($reason): stale result dropped');
      return;
    }
    ref
        .read(playbackProvider.notifier)
        .replaceUpcoming(fresh, keepNext: keptNext);
    _logDebug(
      'tail rebuild ($reason): keptNext=$keptNext fresh=${fresh.length}',
    );
    // Pull extra similar candidates into the buffer in the background.
    unawaited(_prefetchCandidates(token, reason));
  }

  Future<void> _prefetchCandidates(int token, String reason) async {
    if (token != _tailToken || _pageInFlight) return;
    if (_buffer.length >= _queueAhead * 2) return;
    try {
      final sources = await _ensureSources();
      if (sources.isEmpty || token != _tailToken) return;
      await _fetchPage(sources);
      if (token != _tailToken) return;
      _cursor++;
      _logDebug('prefetch candidates ($reason): buffer=${_buffer.length}');
    } catch (error) {
      _logWarning('prefetch candidates failed: $error');
    }
  }

  bool get _isDone => _cursor >= _queries.length * _cycles;

  bool get _hasUnusedSeeds => _seedTracks.isNotEmpty;

  /// Widens the query list when strict filters (mood + language + vocal +
  /// favorites) exhaust the first plan. The hard filters stay the same.
  bool _expandStrictQueries() {
    if (_expansions >= 2 || _queries.isEmpty) return false;
    _expansions++;
    final oldLength = _queries.length;
    final extra = <String>[];
    for (final query in _queries.take(10)) {
      if (state.mood != Mood.any) extra.add('$query ${state.mood.genre}');
      extra.add('$query mix');
    }
    final seen = _queries.map((query) => query.toLowerCase()).toSet();
    final additions = <String>[
      for (final query in extra)
        if (query.trim().isNotEmpty && seen.add(query.toLowerCase())) query,
    ];
    if (additions.isEmpty) return false;
    _queries = [..._queries, ...additions];
    // Continue at the first appended query instead of re-reading old offsets.
    _cursor = oldLength;
    _logDebug(
      'plan expanded: +${additions.length} queries (expansion $_expansions)',
    );
    return true;
  }

  /// Moves cold-start chart tracks into the buffer once.
  Future<int> _consumeSeedTracks() async {
    if (_seedTracks.isEmpty) return 0;
    final seeds = List<SourceTrack>.from(_seedTracks);
    _seedTracks.clear();
    return _addScored(
      seeds,
      // The cold-start charts are loaded from the RU chart first.
      russianContext: state.language == LanguageFilter.ru,
    );
  }

  /// Filters, deduplicates and scores [found] tracks into the buffer.
  Future<int> _addScored(
    List<SourceTrack> found, {
    bool russianContext = false,
    bool fromRadio = false,
  }) async {
    final activeGenres = <String>{
      ..._favoriteGenres,
      if (state.genre.isNotEmpty) state.genre,
    };
    final localeRussian = _preferredRuLocale();
    final eligible = <SourceTrack>[];
    for (final track in found) {
      if (!passesWaveFilters(
        track,
        mood: state.mood,
        vocal: state.vocal,
        language: state.language,
        russianContext: russianContext,
        localeRussian: localeRussian,
        genre: state.genre,
      )) {
        _logDebug(
          'reject filter: "${track.title}" — ${track.artist} '
          '(mood=${state.mood.name}, genre=${state.genre}, '
          'vocal=${state.vocal.name}, language=${state.language.name})',
        );
        continue;
      }
      final known =
          _isArtistLiked(track.artist) || _isHistoryArtist(track.artist);
      // Favorites: only liked and recent artists. Discover: no familiar names.
      if (state.familiarity == Familiarity.favorites &&
          (_likedArtists.isNotEmpty || _historyArtists.isNotEmpty) &&
          !known) {
        _logDebug(
          'reject familiarity=favorites: "${track.title}" — ${track.artist}',
        );
        continue;
      }
      if (state.familiarity == Familiarity.discover && known) {
        _logDebug(
          'reject familiarity=discover: "${track.title}" — ${track.artist}',
        );
        continue;
      }
      if (_isDislikedTrack(track)) {
        _logDebug(
          'reject dislike: "${track.title}" — ${track.artist} '
          '(fingerprint=${trackFingerprint(track)})',
        );
        continue;
      }
      final key = trackKey(track);
      if (_seen.contains(key) || _sessionPlayed.contains(key)) continue;
      eligible.add(track);
    }
    if (eligible.isEmpty) return 0;

    // Keep an official release ahead of its reuploads in the same batch.
    eligible.sort((a, b) {
      final officialA = isOfficialRelease(a) ? 1 : 0;
      final officialB = isOfficialRelease(b) ? 1 : 0;
      return officialB.compareTo(officialA);
    });

    // Metadata improves scoring but must never delay adding tracks or start
    // of playback: read cached matches synchronously and warm missing ones
    // in the background for the next refill.
    final metadata = <String, ReleaseMatch?>{};
    final metadataClient = _releaseMetadataClient();
    if (metadataClient != null) {
      for (final track in eligible.take(16)) {
        final key = '${track.source}:${track.id}';
        final cached = metadataClient.checkCache(track);
        metadata[key] = cached.match;
        if (cached.hit) continue;
        unawaited(
          metadataClient
              .lookup(track)
              .timeout(const Duration(seconds: 3), onTimeout: () => null)
              .then((match) {
                if (match != null) _applyHdArtwork(track, match);
                return match;
              })
              .catchError((Object error) {
                _logDebug('metadata lookup failed: $error');
                return null;
              }),
        );
      }
    }

    final scored = <_Candidate>[];
    final startupRu = _ruStartupPriority && _emittedCount < _ruStartupTracks;
    final allowRemixes = state.vocal == VocalFilter.remix;
    final hasTasteSeed =
        _likedArtists.isNotEmpty ||
        _historyArtists.isNotEmpty ||
        activeGenres.isNotEmpty ||
        _likesCount > 0 ||
        _taste.artistWeights.isNotEmpty ||
        _taste.tagWeights.isNotEmpty;
    for (final track in eligible) {
      final duplicate = _duplicateOf(track);
      if (duplicate != null) {
        final newOfficial = isOfficialRelease(track);
        final oldOfficial = isOfficialRelease(duplicate);
        final oldEmitted =
            _emittedTracks.contains(duplicate) ||
            _emittedTracks.any(
              (emitted) =>
                  emitted.source == duplicate.source &&
                  emitted.id == duplicate.id,
            );
        if (newOfficial && !oldOfficial && !oldEmitted) {
          // Replace an already buffered reupload with the official release.
          _accepted.remove(duplicate);
          _buffer.removeWhere(
            (candidate) =>
                candidate.track.source == duplicate.source &&
                candidate.track.id == duplicate.id,
          );
          _logDebug(
            'dedup: official "${track.title}" replaces reupload '
            '"${duplicate.title}" (${duplicate.source}:${duplicate.id})',
          );
        } else {
          _logDebug(
            'dedup: reject "${track.title}" — ${track.artist} '
            '(same track as "${duplicate.title}" — ${duplicate.artist}, '
            'official=$newOfficial/$oldOfficial)',
          );
          continue;
        }
      }
      final titleKey = normalizeText(track.title);
      final duplicateCount = _titleCounts[titleKey] ?? 0;
      if (duplicateCount >= 2 && !isOfficialRelease(track)) {
        _logDebug(
          'dedup: reject third copy "${track.title}" — ${track.artist}',
        );
        continue;
      }
      final match = metadata['${track.source}:${track.id}'];
      final russianCandidate = isRussianTrack(
        track,
        russianContext: russianContext,
      );
      final tasteLinked = fromRadio || _discoverTasteLinked(track);
      if (state.familiarity == Familiarity.discover &&
          !passesDiscoverGate(
            track,
            allowRemixes: allowRemixes,
            verifiedRelease: match != null,
            tasteLinked: tasteLinked,
            hasTasteSeed: hasTasteSeed,
          )) {
        _logDebug(
          'reject discover gate: "${track.title}" — ${track.artist} '
          '(official=${isOfficialRelease(track)}, plays=${track.playCount}, '
          'verified=${match != null}, tasteLinked=$tasteLinked)',
        );
        continue;
      }
      final hdArtwork = match?.artworkUrl;
      final displayTrack =
          hdArtwork != null &&
              isHdArtworkUrl(hdArtwork) &&
              isLowResArtworkUrl(track.artworkUrl)
          ? track.copyWith(artworkUrl: hdArtwork)
          : track;
      final artistBias = _taste.artistWeight(displayTrack.artist);
      final tagBias = _taste.tagBiasFor(displayTrack);
      var score = matchScore(
        track: displayTrack,
        likedArtists: _likedArtists,
        historyArtists: _historyArtists,
        likedTitles: _likedTitles,
        mood: state.mood,
        vocal: state.vocal,
        language: state.language,
        familiarity: state.familiarity,
        favoriteGenres: activeGenres,
        likesCount: _likesCount,
        coldStartWeight: _coldStartWeight,
        likedDates: _likedDates,
        duplicateCount: duplicateCount,
        previousArtist: _recentArtists.isEmpty ? null : _recentArtists.last,
        likedHasInstrumental: _likedHasInstrumental,
        verifiedRelease: match != null,
        releaseDurationDeltaSeconds: match?.durationDeltaSeconds(track),
        artistBias: artistBias,
        tagBias: tagBias,
        freshRelease: match?.isFreshRelease() ?? false,
        discoverTasteLinked: tasteLinked,
        genre: state.genre,
        localeRussian: localeRussian,
      );
      if (startupRu && russianCandidate) score += 3;
      _seen.add(trackKey(displayTrack));
      _sessionPlayed.add(trackKey(displayTrack));
      _titleCounts.update(titleKey, (value) => value + 1, ifAbsent: () => 1);
      _accepted.add(displayTrack);
      _logDebug(
        'candidate "${displayTrack.title}" — ${displayTrack.artist} '
        '[${displayTrack.source}:${displayTrack.id}] score=$score '
        'official=${isOfficialRelease(displayTrack)} '
        'reupload=${hasReuploadMarkers(displayTrack, allowRemixes: allowRemixes)} '
        'metadata=${match?.source ?? 'none'} '
        'durationDelta=${match?.durationDeltaSeconds(displayTrack)} '
        'fresh=${match?.isFreshRelease() ?? false} '
        'tasteLinked=$tasteLinked '
        'fingerprint=${trackFingerprint(displayTrack)}',
      );
      scored.add(
        _Candidate(
          track: displayTrack,
          score: score,
          isRussian: russianCandidate,
          tasteBias: artistBias + tagBias,
        ),
      );
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    _buffer.addAll(scored);
    return scored.length;
  }

  bool _discoverTasteLinked(SourceTrack track) {
    final activeGenres = <String>{
      ..._favoriteGenres,
      if (state.genre.isNotEmpty) state.genre,
    };
    if (favoriteGenreHits(track, activeGenres) > 0) return true;
    if (state.mood != Mood.any) {
      final haystack = track.searchableText;
      if (state.mood.boost.any(haystack.contains)) return true;
    }
    if (_taste.tagBiasFor(track) > 0) return true;
    return false;
  }

  /// Replaces low-resolution artwork on an accepted/visible track once an
  /// asynchronous catalogue lookup finds an official HD cover.
  void _applyHdArtwork(SourceTrack track, ReleaseMatch match) {
    final artwork = match.artworkUrl;
    if (artwork == null || !isHdArtworkUrl(artwork)) return;
    if (!isLowResArtworkUrl(track.artworkUrl)) return;
    bool same(SourceTrack candidate) =>
        candidate.source == track.source && candidate.id == track.id;
    var changed = false;
    final nextTracks = <SourceTrack>[];
    for (final candidate in state.tracks) {
      if (same(candidate) && candidate.artworkUrl != artwork) {
        changed = true;
        nextTracks.add(candidate.copyWith(artworkUrl: artwork));
      } else {
        nextTracks.add(candidate);
      }
    }
    if (changed) {
      state = state.copyWith(
        tracks: List<SourceTrack>.unmodifiable(nextTracks),
      );
    }
    for (var i = 0; i < _accepted.length; i++) {
      if (same(_accepted[i])) {
        _accepted[i] = _accepted[i].copyWith(artworkUrl: artwork);
      }
    }
    for (final candidate in _buffer) {
      if (same(candidate.track)) {
        candidate.track = candidate.track.copyWith(artworkUrl: artwork);
      }
    }
    try {
      ref
          .read(playbackProvider.notifier)
          .updateArtwork(track.source, track.id, artwork);
    } catch (_) {
      // Playback may be unavailable in isolated My Space tests.
    }
  }

  ReleaseMetadataClient? _releaseMetadataClient() {
    try {
      return ref.read(releaseMetadataClientProvider);
    } catch (_) {
      return null;
    }
  }

  /// Finds an accepted, queued or recent-history track that is the same
  /// recording as [track] (including reuploads with another channel name).
  SourceTrack? _duplicateOf(SourceTrack track) {
    for (final existing in _accepted) {
      if (areLikelySameTrack(existing, track)) return existing;
    }
    for (final existing in _externalTracks) {
      if (areLikelySameTrack(existing, track)) return existing;
    }
    return null;
  }

  /// Picks up to [max] buffered tracks, keeping the artist cap and the RU
  /// startup quota.
  List<SourceTrack> _takeDiverse(int max) {
    final picked = <SourceTrack>[];
    while (picked.length < max && _buffer.isNotEmpty) {
      final startup = _ruStartupPriority && _emittedCount < _ruStartupTracks;
      final requiredRu = startup
          ? ((_emittedCount + 1) * _ruStartupShare).round()
          : 0;
      final needRu = startup && _emittedRussianCount < requiredRu;
      final preferForeign = startup && !needRu;
      var chosenIndex = -1;
      final maxPasses = startup && !_isDone ? 1 : 2;
      for (var pass = 0; pass < maxPasses && chosenIndex < 0; pass++) {
        var bestScore = -1 << 30;
        for (var i = 0; i < _buffer.length; i++) {
          final candidate = _buffer[i];
          if (!_canEmit(candidate.track)) continue;
          if (pass == 0) {
            if (needRu && !candidate.isRussian) continue;
            if (preferForeign && candidate.isRussian) continue;
          }
          if (candidate.score > bestScore) {
            bestScore = candidate.score;
            chosenIndex = i;
          }
        }
      }
      // Startup mix: when the preferred language is not in the buffer yet,
      // stop so the caller fetches the next query instead of filling the
      // start of the wave with one language.
      if (chosenIndex < 0 && (!startup || _isDone)) {
        // Relaxed fallback for a critically small pool: prefer any other
        // artist, and allow the same artist only when no other one exists.
        chosenIndex = _pickRelaxed(startup ? needRu : false);
      }
      if (chosenIndex < 0) break;
      final chosen = _buffer.removeAt(chosenIndex);
      _recordEmitted(chosen.track, chosen.isRussian);
      picked.add(chosen.track);
    }
    return picked;
  }

  int _pickRelaxed(bool needRu) {
    final last = _recentArtists.isEmpty ? null : _recentArtists.last;
    // First pass: any other artist within the per-batch cap, ignoring the
    // wider diversity window.
    var bestScore = -1 << 30;
    var bestIndex = -1;
    final artists = <String>{};
    for (var i = 0; i < _buffer.length; i++) {
      final candidate = _buffer[i];
      if (needRu && !candidate.isRussian) continue;
      final artist = primaryArtistKey(candidate.track.artist);
      if (artist.isNotEmpty) artists.add(artist);
      if (artist.isNotEmpty && artist == last) continue;
      if (!_batchAllows(candidate.track)) continue;
      if (candidate.score > bestScore) {
        bestScore = candidate.score;
        bestIndex = i;
      }
    }
    if (bestIndex >= 0) return bestIndex;
    // With only one artist in the buffer, fetch more tracks first instead of
    // exceeding the per-batch cap for a single profile.
    if (artists.length <= 1 && !_isDone) return -1;
    // Second pass: a critically small pool (or exhausted plan) may ignore the
    // batch cap and wider window, but still avoids the same artist twice in a
    // row.
    for (var i = 0; i < _buffer.length; i++) {
      final candidate = _buffer[i];
      if (needRu && !candidate.isRussian) continue;
      final artist = primaryArtistKey(candidate.track.artist);
      if (artist.isNotEmpty && artist == last) continue;
      if (candidate.score > bestScore) {
        bestScore = candidate.score;
        bestIndex = i;
      }
    }
    if (bestIndex >= 0) return bestIndex;
    // No other artist in the buffer: fetch more tracks first, unless the
    // whole plan is exhausted and the pool is critically small.
    if (!_isDone) return -1;
    for (var i = 0; i < _buffer.length; i++) {
      final candidate = _buffer[i];
      if (needRu && !candidate.isRussian) continue;
      if (candidate.score > bestScore) {
        bestScore = candidate.score;
        bestIndex = i;
      }
    }
    return bestIndex;
  }

  bool _batchAllows(SourceTrack track) {
    final artist = primaryArtistKey(track.artist);
    if (artist.isEmpty) return true;
    final liked = _isArtistLiked(track.artist);
    final batchCount = _batchArtistCounts[artist] ?? 0;
    return batchCount < (liked ? 2 : 1);
  }

  /// Artist cap: no two tracks of one artist in a row, at most one track per
  /// [artistDiversityWindow] tracks for any artist, and at most two per
  /// [artistBatchSize] batch (one for artists the user has not liked).
  bool _canEmit(SourceTrack track) {
    final artist = primaryArtistKey(track.artist);
    if (artist.isEmpty) return true;
    final liked = _isArtistLiked(track.artist);
    if (!canAddArtist(_recentArtists, artist, window: artistDiversityWindow)) {
      return false;
    }
    final batchCount = _batchArtistCounts[artist] ?? 0;
    final batchLimit = liked ? 2 : 1;
    if (batchCount >= batchLimit) return false;
    if (liked) {
      final count = _emittedArtistCounts[artist] ?? 0;
      final allowed = math.max(1, ((_emittedCount + 1) * 0.2).floor());
      if (count >= allowed) return false;
    }
    return true;
  }

  void _recordEmitted(SourceTrack track, bool isRussian) {
    final artist = primaryArtistKey(track.artist);
    if (_batchEmitted >= artistBatchSize) {
      _batchArtistCounts.clear();
      _batchEmitted = 0;
    }
    if (artist.isNotEmpty) {
      _recentArtists.add(artist);
      if (_recentArtists.length > 12) _recentArtists.removeAt(0);
      _emittedArtistCounts.update(
        artist,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
      _batchArtistCounts.update(
        artist,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
    }
    _emittedTracks.add(track);
    _emittedCount++;
    _batchEmitted++;
    if (isRussian) _emittedRussianCount++;
  }

  String _queryForSource(RecommendationSourceKind kind, String baseQuery) {
    // With a real profile (at least one like or favorite artist) the wave is
    // built from the artist graph. Broad mood/genre tag expansion is forbidden
    // for Deezer in that mode; the hard client-side filters still apply.
    final pureGraph =
        _totalSignals >= 1 &&
        state.familiarity != Familiarity.discover &&
        state.mood != Mood.sleep;
    if (pureGraph && kind == RecommendationSourceKind.deezer) {
      return baseQuery;
    }
    return adaptRecommendationQuery(
      baseQuery,
      sourceKind: kind.name,
      mood: pureGraph ? Mood.any : state.mood,
      vocal: state.vocal,
      language: state.language,
      familiarity: state.familiarity,
      genre: pureGraph ? '' : state.genre,
    );
  }

  Future<int> _fetchPage(List<RecommendationSourceEntry> sources) async {
    // A filter tap may reset the plan while a page is still loading.
    if (_queries.isEmpty || sources.isEmpty) return 0;
    final query = _queries[_cursor % _queries.length];
    final offset = (_cursor ~/ _queries.length) * _pageSize;
    // Strict cascade: one wave is fed by exactly one service. The first
    // service that answers is pinned; other services are never mixed into My
    // Space. Only a real failure moves the wave to the next service in
    // priority order. Empty answers keep the pinned service for later queries.
    Future<List<SourceTrack>> search(
      RecommendationSourceEntry source,
      String q,
    ) async {
      if (_isSlowSource(source.kind)) {
        final budget = _remainingSlowBudget();
        if (budget == null) {
          throw TimeoutException(
            '${source.kind.name} skipped after the startup deadline',
          );
        }
        return source.source
            .searchTracks(q, limit: _pageSize, offset: offset)
            .timeout(budget);
      }
      return source.source.searchTracks(q, limit: _pageSize, offset: offset);
    }

    final active = _activeSource;
    RecommendationSourceKind? failedKind;
    if (active != null) {
      final effectiveQuery = _queryForSource(active.kind, query);
      try {
        final found = await search(active, effectiveQuery);
        if (found.isEmpty) return 0;
        _executedQueries.add('${active.kind.name}:$effectiveQuery');
        final added = await _addScored(
          found,
          russianContext: state.language == LanguageFilter.ru,
        );
        return added;
      } catch (error) {
        failedKind = active.kind;
        _logWarning(
          'recommendation source ${active.kind.name} failed for query '
          '"$effectiveQuery" offset=$offset: $error',
        );
        _activeSource = null;
      }
    }

    for (final source in sources) {
      // Do not retry the pinned source that just failed in this same call.
      if (source.kind == failedKind) continue;
      final effectiveQuery = _queryForSource(source.kind, query);
      try {
        final found = await search(source, effectiveQuery);
        if (found.isEmpty) continue;
        _executedQueries.add('${source.kind.name}:$effectiveQuery');
        // Pin the first service that actually answered with tracks. Even when
        // the current hard filters reject every track, the wave stays on this
        // service and the next query gets a chance instead of silently mixing.
        _activeSource = source;
        _logDebug('recommendation source selected: ${source.kind.name}');
        final added = await _addScored(
          found,
          russianContext: state.language == LanguageFilter.ru,
        );
        return added;
      } catch (error) {
        // The source is down: try the next one.
        _logWarning(
          'source ${source.kind.name} failed for query "$effectiveQuery" '
          'offset=$offset: $error',
        );
      }
    }
    return 0;
  }

  Future<void> _buildPlan() async {
    final List<Like> likes = await ref.read(likesProvider.future);
    final List<HistoryEntry> history = await ref.read(
      recentHistoryProvider.future,
    );
    await _reloadDislikes();

    // Sleep and soundscape likes stay in Favorites but never seed the
    // standard wave: the profile graph is built from normal songs only.
    final seedLikes = likes
        .where(
          (like) => !looksLikeBackgroundText(
            '${like.title} '
            '${like.artist}',
          ),
        )
        .toList(growable: false);
    _likedArtists = <String>{
      for (final like in seedLikes) ...{
        ..._artistKeysOf(like.artist),
        primaryArtistKey(like.artist),
      },
    };
    try {
      final likedRows = await ref.read(likedArtistsRepositoryProvider).all();
      for (final row in likedRows) {
        _likedArtists.addAll(_artistKeysOf(row.name));
        _likedArtists.add(row.key);
      }
    } catch (_) {
      // Settings storage is unavailable in isolated tests.
    }
    _likedTitles = {
      for (final like in seedLikes.take(10)) normalizeText(like.title),
    };
    _historyArtists = <String>{
      for (final entry in history) ...{
        ..._artistKeysOf(entry.artist),
        primaryArtistKey(entry.artist),
      },
    };
    // Most recent like date per artist, for the recency boost.
    _likedDates = <String, DateTime>{};
    for (final like in likes) {
      final key = normalizeText(like.artist);
      final previous = _likedDates[key];
      if (previous == null || like.likedAt.isAfter(previous)) {
        _likedDates[key] = like.likedAt;
      }
    }
    _likesCount = likes.length;
    _likedHasInstrumental = likes.any((like) {
      final text = '${like.title} ${like.artist}'.toLowerCase();
      return _instrumentalLikeWords.any(text.contains);
    });
    final favoriteArtists = <String>[];
    try {
      final settings = ref.read(settingsProvider);
      _favoriteGenres = settings.favoriteGenres.toSet();
      for (final artist in settings.favoriteArtists) {
        final trimmed = artist.trim();
        if (trimmed.isNotEmpty) favoriteArtists.add(trimmed);
      }
      _coldStartWeight = coldStartWeight(
        likesCount: likes.length,
        favoriteArtists: favoriteArtists,
      );
    } catch (_) {
      _favoriteGenres = <String>{};
      _coldStartWeight = coldStartWeight(likesCount: likes.length);
    }
    final favoriteKeys = <String>{
      for (final artist in favoriteArtists) favoriteArtistKey(artist),
    }..remove('');
    _totalSignals = likes.length + favoriteKeys.length;
    _coldStartWeight = coldStartWeightForSignals(_totalSignals);
    _externalTracks.clear();
    for (final entry in history) {
      final key =
          '${entry.source}|'
          '${normalizeText(entry.title)}|${normalizeText(entry.artist)}';
      _seen.add(key);
      _sessionPlayed.add(key);
      _externalTracks.add(
        SourceTrack(
          source: entry.source,
          id: entry.sourceId,
          title: entry.title,
          artist: entry.artist,
        ),
      );
    }
    // Tracks that are already in the live queue must not enter it twice.
    for (final track in ref.read(playbackProvider).queue) {
      _seen.add(trackKey(track));
      _externalTracks.add(track);
    }

    // Liked artists come first, the most liked first. History is only a seed
    // when the user has no likes yet, so random old artists cannot flood the
    // wave.
    final weight = <String, int>{};
    for (final like in seedLikes) {
      final key = normalizeText(like.artist);
      if (key.isEmpty) continue;
      weight.update(key, (value) => value + 1, ifAbsent: () => 1);
    }
    final ordered = weight.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // With signals the graph is seeded by artists from liked tracks and by the
    // favorite artists picked during onboarding; history is not a seed.
    final artists = <String>[
      for (final entry in ordered.take(_seedLimit))
        _originalName(entry.key, likes, history),
    ];
    for (final artist in favoriteArtists) {
      final trimmed = artist.trim();
      if (trimmed.isEmpty) continue;
      if (!artists.any(
        (name) => normalizeText(name) == normalizeText(trimmed),
      )) {
        artists.add(trimmed);
      }
    }

    // Russian UI with no fixed language filter: the start of the wave leans
    // on Russian tracks, then blends in foreign hits and the user's taste.
    _ruStartupPriority =
        _preferredRuLocale() && state.language == LanguageFilter.any;

    // Zero-signal profile: the only cold-start path. The seed pool is built
    // from onboarding artists' top-3 tracks; never from charts or history.
    // The Sleep preset is a soundscape wave and skips the artist graph.
    if (state.mood == Mood.sleep) {
      _queries = _moodQueries();
      if (state.language == LanguageFilter.ru) {
        _queries = [for (final q in _queries) '$q русский'];
      }
      _cursor = 0;
      _expansions = 0;
      _logDebug('plan built: sleep preset queries=${_queries.length}');
      return;
    }
    if (_totalSignals == 0 && state.familiarity != Familiarity.discover) {
      await _loadColdStartSeeds(artists);
    } else {
      // Signaled profile: build the wave from the artist graph seeded by
      // favorite artists and artists from liked tracks.
      await _preloadRadio(likes, history, artists);
    }

    // With signals the wave is built purely from liked artists/tracks and
    // favorite artists; no broad genre/mood/skew queries are added.
    if (_totalSignals >= 1 && state.familiarity != Familiarity.discover) {
      final signaled = <String>[];
      final seenSignaled = <String>{};
      void addSignaled(String value) {
        final trimmed = value.trim();
        if (trimmed.isEmpty) return;
        if (seenSignaled.add(trimmed.toLowerCase())) signaled.add(trimmed);
      }

      for (final like in likes.take(10)) {
        addSignaled('${like.artist} ${like.title}');
        addSignaled(like.artist);
      }
      for (final artist in artists) {
        addSignaled(artist);
      }
      _queries = signaled;
      _cursor = 0;
      _expansions = 0;
      _logDebug(
        'plan built: signaled graph queries=${_queries.length} '
        'signals=$_totalSignals artists=${artists.length}',
      );
      return;
    }

    // Taste queries come directly from liked tracks and favorite artists.
    final tasteQueries = <String>[];
    final seenQueries = <String>{};
    void addQuery(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return;
      if (seenQueries.add(trimmed.toLowerCase())) tasteQueries.add(trimmed);
    }

    for (final like in likes.take(10)) {
      addQuery('${like.artist} ${like.title}');
      addQuery(like.artist);
    }
    if (state.genre.isNotEmpty) {
      final term = genreQueryTerm(state.genre);
      addQuery('$term hits');
      addQuery(term);
    }
    for (final artist in artists) {
      addQuery(artist);
      addQuery('$artist feat');
      addQuery('$artist remix');
      if (state.mood == Mood.any) {
        addQuery('$artist hits');
      } else {
        addQuery('$artist ${state.mood.genre}');
      }
    }

    final List<String> queries;
    if (state.familiarity == Familiarity.discover) {
      // Fresh artists only: official/fresh releases tied to taste, genres and
      // moods, never names from the library.
      queries = _discoverQueries(likes);
    } else if (tasteQueries.isEmpty) {
      final base = _moodQueries();
      queries = [base.first, '${base.first} mix'];
    } else if (state.familiarity == Familiarity.favorites) {
      queries = tasteQueries;
    } else {
      // Balance: at least 60% of the queries come from liked tracks and liked
      // artists. The rest are popular hits of related genres, never a default
      // `chill piano` tag.
      final generic = _moodQueries();
      final genericCount = math.max(1, (tasteQueries.length * 2 / 3).floor());
      final mixed = <String>[...tasteQueries];
      for (var i = 0; i < genericCount; i++) {
        mixed.add(generic[i % generic.length]);
      }
      queries = mixed;
    }

    // Starting language balance for an empty library only: with likes the
    // artist queries define the taste better than a country label.
    final skewWeight = (1.0 - _likesCount / 25.0).clamp(0.0, 1.0);
    final systemRu = _preferredRuLocale();
    final skewQueries = <String>[];
    if (likes.isEmpty &&
        state.language == LanguageFilter.any &&
        skewWeight > 0) {
      final count = (skewWeight * 4).round().clamp(1, 4);
      if (systemRu) {
        const russian = [
          'русская музыка',
          'русский поп',
          'русский рок',
          'русский рэп',
        ];
        skewQueries.addAll(russian.take(count));
      } else {
        const foreign = [
          'english music',
          'pop hits',
          'indie rock',
          'electronic',
        ];
        skewQueries.addAll(foreign.take(count));
      }
    }

    if (state.language == LanguageFilter.ru) {
      // Russian results must come from Russian queries: an English mood query
      // returns no Cyrillic tracks, and the hard language gate would then drop
      // the whole page.
      _queries = [
        'русская музыка',
        'русский поп',
        'русский рок',
        'русский рэп',
        'русский инди',
        ...queries.map((q) => '$q русский'),
        ...skewQueries,
      ];
      _queries = List<String>.from(_queries)..shuffle(math.Random());
    } else if (_ruStartupPriority) {
      // Russian UI: keep RU queries first (2 RU to 1 other) so the first
      // 10-15 tracks are mostly Russian, then foreign hits blend in.
      final ru = _russianStartupQueries(artists, likes);
      final foreign = <String>[
        ...queries,
        ...skewQueries,
        'pop hits',
        'english music',
        'rock hits',
      ];
      final seenForeign = <String>{};
      foreign.retainWhere((q) => seenForeign.add(q.toLowerCase()));
      final mixed = <String>[];
      var ri = 0;
      var fi = 0;
      while (ri < ru.length || fi < foreign.length) {
        for (var k = 0; k < 2 && ri < ru.length; k++) {
          mixed.add(ru[ri++]);
        }
        if (fi < foreign.length) mixed.add(foreign[fi++]);
      }
      _queries = mixed;
    } else if (state.language == LanguageFilter.foreign) {
      // A foreign wave must not be driven by Cyrillic queries: the hard
      // language gate would reject every result. Keep only non-Cyrillic
      // queries and add a foreign fallback when the taste is fully Russian.
      final foreign = <String>[...queries, ...skewQueries];
      if (state.genre.isNotEmpty) {
        foreign.insert(0, '${genreQueryTerm(state.genre)} hits');
      }
      final nonCyrillic = foreign
          .where((query) => !containsCyrillic(query))
          .toList();
      _queries =
          (nonCyrillic.isEmpty
                  ? const [
                      'english music',
                      'pop hits',
                      'rock hits',
                      'electronic hits',
                    ]
                  : nonCyrillic)
              .toList()
            ..shuffle(math.Random());
    } else {
      _queries = [...queries, ...skewQueries]..shuffle(math.Random());
    }
    _cursor = 0;
    _expansions = 0;
    _logDebug(
      'plan built: queries=${_queries.length} likes=${likes.length} '
      'history=${history.length} artists=${artists.length} '
      'mood=${state.mood.name} genre=${state.genre} '
      'vocal=${state.vocal.name} language=${state.language.name} '
      'familiarity=${state.familiarity.name}',
    );
  }

  /// Loads disliked tracks from the local database and tops up the long-term
  /// artist penalty for dislikes made in earlier sessions.
  Future<void> _reloadDislikes() async {
    _dislikedFingerprints.clear();
    _dislikedIds.clear();
    _dislikedArtists.clear();
    _dislikedTracks.clear();
    List<Dislike> rows;
    try {
      rows = await ref.read(dislikesRepositoryProvider).all();
    } catch (_) {
      return;
    }
    final artistCounts = <String, int>{};
    for (final row in rows) {
      _dislikedFingerprints.add(row.fingerprint);
      _dislikedIds.add('${row.source}:${row.sourceId}');
      _dislikedTracks.add(
        SourceTrack(
          source: row.source,
          id: row.sourceId,
          title: row.title,
          artist: row.artist,
        ),
      );
      final artist = primaryArtistKey(row.artist);
      if (artist.isNotEmpty) {
        _dislikedArtists.add(artist);
        artistCounts.update(artist, (value) => value + 1, ifAbsent: () => 1);
      }
    }
    try {
      final dislikedArtistRows = await ref
          .read(dislikedArtistsRepositoryProvider)
          .all();
      for (final row in dislikedArtistRows) {
        _dislikedArtists.addAll(_artistKeysOf(row.name));
        _dislikedArtists.add(row.key);
      }
    } catch (_) {
      // Settings storage is unavailable in isolated tests.
    }
    final taste = _taste;
    for (final entry in artistCounts.entries) {
      final target = -(30 + (entry.value - 1) * 25).clamp(30, 80).toInt();
      final current = taste.artistWeight(entry.key);
      if (current > target) {
        taste.addArtist(entry.key, target - current);
      }
    }
    if (_dislikedArtists.isNotEmpty) {
      bool blocked(SourceTrack track) => _isArtistBlocked(track.artist);
      _buffer.removeWhere((candidate) => blocked(candidate.track));
      _accepted.removeWhere(blocked);
      _seedTracks.removeWhere(blocked);
    }
  }

  /// `true` when the interface language is Russian.
  bool _preferredRuLocale() {
    try {
      final setting = ref.read(settingsProvider).language;
      if (setting == AppLanguage.ru) return true;
      if (setting == AppLanguage.en) return false;
    } catch (_) {
      // Settings may be unavailable in tests; use the platform locale.
    }
    return ui.PlatformDispatcher.instance.locale.languageCode == 'ru';
  }

  /// Russian queries for the RU-heavy start of the wave.
  List<String> _russianStartupQueries(List<String> artists, List<Like> likes) {
    final out = <String>[];
    final seen = <String>{};
    void add(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return;
      if (seen.add(trimmed.toLowerCase())) out.add(trimmed);
    }

    add('русская музыка');
    add('русский поп');
    add('русский рок');
    add('русский рэп');
    add('русский инди');
    if (state.mood != Mood.any) {
      add('${state.mood.genre} русский');
    } else {
      add('русские хиты');
      add('русская волна');
    }
    for (final artist in artists.take(4)) {
      add('$artist русский');
    }
    for (final like in likes.take(4)) {
      add('${like.artist} русский');
    }
    return out;
  }

  /// Loads the graph around liked tracks and seed artists when the source
  /// supports YouTube Music Radio or the Deezer artist graph.
  Future<void> _preloadRadio(
    List<Like> likes,
    List<HistoryEntry> history,
    List<String> seedArtists,
  ) async {
    List<RecommendationSourceEntry> sources;
    try {
      sources = await _ensureSources();
    } catch (error) {
      _logWarning('radio sources unavailable: $error');
      return;
    }
    final ytSeedIds = <String>[];
    final scSeedIds = <String>[];
    void addSeed(String source, String id) {
      if (id.isEmpty) return;
      if (source == 'youtube') {
        if (!ytSeedIds.contains(id)) ytSeedIds.add(id);
      } else if (source == 'soundcloud') {
        if (!scSeedIds.contains(id)) scSeedIds.add(id);
      }
    }

    for (final like in likes.take(4)) {
      addSeed(like.source, like.sourceId);
    }
    for (final seed in _seedTracks.take(2)) {
      addSeed(seed.source, seed.id);
    }
    for (final item in history.take(2)) {
      addSeed(item.source, item.sourceId);
    }

    final graphArtists = <String>[];
    final seenArtists = <String>{};
    for (final raw in seedArtists) {
      final name = raw.trim();
      if (name.isEmpty) continue;
      if (seenArtists.add(normalizeText(name))) graphArtists.add(name);
    }

    const maxPerSource = 20;
    final russianContext = state.language == LanguageFilter.ru;

    final radioWatch = Stopwatch()..start();
    Duration slowBudget() {
      final left = _remainingSlowBudget();
      return left ?? Duration.zero;
    }

    Duration fastBudget() {
      final left = const Duration(milliseconds: 4000) - radioWatch.elapsed;
      return left > Duration.zero ? left : Duration.zero;
    }

    Future<int> runSeeds(
      Future<List<SourceTrack>> Function(String seed) loader,
      List<String> seeds, {
      int maxSeeds = 3,
      required Duration Function() budgetFor,
    }) async {
      var loaded = 0;
      for (final seed in seeds.take(maxSeeds)) {
        final budget = budgetFor();
        if (budget <= Duration.zero) return loaded;
        try {
          final tracks = await loader(seed).timeout(budget);
          if (tracks.isEmpty) continue;
          loaded += await _addScored(
            tracks,
            russianContext: russianContext,
            fromRadio: true,
          );
          if (loaded >= maxPerSource) break;
        } catch (error) {
          // One graph node failing must not stop the rest of the cascade.
          _logWarning('radio failed for seed $seed: $error');
        }
      }
      return loaded;
    }

    // Once a source feeds this wave it stays pinned: a fallback graph must
    // never inject its tracks into a wave recommended by another service.
    final pinned = _activeSource;
    final candidates = pinned != null
        ? sources.where((entry) => entry.kind == pinned.kind).toList()
        : sources;
    for (final entry in candidates) {
      final budgetFor = _isSlowSource(entry.kind) ? slowBudget : fastBudget;
      if (budgetFor() <= Duration.zero) return;
      final seeds = entry.kind == RecommendationSourceKind.soundcloud
          ? scSeedIds
          : ytSeedIds;
      var loaded = 0;
      if (entry.radioLoader != null && seeds.isNotEmpty) {
        loaded += await runSeeds(
          entry.radioLoader!,
          seeds,
          budgetFor: budgetFor,
        );
      }
      if (loaded == 0 && entry.relatedChainLoader != null && seeds.isNotEmpty) {
        final budget = budgetFor();
        if (budget <= Duration.zero) return;
        try {
          final tracks = await entry.relatedChainLoader!(seeds.take(5).toList())
              .timeout(budget);
          if (tracks.isNotEmpty) {
            loaded += await _addScored(
              tracks,
              russianContext: russianContext,
              fromRadio: true,
            );
          }
        } catch (error) {
          _logWarning('related chain failed: $error');
        }
      }
      if (loaded == 0 && entry.relatedLoader != null && seeds.isNotEmpty) {
        loaded += await runSeeds(
          entry.relatedLoader!,
          seeds,
          budgetFor: budgetFor,
        );
      }
      if (loaded == 0 &&
          entry.artistRadioLoader != null &&
          graphArtists.isNotEmpty) {
        loaded += await runSeeds(
          entry.artistRadioLoader!,
          graphArtists,
          maxSeeds: 4,
          budgetFor: budgetFor,
        );
      }
      if (loaded > 0) {
        // A fast source may already be pinned while this graph was loading.
        _activeSource ??= entry;
        _logDebug('recommendation graph source: ${entry.kind.name}');
        return;
      }
    }
  }

  /// Builds the zero-signal start pool strictly from the top-3 popular tracks
  /// of onboarding artists for the app locale.
  Future<void> _loadColdStartSeeds(List<String> artists) async {
    List<RecommendationSourceEntry> sources;
    try {
      sources = await _ensureSources();
    } catch (error) {
      _logWarning('cold start sources unavailable: $error');
      return;
    }
    RecommendationSourceEntry? entry;
    for (final source in sources) {
      if (source.artistTopLoader == null) continue;
      if (entry == null || source.kind == RecommendationSourceKind.deezer) {
        entry = source;
      }
    }
    final loader = entry?.artistTopLoader;
    if (entry == null || loader == null) return;

    final russian = _preferredRuLocale();
    final pool = onboardingArtists(russian: russian);
    final perArtist = await Future.wait(<Future<List<SourceTrack>>>[
      for (final artist in pool)
        () async {
          try {
            final tracks = await loader(artist)
                .timeout(const Duration(seconds: 3));
            return tracks
                .where(passesColdStartFilter)
                .take(3)
                .toList(growable: false);
          } catch (_) {
            return const <SourceTrack>[];
          }
        }(),
    ]);
    // Interleave top tracks so the pool spans artists/genres instead of
    // taking everything from the first artist only.
    final candidates = <SourceTrack>[];
    final seen = <String>{};
    for (var round = 0; round < 3; round++) {
      for (final tracks in perArtist) {
        if (round >= tracks.length) continue;
        final track = tracks[round];
        if (seen.add('${track.source}:${track.id}')) candidates.add(track);
      }
    }
    if (candidates.isEmpty) return;
    final seeds = pickColdStartSeeds(candidates);
    if (seeds.isEmpty) return;
    _activeSource = entry;
    _addColdStartSeeds(seeds.toList(growable: false), artists);
    _logDebug(
      'cold start pool: ${seeds.length} seeds from ${pool.length} '
      'onboarding artists (ru=$russian)',
    );
  }

  void _addColdStartSeeds(List<SourceTrack> seeds, List<String> artists) {
    if (seeds.isEmpty) return;
    _seedTracks.addAll(seeds);
    for (final seed in seeds) {
      final artist = seed.artist.trim();
      if (artist.isEmpty) continue;
      if (!artists.any(
        (name) => normalizeText(name) == normalizeText(artist),
      )) {
        artists.add(artist);
      }
    }
  }

  /// Finds the artist spelling that the user's library has.
  String _originalName(
    String normalized,
    List<Like> likes,
    List<HistoryEntry> history,
  ) {
    for (final like in likes) {
      if (normalizeText(like.artist) == normalized) return like.artist;
    }
    for (final entry in history) {
      if (normalizeText(entry.artist) == normalized) return entry.artist;
    }
    return normalized;
  }

  /// Queries for Discover ("Новое"): taste-linked genres, moods, styles and
  /// fresh official releases. It never searches for names from the user's
  /// library directly (those artists are filtered out anyway).
  List<String> _discoverQueries(List<Like> likes) {
    final out = <String>[];
    final seen = <String>{};
    void add(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return;
      if (seen.add(trimmed.toLowerCase())) out.add(trimmed);
    }

    final base = _moodQueries();
    for (final query in base) {
      add(query);
      add('$query new 2026');
      add('$query new releases');
      add('$query official audio');
    }
    if (state.genre.isNotEmpty) {
      final term = genreQueryTerm(state.genre);
      add('$term new 2026');
      add('$term official audio');
    }
    for (final genre in _favoriteGenres) {
      add('$genre new 2026');
      add('$genre official audio');
    }
    final mood = state.mood;
    if (mood != Mood.any) {
      add('${mood.genre} new 2026');
      add('${mood.genre} official audio');
    }
    // Related discoveries around liked artists: "similar to", radio and
    // collaborations surface new artists while the artist itself is rejected.
    for (final like in likes.take(4)) {
      final artist = like.artist.trim();
      if (artist.isEmpty) continue;
      add('similar to $artist');
      add('$artist radio');
      add('$artist feat');
    }
    // Favorite artists from onboarding also shape Discover-style queries.
    try {
      for (final artist in ref.read(settingsProvider).favoriteArtists.take(4)) {
        final trimmed = artist.trim();
        if (trimmed.isEmpty) continue;
        add('similar to $trimmed');
        add('$trimmed radio');
      }
    } catch (_) {
      // Settings storage is unavailable in isolated tests.
    }
    // Positive style tags from the taste profile sharpen the search.
    final positiveTags =
        _taste.tagWeights.entries.where((entry) => entry.value > 0).toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    for (final entry in positiveTags.take(4)) {
      add('${entry.key} new 2026');
    }
    if (out.isEmpty) {
      out.addAll(const [
        'pop hits new 2026',
        'indie hits official audio',
        'rock hits new releases',
      ]);
    }
    return out.take(24).toList(growable: false);
  }

  /// Universal queries for the selected mood.
  ///
  /// Neutral mood uses popular hits of the favorite genres (or pop/rap/
  /// electronic/rock when no genre is chosen): never calm/ambient/piano.
  List<String> _moodQueries() {
    final mood = state.mood;
    if (mood == Mood.sleep) {
      // Sleep preset: calming noise colours, weather, water, fire and sleepy
      // ambient; never regular songs.
      return const [
        'white noise sleep',
        'brown noise sleep',
        'pink noise sleep',
        'rain sounds for sleep',
        'thunderstorm rain sleep',
        'ocean waves sleep',
        'fireplace crackling sleep',
        'sleepy ambient music',
      ];
    }
    if (state.genre.isNotEmpty) {
      final term = genreQueryTerm(state.genre);
      if (mood != Mood.any) {
        return ['$term ${mood.genre}', '$term hits', '$term mix'];
      }
      return ['$term hits', '$term mix', '$term popular'];
    }
    if (mood != Mood.any) {
      return [mood.genre, '${mood.genre} mix', '${mood.genre} hits'];
    }
    const labels = <String, String>{
      'pop': 'pop hits',
      'rock': 'rock hits',
      'rap': 'rap hits',
      'electronic': 'electronic hits',
      'indie': 'indie hits',
      'rnb': 'rnb hits',
      'phonk': 'phonk hits',
      'metal': 'metal hits',
      'lofi': 'lofi hits',
      'classical': 'classical hits',
    };
    final picked = <String>[];
    for (final genre in _favoriteGenres) {
      final query = labels[genre.toLowerCase()];
      if (query != null && !picked.contains(query)) picked.add(query);
    }
    if (picked.isEmpty) {
      picked.addAll(['pop hits', 'rap hits', 'electronic hits', 'rock hits']);
    }
    return picked;
  }

  void _reset() {
    _tailToken++;
    _activeSource = null;
    _seen.clear();
    _buffer.clear();
    _accepted.clear();
    _externalTracks.clear();
    _emittedTracks.clear();
    _titleCounts.clear();
    _seedTracks.clear();
    _queries = const <String>[];
    _executedQueries.clear();
    _cursor = 0;
    _expansions = 0;
    _recentArtists.clear();
    _emittedArtistCounts.clear();
    _batchArtistCounts.clear();
    _batchEmitted = 0;
    _emittedCount = 0;
    _emittedRussianCount = 0;
    _ruStartupPriority = false;
    _totalSignals = 0;
  }

  void _logDebug(String message) {
    try {
      ref.read(loggerProvider).debug('my_space: $message');
    } catch (_) {
      // Logger is unavailable in isolated provider tests.
    }
  }

  void _logWarning(String message) {
    try {
      ref.read(loggerProvider).warning('my_space: $message');
    } catch (_) {
      // Logger is unavailable in isolated provider tests.
    }
  }

  /// Words that mean the user likes piano/ambient/instrumental music.
  static const List<String> _instrumentalLikeWords = [
    'piano',
    'ambient',
    'instrumental',
    'study',
    'sleep',
    'lofi',
    'lo-fi',
  ];
}

/// My Space recommendations.
final mySpaceProvider = NotifierProvider<MySpaceController, MySpaceState>(
  MySpaceController.new,
);

/// Keeps the live wave queue full.
///
/// This provider listens to the player and calls [MySpaceController.refillQueue]
/// when fewer than five tracks stay ahead. It sits outside `MySpaceController`
/// on purpose: the controller reading the player would form a provider cycle
/// with `PlaybackController.toggleLike`, which reads the controller back.
final waveAutoRefillProvider = Provider<void>((ref) {
  const ahead = 5;
  (int, int)? lastSignature;
  ref.listen<PlaybackSnapshot>(playbackProvider, (previous, next) {
    if (!next.wave || next.current == null) return;
    final remaining = next.queue.length - next.index - 1;
    final signature = (next.queue.length, next.index);
    if (remaining >= ahead) {
      lastSignature = signature;
      return;
    }
    // Position ticks also reach this listener: act on queue changes only.
    if (signature == lastSignature) return;
    lastSignature = signature;
    unawaited(
      ref
          .read(mySpaceProvider.notifier)
          .refillQueue((ahead - remaining).clamp(1, ahead)),
    );
  });
});

final class _Candidate {
  _Candidate({
    required this.track,
    required this.score,
    required this.isRussian,
    this.tasteBias = 0,
  });

  SourceTrack track;
  int score;
  final bool isRussian;
  int tasteBias;
}
