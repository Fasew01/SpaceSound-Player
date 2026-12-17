import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/search/presentation/search_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/track_context_menu.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Search tab with live SoundCloud results (spec 8.6).
class SearchScreen extends ConsumerWidget {
  /// Creates the search tab.
  const SearchScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final query = ref.watch(searchQueryProvider);
    final results = ref.watch(searchResultsProvider);

    return ScreenBody(
      title: l10n.navSearch,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            focusNode: searchFocusNode,
            decoration: InputDecoration(
              hintText: l10n.searchHint,
              prefixIcon: const Icon(Icons.search),
            ),
            textInputAction: TextInputAction.search,
            onChanged: ref.read(searchQueryProvider.notifier).setQuery,
          ),
          const SizedBox(height: 12),
          Expanded(
            child: results.when(
              data: (tracks) => _Results(tracks: tracks, query: query),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => _ErrorRetry(
                message: '$error',
                onRetry: () => ref.invalidate(searchResultsProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Results extends ConsumerWidget {
  const _Results({required this.tracks, required this.query});

  final List<SourceTrack> tracks;
  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (query.trim().length < 2) {
      return EmptyState(
        icon: Icons.travel_explore,
        title: l10n.searchEmptyTitle,
        body: l10n.searchEmptyBody,
      );
    }
    if (tracks.isEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: l10n.searchNothing,
        body: l10n.searchNothingHint,
      );
    }
    final wide = MediaQuery.sizeOf(context).width > 800;
    return ListView.builder(
      itemCount: tracks.length,
      itemBuilder: (context, index) {
        final track = tracks[index];
        return SpringTap(
          child: ListTile(
            contentPadding: wide
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
                : EdgeInsets.zero,
            leading: CoverArt(
              url: track.artworkUrl,
              size: wide ? 56 : 44,
              radius: 10,
            ),
            title: Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: wide ? Theme.of(context).textTheme.titleMedium : null,
            ),
            subtitle: Text(
              [
                track.artist,
                if (track.duration != null) _duration(track.duration!),
                if (track.isPreview) l10n.searchPreview,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SpringTap(
                  scale: 0.88,
                  child: IconButton(
                    tooltip: l10n.playerAddToQueue,
                    icon: const Icon(Icons.playlist_add),
                    onPressed: () =>
                        ref.read(playbackProvider.notifier).enqueue(track),
                  ),
                ),
                TrackContextMenu(
                  track: track,
                  onAddToQueue: () =>
                      ref.read(playbackProvider.notifier).enqueue(track),
                  onAddToPlaylist: () => addTrackToPlaylist(context, track),
                ),
              ],
            ),
            onTap: () {
              ref.read(playbackProvider.notifier).playAll(tracks, index: index);
              context.push('/player');
            },
          ),
        );
      },
    );
  }

  static String _duration(Duration value) =>
      '${value.inMinutes}:${value.inSeconds.remainder(60).toString().padLeft(2, '0')}';
}

class _ErrorRetry extends StatelessWidget {
  const _ErrorRetry({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off, size: 48),
          const SizedBox(height: 12),
          Text(
            message,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(onPressed: onRetry, child: Text(l10n.searchRetry)),
        ],
      ),
    );
  }
}
