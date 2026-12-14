import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// State of the My Space tab.
final class MySpaceState {
  /// Creates a state.
  const MySpaceState({
    this.mood = Mood.calm,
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

  /// Copy with changed fields.
  MySpaceState copyWith({
    Mood? mood,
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

  /// Tracks kept ready ahead of the current one. The same number the player
  /// uses for the sliding window.
  static const int _queueAhead = 5;
  bool _refillInFlight = false;

  final Set<String> _seen = <String>{};
  final Set<String> _sessionPlayed = <String>{};

  /// How many times a normalized title already entered this wave. Re-uploads
  /// of the same song lose points and stop after two copies.
  final Map<String, int> _titleCounts = <String, int>{};

  /// Current search queries (for tests and debugging).
  List<String> get currentQueries => List<String>.unmodifiable(_queries);
  List<String> _queries = const <String>[];
  int _cursor = 0;
  Set<String> _likedArtists = <String>{};
  Set<String> _historyArtists = <String>{};
  Set<String> _likedTitles = <String>{};
  Map<String, DateTime> _likedDates = <String, DateTime>{};
  Set<String> _favoriteGenres = <String>{};
  int _likesCount = 0;

  /// Short pause before the network work starts, so fast chip taps cost one
  /// request instead of many.
  static const Duration _restartDelay = Duration(milliseconds: 250);

  Timer? _restartTimer;
  Completer<void>? _restartDone;
  int _generation = 0;
  bool _pageInFlight = false;

  @override
  MySpaceState build() {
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
      if (fresh.isEmpty) return;
      ref.read(playbackProvider.notifier).appendToQueue(fresh);
    } catch (_) {
      // A network error must not break playback.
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
    VocalFilter? vocal,
    LanguageFilter? language,
    Familiarity? familiarity,
  }) {
    state = MySpaceState(
      mood: mood ?? state.mood,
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
      await ref
          .read(playbackProvider.notifier)
          .playAll(tracks, index: 0, wave: true);
    } catch (error) {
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

  /// Loads the next page. Does nothing while a page is in flight.
  Future<void> loadMore() async {
    if (_pageInFlight || state.exhausted) return;
    _pageInFlight = true;
    final firstPage = state.loading;
    state = firstPage
        ? state.copyWith(loading: true, clearError: true)
        : state.copyWith(loadingMore: true, clearError: true);

    try {
      final source = await ref.read(soundCloudSourceProvider.future);
      if (_queries.isEmpty) await _buildPlan();
      var added = 0;
      var attempts = 0;
      while (added < 12 && attempts < 20 && !_isDone) {
        attempts++;
        added += await _fetchPage(source);
        _cursor++;
      }
      final tracks = [if (!firstPage) ...state.tracks, ..._buffer];
      _buffer.clear();
      state = state.copyWith(
        tracks: List<SourceTrack>.unmodifiable(tracks),
        loading: false,
        loadingMore: false,
        exhausted: _isDone && added == 0,
        clearError: true,
      );
    } catch (error) {
      state = state.copyWith(
        loading: false,
        loadingMore: false,
        error: '$error',
      );
    } finally {
      _pageInFlight = false;
    }
  }

  /// Returns up to [count] new tracks from the current wave plan.
  ///
  /// The queue uses this to keep only a few tracks ahead of the current one.
  Future<List<SourceTrack>> upcoming({int count = 2}) async {
    if (_queries.isEmpty) await _buildPlan();
    final source = await ref.read(soundCloudSourceProvider.future);
    final out = <SourceTrack>[];
    var attempts = 0;
    while (out.length < count && attempts < 10 && !_isDone) {
      attempts++;
      await _fetchPage(source);
      _cursor++;
      out.addAll(_buffer);
      _buffer.clear();
    }
    return out.take(count).toList(growable: false);
  }

  /// Rebuilds the next few wave tracks after a fresh like.
  ///
  /// The current track and the played history stay untouched.
  Future<void> refreshUpcoming({int count = 5}) async {
    final playback = ref.read(playbackProvider);
    if (!playback.wave || playback.current == null) return;
    try {
      await _buildPlan();
      final next = await upcoming(count: count);
      ref.read(playbackProvider.notifier).replaceUpcoming(next);
    } catch (_) {
      // A network error must not replace the queue or surface as a crash.
    }
  }

  final List<SourceTrack> _buffer = <SourceTrack>[];

  bool get _isDone => _cursor >= _queries.length * _cycles;

  Future<int> _fetchPage(MusicSource source) async {
    // A filter tap may reset the plan while a page is still loading.
    if (_queries.isEmpty) return 0;
    final query = _queries[_cursor % _queries.length];
    final offset = (_cursor ~/ _queries.length) * _pageSize;
    final found = await source.searchTracks(
      query,
      limit: _pageSize,
      offset: offset,
    );
    final scored = <({SourceTrack track, int score})>[];
    for (final track in found) {
      if (!passesWaveFilters(
        track,
        mood: state.mood,
        vocal: state.vocal,
        language: state.language,
      )) {
        continue;
      }
      final artistKey = normalizeText(track.artist);
      final known =
          _likedArtists.contains(artistKey) ||
          _historyArtists.contains(artistKey);
      // Favorites: only liked and recent artists. Discover: no familiar names.
      if (state.familiarity == Familiarity.favorites &&
          (_likedArtists.isNotEmpty || _historyArtists.isNotEmpty) &&
          !known) {
        continue;
      }
      if (state.familiarity == Familiarity.discover && known) continue;
      final key = trackKey(track);
      if (_seen.contains(key)) continue;
      if (_sessionPlayed.contains(key)) continue;
      final titleKey = normalizeText(track.title);
      final duplicateCount = _titleCounts[titleKey] ?? 0;
      if (duplicateCount >= 2) continue;
      _seen.add(key);
      _sessionPlayed.add(key);
      _titleCounts.update(titleKey, (value) => value + 1, ifAbsent: () => 1);
      scored.add((
        track: track,
        score: matchScore(
          track: track,
          likedArtists: _likedArtists,
          historyArtists: _historyArtists,
          likedTitles: _likedTitles,
          mood: state.mood,
          vocal: state.vocal,
          language: state.language,
          familiarity: state.familiarity,
          favoriteGenres: _favoriteGenres,
          likesCount: _likesCount,
          likedDates: _likedDates,
          duplicateCount: duplicateCount,
        ),
      ));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    _buffer.addAll(scored.map((entry) => entry.track));
    return scored.length;
  }

  Future<void> _buildPlan() async {
    final List<Like> likes = await ref.read(likesProvider.future);
    final List<HistoryEntry> history = await ref.read(
      recentHistoryProvider.future,
    );

    _likedArtists = {for (final like in likes) normalizeText(like.artist)};
    _likedTitles = {
      for (final like in likes.take(10)) normalizeText(like.title),
    };
    _historyArtists = {
      for (final entry in history) normalizeText(entry.artist),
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
    try {
      _favoriteGenres = ref.read(settingsProvider).favoriteGenres.toSet();
    } catch (_) {
      _favoriteGenres = <String>{};
    }
    for (final entry in history) {
      final key =
          '${entry.source}|'
          '${normalizeText(entry.title)}|${normalizeText(entry.artist)}';
      _seen.add(key);
      _sessionPlayed.add(key);
    }

    // Liked artists come first, the most liked first. History is only a seed
    // when the user has no likes yet, so random old artists cannot flood the
    // wave.
    final weight = <String, int>{};
    for (final like in likes) {
      final key = normalizeText(like.artist);
      if (key.isEmpty) continue;
      weight.update(key, (value) => value + 1, ifAbsent: () => 1);
    }
    if (weight.isEmpty) {
      for (final entry in history.take(20)) {
        final key = normalizeText(entry.artist);
        if (key.isEmpty) continue;
        weight.update(key, (value) => value + 1, ifAbsent: () => 1);
      }
    }
    final ordered = weight.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final artists = <String>[
      for (final entry in ordered.take(_seedLimit))
        _originalName(entry.key, likes, history),
    ];

    final List<String> queries;
    if (state.familiarity == Familiarity.discover) {
      // Fresh artists only, so the seeds are broad mood genres, not names from
      // the library.
      queries = [
        state.mood.genre,
        '${state.mood.genre} mix',
        '${state.mood.genre} new',
        '${state.mood.genre} indie',
        '${state.mood.genre} 2026',
      ];
    } else if (artists.isEmpty) {
      queries = [state.mood.genre, '${state.mood.genre} mix'];
    } else if (state.familiarity == Familiarity.favorites) {
      queries = [
        for (final artist in artists) ...[
          artist,
          '$artist ${state.mood.genre}',
        ],
      ];
    } else {
      // 75-80% of the queries circle the liked artists: the artist, features,
      // remixes and the same mood. Only 20-25% are broad genre searches.
      final artistQueries = <String>[
        for (final artist in artists) ...[
          artist,
          '$artist feat',
          '$artist remix',
          '$artist ${state.mood.genre}',
        ],
      ];
      final generic = likes.isEmpty
          ? <String>[
              state.mood.genre,
              '${state.mood.genre} mix',
              '${state.mood.genre} hits',
            ]
          : <String>[
              '${state.mood.genre} hits',
              '${state.mood.genre} pop hip hop',
            ];
      final genericCount = math.max(2, (artistQueries.length / 4).ceil());
      final picked = <String>[];
      var i = 0;
      while (picked.length < genericCount * 4) {
        picked.add(artistQueries[i % artistQueries.length]);
        i++;
      }
      queries = [...picked, ...generic.take(genericCount)];
    }

    // Starting language balance for an empty library only: with likes the
    // artist queries define the taste better than a country label.
    final skewWeight = (1.0 - _likesCount / 25.0).clamp(0.0, 1.0);
    final systemRu = ui.PlatformDispatcher.instance.locale.languageCode == 'ru';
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
    } else {
      _queries = [...queries, ...skewQueries];
    }
    _queries = List<String>.from(_queries)..shuffle(math.Random());
    _cursor = 0;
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

  void _reset() {
    _seen.clear();
    _buffer.clear();
    _titleCounts.clear();
    _queries = const <String>[];
    _cursor = 0;
  }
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
