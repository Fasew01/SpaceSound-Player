import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/sources/ru_mp3/rus_mp3_source.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_source.dart';
import 'package:spacesound/features/sources/youtube/piped_source.dart';

/// Recommendation source kinds.
enum RecommendationSourceKind {
  youtubeMusic,
  piped,
  deezer,
  rusmp3,
  soundcloud,
}

/// One source used to build recommendation waves.
final class RecommendationSourceEntry {
  /// Creates an entry.
  const RecommendationSourceEntry({
    required this.kind,
    required this.source,
    this.chartLoader,
    this.radioLoader,
    this.relatedLoader,
    this.relatedChainLoader,
    this.artistRadioLoader,
    this.genreRadioLoader,
  });

  /// Source kind.
  final RecommendationSourceKind kind;

  /// Search client.
  final MusicSource source;

  /// Loads chart/home tracks for the cold start, when the source supports it.
  final Future<List<SourceTrack>> Function()? chartLoader;

  /// Loads a YouTube Music Radio mix for a seed video id, when supported.
  final Future<List<SourceTrack>> Function(String videoId)? radioLoader;

  /// Loads a related-streams graph for a seed video id (Piped).
  final Future<List<SourceTrack>> Function(String videoId)? relatedLoader;

  /// Chains related streams over several liked/played seeds (Piped).
  final Future<List<SourceTrack>> Function(List<String> videoIds)?
  relatedChainLoader;

  /// Loads an artist graph (seed top + related artists, Deezer/RusMp3).
  final Future<List<SourceTrack>> Function(String artist)? artistRadioLoader;

  /// Loads a genre graph (Deezer genre radio, SoundCloud charts, RusMp3
  /// collections).
  final Future<List<SourceTrack>> Function(String genre)? genreRadioLoader;
}

/// Ordered recommendation sources with chart support.
final class RecommendationSources {
  /// Creates the ordered source list.
  const RecommendationSources(this.entries);

  /// Available sources, best first.
  final List<RecommendationSourceEntry> entries;

  /// `true` when the list has no usable source.
  bool get isEmpty => entries.isEmpty;
}

/// Adaptive scorer kind that tracks a recommendation source.
///
/// YouTube Music/InnerTube, Piped and Deezer are recommendation-only kinds;
/// they never take part in the audio stream race.
AdaptiveSourceKind adaptiveKindForRecommendationSource(
  RecommendationSourceKind kind,
) => switch (kind) {
  RecommendationSourceKind.youtubeMusic => AdaptiveSourceKind.youtubeMusic,
  RecommendationSourceKind.piped => AdaptiveSourceKind.piped,
  RecommendationSourceKind.deezer => AdaptiveSourceKind.deezer,
  RecommendationSourceKind.rusmp3 => AdaptiveSourceKind.rusmp3,
  RecommendationSourceKind.soundcloud => AdaptiveSourceKind.soundcloud,
};

/// How many user-signal filters a recommendation source can preserve.
///
/// Ranking fallbacks by this depth keeps the richest filtering when
/// InnerTube/YouTube Music is unavailable:
/// - YouTube Music: language, genre, mood, similar tracks and history (5).
/// - Piped: language, genre, mood, similar related streams and history (4).
/// - Deezer: language, genre, mood and artist-history graph (3).
/// - RusMp3: language, genre, mood and artist/history search over open RF
///   mirrors; it always returns a usable RF catalogue without a VPN (3).
/// - SoundCloud: language, genre and mood search only (2).
int recommendationSourceDepth(RecommendationSourceKind kind) => switch (kind) {
  RecommendationSourceKind.youtubeMusic => 5,
  RecommendationSourceKind.piped => 4,
  RecommendationSourceKind.deezer => 3,
  RecommendationSourceKind.rusmp3 => 3,
  RecommendationSourceKind.soundcloud => 2,
};

