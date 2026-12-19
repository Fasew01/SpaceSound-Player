import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/piped_source.dart';

/// Recommendation source kinds.
enum RecommendationSourceKind { youtubeMusic, piped, deezer, soundcloud }

/// One source used to build recommendation waves.
final class RecommendationSourceEntry {
  /// Creates an entry.
  const RecommendationSourceEntry({
    required this.kind,
    required this.source,
    this.chartLoader,
    this.radioLoader,
    this.relatedLoader,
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

  /// Loads an artist graph (seed top + related artists, Deezer).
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

/// Order of sources for recommendation waves.
///
/// The original YouTube Music graph (InnerTube JSON) goes first while its
/// lightweight API is reachable. When InnerTube is unavailable the cascade is
/// Piped `relatedStreams` -> Deezer artist graph -> SoundCloud as the last
/// resort. `soundcloudOnly` is an explicit user choice and stays fixed; the
/// manual Search screen keeps SoundCloud in full regardless.
List<RecommendationSourceKind> recommendationSourceOrder(
  SourcePriority priority, {
  Set<RecommendationSourceKind> available = const {
    RecommendationSourceKind.youtubeMusic,
    RecommendationSourceKind.piped,
    RecommendationSourceKind.deezer,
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
      RecommendationSourceKind.soundcloud,
    ],
  };
  return [
    for (final kind in order)
      if (available.contains(kind)) kind,
  ];
}

/// Recommendation sources for the current settings.
final recommendationSourcesProvider = FutureProvider<RecommendationSources>((
  ref,
) async {
  final priority = ref.watch(settingsProvider).sourcePriority;
  // InnerTube JSON availability is independent from googlevideo streams: the
  // recommendation graph stays on YouTube Music even when audio falls back.
  final innerTubeAvailable = ref.watch(
    adaptiveSourceScorerProvider.select(
      (state) => state.isAvailable(AdaptiveSourceKind.youtubeMusic),
    ),
  );
  final available = <RecommendationSourceKind, RecommendationSourceEntry>{};
  if (innerTubeAvailable) {
    final ytMusic = ref.watch(youtubeMusicSourceProvider);
    available[RecommendationSourceKind.youtubeMusic] =
        RecommendationSourceEntry(
          kind: RecommendationSourceKind.youtubeMusic,
          source: ytMusic,
          chartLoader: ytMusic.fetchChartsWithFallback,
          radioLoader: ytMusic.fetchRadio,
        );
  }
  try {
    final piped = await ref.watch(pipedSourceProvider.future);
    available[RecommendationSourceKind.piped] = RecommendationSourceEntry(
      kind: RecommendationSourceKind.piped,
      source: piped,
      relatedLoader: piped is PipedSource ? piped.fetchRelated : null,
    );
  } catch (_) {
    // Piped mirrors may be unavailable; Deezer and SoundCloud still work.
  }
  try {
    final deezer = ref.watch(deezerSourceProvider);
    available[RecommendationSourceKind.deezer] = RecommendationSourceEntry(
      kind: RecommendationSourceKind.deezer,
      source: deezer,
      chartLoader: deezer.fetchChart,
      artistRadioLoader: deezer.recommendForArtist,
    );
  } catch (_) {
    // Deezer may be unavailable; the next source in the cascade still works.
  }
  try {
    final soundcloud = await ref.watch(soundCloudSourceProvider.future);
    available[RecommendationSourceKind.soundcloud] = RecommendationSourceEntry(
      kind: RecommendationSourceKind.soundcloud,
      source: soundcloud,
    );
  } catch (_) {
    // SoundCloud may be unavailable; earlier sources still work.
  }
  final order = recommendationSourceOrder(
    priority,
    available: available.keys.toSet(),
  );
  return RecommendationSources([for (final kind in order) available[kind]!]);
});
