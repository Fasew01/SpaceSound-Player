import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/domain/cold_start.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// State of the My Space tab.
final class MySpaceState {
  /// Creates a state.
  const MySpaceState({
    this.mood = Mood.any,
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
  List<RecommendationSourceEntry> _sources = const [];
  final List<SourceTrack> _seedTracks = <SourceTrack>[];
  String? _lastScoredArtist;
  bool _likedHasInstrumental = false;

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

  /// Loads the recommendation sources for the current settings.
  Future<List<RecommendationSourceEntry>> _ensureSources() async {
    if (_sources.isEmpty) {
      final loaded = await ref.read(recommendationSourcesProvider.future);
      _sources = loaded.entries;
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
      final sources = await _ensureSources();
      if (sources.isEmpty) {
        throw StateError('No recommendation source available');
      }
      if (_queries.isEmpty) await _buildPlan();
      var added = _consumeSeedTracks();
      var attempts = 0;
      while (added < 12 && attempts < 20 && (!_isDone || _hasUnusedSeeds)) {
        attempts++;
        added += _consumeSeedTracks();
        if (added >= 12) break;
        added += await _fetchPage(sources);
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
    final sources = await _ensureSources();
    if (sources.isEmpty) return const <SourceTrack>[];
    if (_queries.isEmpty) await _buildPlan();
    final out = <SourceTrack>[];
    final seeds = _consumeSeedTracks();
    if (seeds > 0) {
      out.addAll(_buffer);
      _buffer.clear();
    }
    var attempts = 0;
    while (out.length < count &&
        attempts < 10 &&
        _cursor < _queries.length * _cycles) {
      attempts++;
      await _fetchPage(sources);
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

  bool get _hasUnusedSeeds => _seedTracks.isNotEmpty;

  /// Moves cold-start chart tracks into the buffer once.
  int _consumeSeedTracks() {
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
  int _addScored(List<SourceTrack> found, {bool russianContext = false}) {
    final scored = <({SourceTrack track, int score})>[];
    for (final track in found) {
      if (!passesWaveFilters(
        track,
        mood: state.mood,
        vocal: state.vocal,
        language: state.language,
        russianContext: russianContext,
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
          previousArtist: _lastScoredArtist,
          likedHasInstrumental: _likedHasInstrumental,
        ),
      ));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    if (scored.isNotEmpty) {
      _lastScoredArtist = normalizeText(scored.first.track.artist);
    }
    _buffer.addAll(scored.map((entry) => entry.track));
    return scored.length;
  }

  Future<int> _fetchPage(List<RecommendationSourceEntry> sources) async {
    // A filter tap may reset the plan while a page is still loading.
    if (_queries.isEmpty || sources.isEmpty) return 0;
    final query = _queries[_cursor % _queries.length];
    final offset = (_cursor ~/ _queries.length) * _pageSize;
    // Smart fallback: every query starts with the primary source (YouTube
    // Music InnerTube). If it returns too few relevant tracks, the next source
    // in priority order is tried for the same query only.
    final russianContext = containsCyrillic(query);
    var total = 0;
    for (var step = 0; step < sources.length; step++) {
      final source = sources[step];
      try {
        final found = await source.source.searchTracks(
          query,
          limit: _pageSize,
          offset: offset,
        );
        total += _addScored(found, russianContext: russianContext);
        if (total >= 5) return total;
      } catch (_) {
        // The source is down: try the next one.
      }
    }
    return total;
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
    _likedHasInstrumental = likes.any((like) {
      final text = '${like.title} ${like.artist}'.toLowerCase();
      return _instrumentalLikeWords.any(text.contains);
    });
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
    // Tracks that are already in the live queue must not enter it twice.
    for (final track in ref.read(playbackProvider).queue) {
      _seen.add(trackKey(track));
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

    // Cold start: no likes and no history. Pull popular chart tracks from
    // YouTube Music and use 3-5 of them as radio seeds.
    if (artists.isEmpty && state.familiarity != Familiarity.discover) {
      await _loadColdStartSeeds(artists);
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
      // Fresh artists only: broad genre searches, never names from the library.
      final base = _moodQueries();
      queries = [
        ...base,
        '${base.first} new',
        '${base.first} indie',
        '${base.first} 2026',
      ];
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

  Future<void> _loadColdStartSeeds(List<String> artists) async {
    List<SourceTrack> chartTracks = const <SourceTrack>[];
    try {
      final sources = await _ensureSources();
      for (final entry in sources) {
        final loader = entry.chartLoader;
        if (loader == null) continue;
        try {
          chartTracks = await loader();
        } catch (_) {
          chartTracks = const <SourceTrack>[];
        }
        if (chartTracks.isNotEmpty) break;
      }
    } catch (_) {
      chartTracks = const <SourceTrack>[];
    }
    if (chartTracks.isEmpty) return;
    final seeds = pickColdStartSeeds(chartTracks);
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

  /// Universal queries for the selected mood.
  ///
  /// Neutral mood uses popular hits of the favorite genres (or pop/rap/
  /// electronic/rock when no genre is chosen): never calm/ambient/piano.
  List<String> _moodQueries() {
    final mood = state.mood;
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
    _seen.clear();
    _buffer.clear();
    _titleCounts.clear();
    _seedTracks.clear();
    _queries = const <String>[];
    _cursor = 0;
    _lastScoredArtist = null;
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
