import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Library tab: likes and playback history from the local database.
class LibraryScreen extends ConsumerWidget {
  /// Creates the library tab.
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final likes = ref.watch(likesProvider);
    final history = ref.watch(recentHistoryProvider);
    final isEmpty =
        likes.value?.isEmpty == true && history.value?.isEmpty == true;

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

    return ScreenBody(
      title: l10n.navLibrary,
      child: ListView(
        children: [
          _SectionTitle(text: l10n.libraryLikes),
          ...likes.when(
            data: (rows) => [
              for (final row in rows)
                _TrackTile(
                  source: row.source,
                  sourceId: row.sourceId,
                  title: row.title,
                  artist: row.artist,
                ),
            ],
            loading: () => [const LinearProgressIndicator()],
            error: (error, _) => [Text('$error')],
          ),
          const SizedBox(height: 16),
          _SectionTitle(text: l10n.libraryHistory),
          ...history.when(
            data: (rows) => [
              for (final row in rows.take(50))
                _TrackTile(
                  source: row.source,
                  sourceId: row.sourceId,
                  title: row.title,
                  artist: row.artist,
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
  const _SectionTitle({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _TrackTile extends ConsumerWidget {
  const _TrackTile({
    required this.source,
    required this.sourceId,
    required this.title,
    required this.artist,
  });

  final String source;
  final String sourceId;
  final String title;
  final String artist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SpringTap(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.music_note),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () {
          final track = SourceTrack(
            source: source,
            id: sourceId,
            title: title,
            artist: artist,
          );
          ref.read(playbackProvider.notifier).playAll([track]);
          context.push('/player');
        },
      ),
    );
  }
}