/// Order of sources for recommendation waves.
///
/// The original YouTube Music graph (InnerTube JSON) goes first while its
/// lightweight API is reachable. When InnerTube is unavailable the cascade is
/// ranked by [recommendationSourceDepth]: Piped `relatedStreams` -> Deezer
/// artist graph -> RusMp3 -> SoundCloud as the last resort. `soundcloudOnly`
/// is an explicit user choice and stays fixed; the manual Search screen keeps
/// SoundCloud in full regardless.
List<RecommendationSourceKind> recommendationSourceOrder(
  SourcePriority priority, {
  Set<RecommendationSourceKind> available = const {
    RecommendationSourceKind.youtubeMusic,
    RecommendationSourceKind.piped,
    RecommendationSourceKind.deezer,
    RecommendationSourceKind.rusmp3,
    RecommendationSourceKind.soundcloud,
  },
}) {
  final order = switch (priority) {
    SourcePriority.soundcloudOnly => const [
      RecommendationSourceKind.soundcloud,
    ],
    SourcePriority.auto ||
    SourcePriority.youtubeFirst ||
    SourcePriority.audiusFirst => const [
      RecommendationSourceKind.youtubeMusic,
      RecommendationSourceKind.piped,
      RecommendationSourceKind.deezer,
      RecommendationSourceKind.rusmp3,
      RecommendationSourceKind.soundcloud,
    ],
  };
  final ranked = <RecommendationSourceKind>[
    for (final kind in order)
      if (available.contains(kind)) kind,
  ];
  final indexed = ranked.asMap().entries.toList();
  indexed.sort((a, b) {
    final byDepth = recommendationSourceDepth(b.value)
        .compareTo(recommendationSourceDepth(a.value));
    if (byDepth != 0) return byDepth;
    return a.key.compareTo(b.key);
  });
  return [for (final entry in indexed) entry.value];
}

