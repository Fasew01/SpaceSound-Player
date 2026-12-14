import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Library tab: likes and playback history from the local database.
class LibraryScreen extends ConsumerWidget {
  /// Creates the library tab.
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final likes = ref.watch(likesWithArtworkProvider);
    final history = ref.watch(recentHistoryProvider);
    final isEmpty =
        likes.value?.isEmpty == true && history.value?.isEmpty == true;
    final wide = MediaQuery.sizeOf(context).width > 800;

    if (isEmpty) {
      return ScreenBody(
        title: l10n.navLibrary,
        child: EmptyState(
          icon: Icons.library_music_outlined,
          title: l10n.libraryEmptyTitle,
          body: l10n.libraryEmptyBody,
        ),
      );
    }

    final likedTracks = [
      for (final row in likes.value ?? const [])
        SourceTrack(
          source: row.source,
          id: row.sourceId,
          title: row.title,
          artist: row.artist,
          artworkUrl: row.artworkUrl,
        ),
    ];

    return ScreenBody(
      title: l10n.navLibrary,
      child: ListView(
        children: [
          _SectionTitle(text: l10n.libraryLikes, wide: wide),
          ...likes.when(
            data: (rows) => [
              for (var index = 0; index < rows.length; index++)
                _TrackTile(
                  artworkUrl: rows[index].artworkUrl,
                  title: rows[index].title,
                  artist: rows[index].artist,
                  wide: wide,
                  onTap: () {
                    // Tapping any like starts the whole list from that track.
                    ref
                        .read(playbackProvider.notifier)
                        .playAll(likedTracks, index: index);
                    context.push('/player');
                  },
                ),
            ],
            loading: () => [const LinearProgressIndicator()],
            error: (error, _) => [Text('$error')],
          ),
          const SizedBox(height: 16),
          _SectionTitle(text: l10n.libraryHistory, wide: wide),
          ...history.when(
            data: (rows) => [
              for (final row in rows.take(50))
                _TrackTile(
                  title: row.title,
                  artist: row.artist,
                  wide: wide,
                  onTap: () {
                    final track = SourceTrack(
                      source: row.source,
                      id: row.sourceId,
                      title: row.title,
                      artist: row.artist,
                    );
                    ref.read(playbackProvider.notifier).playAll([track]);
                    context.push('/player');
                  },
                ),
            ],
            loading: () => [const LinearProgressIndicator()],
            error: (error, _) => [Text('$error')],
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.text, this.wide = false});

  final String text;
  final bool wide;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: wide ? 12 : 8),
    child: Text(
      text,
      style: wide
          ? Theme.of(context).textTheme.titleLarge
          : Theme.of(context).textTheme.titleSmall,
    ),
  );
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.title,
    required this.artist,
    required this.onTap,
    this.artworkUrl,
    this.wide = false,
  });

  final String? artworkUrl;
  final String title;
  final String artist;
  final VoidCallback onTap;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      child: ListTile(
        contentPadding: wide
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
            : EdgeInsets.zero,
        leading: artworkUrl == null
            ? Icon(Icons.music_note, size: wide ? 40 : 24)
            : CoverArt(url: artworkUrl, size: wide ? 56 : 44, radius: 10),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: wide ? Theme.of(context).textTheme.titleMedium : null,
        ),
        subtitle: Text(
          artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: wide ? Theme.of(context).textTheme.bodyMedium : null,
        ),
        onTap: onTap,
      ),
    );
  }
}
