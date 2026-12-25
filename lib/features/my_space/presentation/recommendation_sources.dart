import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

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
    this.artistTopLoader,
    this.artistRadioLoader,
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

  /// Loads the top-3 popular tracks of an onboarding artist (zero-signal
  /// cold start).
  final Future<List<SourceTrack>> Function(String artist)? artistTopLoader;

  /// Loads the artist graph (seed top + related artists' top tracks).
  final Future<List<SourceTrack>> Function(String artist)? artistRadioLoader;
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

/// Order of recommendation sources: YouTube Music first while it is reachable,
/// then the Deezer related/top graph. No open MP3 mirror, RusMp3 or
/// SoundCloud is ever used to generate recommendation lists, not even as a
/// fallback.
List<RecommendationSourceKind> recommendationSourceOrder(
  SourcePriority priority, {
  Set<RecommendationSourceKind> available = const {
    RecommendationSourceKind.youtubeMusic,
    RecommendationSourceKind.deezer,
  },
}) {
  const order = <RecommendationSourceKind>[
    RecommendationSourceKind.youtubeMusic,
    RecommendationSourceKind.deezer,
  ];
  return <RecommendationSourceKind>[
    for (final kind in order)
      if (available.contains(kind)) kind,
  ];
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

  final available = <RecommendationSourceKind, RecommendationSourceEntry>{};

  // Recommendations come only from YouTube Music (when reachable) and the
  // Deezer related/top graph. RusMp3, open MP3 mirrors, Piped and SoundCloud
  // are never used to generate the "My Wave" list.
  if (live(RecommendationSourceKind.youtubeMusic)) {
    final ytMusic = ref.watch(youtubeMusicSourceProvider);
    available[RecommendationSourceKind.youtubeMusic] =
        RecommendationSourceEntry(
          kind: RecommendationSourceKind.youtubeMusic,
          source: ytMusic,
          chartLoader: ytMusic.fetchChartsWithFallback,
          radioLoader: ytMusic.fetchRadio,
          relatedLoader: ytMusic.fetchRelated,
        );
  }

  if (live(RecommendationSourceKind.deezer)) {
    final deezer = ref.watch(deezerSourceProvider);
    available[RecommendationSourceKind.deezer] = RecommendationSourceEntry(
      kind: RecommendationSourceKind.deezer,
      source: deezer,
      // Zero-signal cold start is seeded strictly from onboarding artists'
      // `/artist/{id}/top?limit=3`; signaled waves use the artist graph.
      artistTopLoader: deezer.fetchArtistTopTracks,
      artistRadioLoader: deezer.recommendForArtist,
    );
  }

  final order = recommendationSourceOrder(
    priority,
    available: available.keys.toSet(),
  );
  return RecommendationSources([
    for (final kind in order)
      if (available[kind] != null) available[kind]!,
  ]);
});