/// Recommendation sources for the current settings.
///
/// Availability comes from the adaptive scorer cache, so a cached "down"
/// YouTube Music is excluded immediately without waiting for a fresh network
/// timeout. Sources that are still alive are initialized in parallel; a slow
/// initializer does not block the rest of the cascade.
final recommendationSourcesProvider = FutureProvider<RecommendationSources>((
  ref,
) async {
  final priority = ref.watch(settingsProvider).sourcePriority;
  // One compact availability mask keeps this provider reactive without
  // rebuilding on every unrelated scorer state change (for example the
  // `refreshing` flag or latency values).
  final mask = ref.watch(
    adaptiveSourceScorerProvider.select(
      (state) => [
        for (final kind in RecommendationSourceKind.values)
          state.isAvailable(adaptiveKindForRecommendationSource(kind))
              ? '1'
              : '0',
      ].join(),
    ),
  );
  bool live(RecommendationSourceKind kind) =>
      mask[RecommendationSourceKind.values.indexOf(kind)] == '1';

  final timeout = ref.read(adaptiveProbeTimeoutProvider);
  final available = <RecommendationSourceKind, RecommendationSourceEntry>{};
  final pending = <Future<void>>[];

  void addNow(RecommendationSourceKind kind, RecommendationSourceEntry entry) {
    available[kind] = entry;
  }

  Future<void> addLater(
    RecommendationSourceKind kind,
    Future<RecommendationSourceEntry?> Function() load,
  ) {
    final future = load()
        .then((entry) {
          if (entry != null) available[kind] = entry;
        })
        .catchError((Object _) {
          // A source initializer may fail or time out; the remaining live
          // sources still form the cascade.
        });
    pending.add(future);
    return future;
  }

  if (live(RecommendationSourceKind.youtubeMusic)) {
    final ytMusic = ref.watch(youtubeMusicSourceProvider);
    addNow(
      RecommendationSourceKind.youtubeMusic,
      RecommendationSourceEntry(
        kind: RecommendationSourceKind.youtubeMusic,
        source: ytMusic,
        chartLoader: ytMusic.fetchChartsWithFallback,
        radioLoader: ytMusic.fetchRadio,
        relatedLoader: ytMusic.fetchRelated,
      ),
    );
  }

  if (live(RecommendationSourceKind.piped)) {
    unawaited(
      addLater(RecommendationSourceKind.piped, () async {
        final piped = await ref
            .watch(pipedSourceProvider.future)
            .timeout(timeout);
        return RecommendationSourceEntry(
          kind: RecommendationSourceKind.piped,
          source: piped,
          relatedLoader: piped is PipedSource ? piped.fetchRelated : null,
          relatedChainLoader: piped is PipedSource
              ? piped.fetchRelatedChain
              : null,
        );
      }),
    );
  }

  if (live(RecommendationSourceKind.deezer)) {
    final deezer = ref.watch(deezerSourceProvider);
    addNow(
      RecommendationSourceKind.deezer,
      RecommendationSourceEntry(
        kind: RecommendationSourceKind.deezer,
        source: deezer,
        chartLoader: deezer.fetchChart,
        artistRadioLoader: deezer.recommendForArtist,
        genreRadioLoader: deezer.recommendForGenre,
      ),
    );
  }

  // RusMp3 is the guaranteed open RF fallback. Search over hitmotop.com /
  // muzofond.fm answers genre, mood and artist-history queries even when
  // YouTube Music, InnerTube and SoundCloud are blocked, so it stays in the
  // cascade whenever the scorer has not marked it down.
  if (live(RecommendationSourceKind.rusmp3)) {
    unawaited(
      addLater(RecommendationSourceKind.rusmp3, () async {
        final rusMp3 = await ref
            .watch(rusMp3SourceProvider.future)
            .timeout(timeout);
        return RecommendationSourceEntry(
          kind: RecommendationSourceKind.rusmp3,
          source: rusMp3,
          // New releases collection first, popular-hits search as a backup.
          chartLoader: () async {
            if (rusMp3 is RusMp3Source) {
              final fresh = await rusMp3.fetchNew();
              if (fresh.isNotEmpty) return fresh;
            }
            return rusMp3.searchTracks('популярные хиты', limit: 25);
          },
          artistRadioLoader: rusMp3 is RusMp3Source
              ? rusMp3.fetchSimilar
              : null,
          genreRadioLoader: rusMp3 is RusMp3Source ? rusMp3.fetchGenre : null,
        );
      }),
    );
  }

  if (live(RecommendationSourceKind.soundcloud)) {
    unawaited(
      addLater(RecommendationSourceKind.soundcloud, () async {
        final soundcloud = await ref
            .watch(soundCloudSourceProvider.future)
            .timeout(timeout);
        final favoriteGenre = ref
            .watch(settingsProvider)
            .favoriteGenres
            .firstOrNull;
        return RecommendationSourceEntry(
          kind: RecommendationSourceKind.soundcloud,
          source: soundcloud,
          chartLoader: soundcloud is SoundCloudSource
              ? () => soundcloud.fetchGenreChart(favoriteGenre ?? 'pop')
              : null,
          relatedLoader: soundcloud is SoundCloudSource
              ? soundcloud.fetchRelated
              : null,
          genreRadioLoader: soundcloud is SoundCloudSource
              ? soundcloud.fetchGenreChart
              : null,
        );
      }),
    );
  }

  // Never hold the first wave on a slow initializer: YouTube Music and
  // Deezer are ready immediately, RusMp3 is quick, and a blocked Piped or
  // SoundCloud must not delay the fast fallback past the startup deadline.
  await Future.wait(pending)
      .timeout(const Duration(milliseconds: 1300), onTimeout: () => <void>[]);
  final order = recommendationSourceOrder(
    priority,
    available: available.keys.toSet(),
  );
  return RecommendationSources([
    for (final kind in order)
      if (available[kind] != null) available[kind]!,
  ]);
});
