import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// Recommendation source kinds.
enum RecommendationSourceKind { youtubeMusic, soundcloud }

/// One source used to build recommendation waves.
final class RecommendationSourceEntry {
  /// Creates an entry.
  const RecommendationSourceEntry({
    required this.kind,
    required this.source,
    this.chartLoader,
    this.radioLoader,
  });

  /// Source kind.
  final RecommendationSourceKind kind;

  /// Search client.
  final MusicSource source;

  /// Loads chart/home tracks for the cold start, when the source supports it.
  final Future<List<SourceTrack>> Function()? chartLoader;

  /// Loads a YouTube Music Radio mix for a seed video id, when supported.
  final Future<List<SourceTrack>> Function(String videoId)? radioLoader;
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
/// YouTube Music has the richer related-tracks graph and play counts, so it
/// goes first. SoundCloud is the fallback. `soundcloudOnly` is an explicit
/// user choice and stays fixed.
List<RecommendationSourceKind> recommendationSourceOrder(
  SourcePriority priority, {
  Set<RecommendationSourceKind> available = const {
    RecommendationSourceKind.youtubeMusic,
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
  final available = <RecommendationSourceKind, RecommendationSourceEntry>{};
  final ytMusic = ref.watch(youtubeMusicSourceProvider);
  available[RecommendationSourceKind.youtubeMusic] = RecommendationSourceEntry(
    kind: RecommendationSourceKind.youtubeMusic,
    source: ytMusic,
    chartLoader: ytMusic.fetchChartsWithFallback,
    radioLoader: ytMusic.fetchRadio,
  );
  try {
    final soundcloud = await ref.watch(soundCloudSourceProvider.future);
    available[RecommendationSourceKind.soundcloud] = RecommendationSourceEntry(
      kind: RecommendationSourceKind.soundcloud,
      source: soundcloud,
    );
  } catch (_) {
    // SoundCloud may be unavailable; YouTube Music still works.
  }
  final order = recommendationSourceOrder(
    priority,
    available: available.keys.toSet(),
  );
  return RecommendationSources([for (final kind in order) available[kind]!]);
});
