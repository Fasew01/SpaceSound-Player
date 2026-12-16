import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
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

  /// `true` when at least one filter differs from its default value.
  bool get hasActiveFilters =>
      mood != Mood.any ||
      vocal != VocalFilter.any ||
      language != LanguageFilter.any ||
      familiarity != Familiarity.balance;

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
  static const int _ruStartupTracks = 13;
  static const double _ruStartupShare = 0.66;

  /// Tracks kept ready ahead of the current one. The same number the player
  /// uses for the sliding window.
  static const int _queueAhead = 5;
  bool _refillInFlight = false;

  final Set<String> _seen = <String>{};
  final Set<String> _sessionPlayed = <String>{};
  List<RecommendationSourceEntry> _sources = const [];
  final List<SourceTrack> _seedTracks = <SourceTrack>[];
  bool _likedHasInstrumental = false;

  /// Candidate pool scored and waiting to enter the feed.
  final List<_Candidate> _buffer = <_Candidate>[];

  /// Artist keys of the last emitted tracks, for the diversity cap.
  final List<String> _recentArtists = <String>[];
  final Map<String, int> _emittedArtistCounts = <String, int>{};
  int _emittedCount = 0;
  int _emittedRussianCount = 0;
  bool _ruStartupPriority = false;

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
      _consumeSeedTracks();
      final selected = <SourceTrack>[];
      var attempts = 0;
      while (selected.length < 12 &&
          attempts < 24 &&
          (!_isDone || _hasUnusedSeeds || _buffer.isNotEmpty)) {
        attempts++;
        if (_hasUnusedSeeds) _consumeSeedTracks();
        selected.addAll(_takeDiverse(12 - selected.length));
        if (selected.length >= 12 || _isDone) break;
        await _fetchPage(sources);
        _cursor++;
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
    if (_hasUnusedSeeds) _consumeSeedTracks();
    final out = <SourceTrack>[];
    var attempts = 0;
    while (out.length < count && attempts < 14) {
      attempts++;
      out.addAll(_takeDiverse(count - out.length));
      if (out.length >= count || _cursor >= _queries.length * _cycles) break;
      await _fetchPage(sources);
      _cursor++;
    }
    if (out.length < count) out.addAll(_takeDiverse(count - out.length));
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
    final scored = <_Candidate>[];
    final startupRu = _ruStartupPriority && _emittedCount < _ruStartupTracks;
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
      final russianCandidate = isRussianTrack(
        track,
        russianContext: russianContext,
      );
      var score = matchScore(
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
        previousArtist: _recentArtists.isEmpty ? null : _recentArtists.last,
        likedHasInstrumental: _likedHasInstrumental,
      );
      if (startupRu && russianCandidate) score += 3;
      scored.add(
        _Candidate(track: track, score: score, isRussian: russianCandidate),
      );
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    _buffer.addAll(scored);
    return scored.length;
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
      if (chosenIndex < 0) break;
      final chosen = _buffer.removeAt(chosenIndex);
      _recordEmitted(chosen.track, chosen.isRussian);
      picked.add(chosen.track);
    }
    return picked;
  }

  /// Artist cap: no two tracks of one artist in a row, and at most one track
  /// per 5 tracks for any artist (6 for liked artists, about 16%).
  bool _canEmit(SourceTrack track) {
    final artist = normalizeText(track.artist);
    if (artist.isEmpty) return true;
    final liked = _likedArtists.contains(artist);
    if (!canAddArtist(_recentArtists, artist, window: liked ? 6 : 5)) {
      return false;
    }
    if (liked) {
      final count = _emittedArtistCounts[artist] ?? 0;
      final allowed = math.max(1, ((_emittedCount + 1) * 0.2).floor());
      if (count >= allowed) return false;
    }
    return true;
  }

  void _recordEmitted(SourceTrack track, bool isRussian) {
    final artist = normalizeText(track.artist);
    if (artist.isNotEmpty) {
      _recentArtists.add(artist);
      if (_recentArtists.length > 12) _recentArtists.removeAt(0);
      _emittedArtistCounts.update(
        artist,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
    }
    _emittedCount++;
    if (isRussian) _emittedRussianCount++;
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

    // Russian UI with no fixed language filter: the start of the wave leans
    // on Russian tracks, then blends in foreign hits and the user's taste.
    _ruStartupPriority =
        _preferredRuLocale() && state.language == LanguageFilter.any;

    // Cold start: no likes and no history. Pull popular chart tracks from
    // YouTube Music and use 3-5 of them as radio seeds.
    if (artists.isEmpty && state.familiarity != Familiarity.discover) {
      await _loadColdStartSeeds(artists);
    }
    // Radio mixes (RDAMVM...) around liked tracks and chart seeds give
    // similar artists and songs, not a flood of one liked artist.
    await _preloadRadio(likes, history);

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
    } else {
      _queries = [...queries, ...skewQueries]..shuffle(math.Random());
    }
    _cursor = 0;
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

  /// Fetches radio mixes for liked tracks and chart seeds when the source
  /// supports YouTube Music Radio (`RDAMVM...`).
  Future<void> _preloadRadio(
    List<Like> likes,
    List<HistoryEntry> history,
  ) async {
    List<RecommendationSourceEntry> sources;
    try {
      sources = await _ensureSources();
    } catch (_) {
      return;
    }
    RecommendationSourceEntry? entry;
    for (final candidate in sources) {
      if (candidate.radioLoader != null) {
        entry = candidate;
        break;
      }
    }
    final loader = entry?.radioLoader;
    if (loader == null) return;

    final seedIds = <String>[];
    void addSeed(String source, String id) {
      if (source != 'youtube' || id.isEmpty) return;
      if (!seedIds.contains(id)) seedIds.add(id);
    }

    for (final like in likes.take(3)) {
      addSeed(like.source, like.sourceId);
    }
    for (final seed in _seedTracks.take(2)) {
      addSeed(seed.source, seed.id);
    }
    for (final item in history.take(2)) {
      addSeed(item.source, item.sourceId);
    }
    if (seedIds.isEmpty) return;
    var loaded = 0;
    for (final id in seedIds.take(2)) {
      try {
        final tracks = await loader(id).timeout(const Duration(seconds: 4));
        if (tracks.isEmpty) continue;
        loaded += _addScored(
          tracks,
          russianContext: state.language == LanguageFilter.ru,
        );
        if (loaded >= 20) break;
      } catch (_) {
        // Radio is an enhancement; search still builds the wave.
      }
    }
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
    _recentArtists.clear();
    _emittedArtistCounts.clear();
    _emittedCount = 0;
    _emittedRussianCount = 0;
    _ruStartupPriority = false;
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
  const _Candidate({
    required this.track,
    required this.score,
    required this.isRussian,
  });

  final SourceTrack track;
  final int score;
  final bool isRussian;
}
