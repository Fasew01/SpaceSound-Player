import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/library/presentation/track_list_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Detail view for the "Likes" tile: the liked tracks in queue format.
class LibraryLikesView extends ConsumerWidget {
  const LibraryLikesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final likes = ref.watch(likesWithArtworkProvider);
    final tracks = <SourceTrack>[
      for (final row in likes.value ?? const <Like>[])
        SourceTrack(
          source: row.source,
          id: row.sourceId,
          title: row.title,
          artist: row.artist,
          artworkUrl: row.artworkUrl,
        ),
    ];
    return TrackListScreen(
      title: AppLocalizations.of(context).libraryLikes,
      tracks: tracks,
    );
  }
}

/// Detail view for the "History" tile: the recent tracks in queue format.
class LibraryHistoryView extends ConsumerWidget {
  const LibraryHistoryView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(recentHistoryProvider);
    final tracks = <SourceTrack>[
      for (final row in (history.value ?? const <HistoryEntry>[]).take(50))
        SourceTrack(
          source: row.source,
          id: row.sourceId,
          title: row.title,
          artist: row.artist,
        ),
    ];
    return TrackListScreen(
      title: AppLocalizations.of(context).libraryHistory,
      tracks: tracks,
    );
  }
}
