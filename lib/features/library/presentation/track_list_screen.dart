import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

/// Detail screen with a list of tracks in queue format and a "Play all"
/// button.
class TrackListScreen extends ConsumerWidget {
  /// Creates the detail screen for [tracks].
  const TrackListScreen({super.key, required this.tracks, this.title});

  /// Tracks in play order.
  final List<SourceTrack> tracks;

  /// Screen title. Defaults to the Library title.
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(title ?? l10n.navLibrary),
        actions: [
          TextButton(
            onPressed: () {
              ref.read(playbackProvider.notifier).playAll(tracks);
              context.push('/player');
            },
            child: Text(l10n.plListenAll),
          ),
        ],
      ),
      body: tracks.isEmpty
          ? Center(child: Text(l10n.plEmpty))
          : ListView.builder(
              itemCount: tracks.length,
              itemBuilder: (context, index) {
                final track = tracks[index];
                return ListTile(
                  leading: CoverArt(
                    url: track.artworkUrl,
                    artist: track.artist,
                    title: track.title,
                    size: 44,
                    radius: 8,
                  ),
                  title: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: ArtistLink(artist: track.artist, maxLines: 1),
                  onTap: () {
                    ref
                        .read(playbackProvider.notifier)
                        .playAll(tracks, index: index);
                    context.push('/player');
                  },
                );
              },
            ),
    );
  }
}
