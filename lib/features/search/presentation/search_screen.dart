import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/artist/presentation/artist_providers.dart';
import 'package:spacesound/features/artist/presentation/favorite_artists.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/search/presentation/search_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/track_context_menu.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Filters of the smart search results.
enum _SearchFilter { all, tracks, artists, albums }

/// Search tab with smart results from YouTube Music and SoundCloud.
class SearchScreen extends ConsumerStatefulWidget {
  /// Creates the search tab.
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  _SearchFilter _filter = _SearchFilter.all;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final query = ref.watch(searchQueryProvider);
    final results = ref.watch(searchResultsProvider);
    return ScreenBody(
      title: l10n.navSearch,
      showBackButton: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1440),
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
              const SizedBox(height: 8),
              SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _FilterChip(
                      key: const ValueKey('search_filter_all'),
                      label: l10n.searchFilterAll,
                      selected: _filter == _SearchFilter.all,
                      onTap: () => setState(() => _filter = _SearchFilter.all),
                    ),
                    const SizedBox(width: 8),
                    _FilterChip(
                      key: const ValueKey('search_filter_tracks'),
                      label: l10n.searchFilterTracks,
                      selected: _filter == _SearchFilter.tracks,
                      onTap: () =>
                          setState(() => _filter = _SearchFilter.tracks),
                    ),
                    const SizedBox(width: 8),
                    _FilterChip(
                      key: const ValueKey('search_filter_artists'),
                      label: l10n.searchFilterArtists,
                      selected: _filter == _SearchFilter.artists,
                      onTap: () =>
                          setState(() => _filter = _SearchFilter.artists),
                    ),
                    const SizedBox(width: 8),
                    _FilterChip(
                      key: const ValueKey('search_filter_albums'),
                      label: l10n.searchFilterAlbums,
                      selected: _filter == _SearchFilter.albums,
                      onTap: () =>
                          setState(() => _filter = _SearchFilter.albums),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Expanded(
                child: results.when(
                  data: (value) =>
                      _Results(results: value, query: query, filter: _filter),
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, _) => _ErrorRetry(
                    message: '$error',
                    onRetry: () => ref.invalidate(searchResultsProvider),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onSelected: (_) => onTap(),
    );
  }
}

class _Results extends ConsumerWidget {
  const _Results({
    required this.results,
    required this.query,
    required this.filter,
  });

  final SearchResults results;
  final String query;
  final _SearchFilter filter;

  /// Bottom inset so the global MiniPlayer never covers the last search hit.
  double _bottomInset(BuildContext context, bool hasMiniPlayer) {
    if (!hasMiniPlayer) return 8;
    final width = MediaQuery.sizeOf(context).width;
    final bar = width >= 900 ? 92.0 : (width >= 600 ? 76.0 : 68.0);
    return bar + 16;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final hasMiniPlayer = ref.watch(
      playbackProvider.select((state) => state.displayTrack != null),
    );
    final bottomPadding = EdgeInsets.only(
      bottom: _bottomInset(context, hasMiniPlayer),
    );
    if (query.trim().length < 2) {
      return EmptyState(
        icon: Icons.travel_explore,
        title: l10n.searchEmptyTitle,
        body: l10n.searchEmptyBody,
      );
    }
    if (results.isEmpty) {
      return EmptyState(
        icon: Icons.search_off,
        title: l10n.searchNothing,
        body: l10n.searchNothingHint,
      );
    }
    switch (filter) {
      case _SearchFilter.artists:
        if (results.artists.isEmpty) {
          return EmptyState(
            icon: Icons.person_search,
            title: l10n.searchNothing,
            body: l10n.searchNothingHint,
          );
        }
        return ListView.builder(
          padding: bottomPadding,
          itemCount: results.artists.length,
          itemBuilder: (context, index) => _ArtistTile(
            artist: results.artists[index],
            key: ValueKey('search_artist_${results.artists[index].name}'),
          ),
        );
      case _SearchFilter.albums:
        if (results.albums.isEmpty) {
          return EmptyState(
            icon: Icons.album_outlined,
            title: l10n.searchNothing,
            body: l10n.searchNothingHint,
          );
        }
        return ListView.builder(
          padding: bottomPadding,
          itemCount: results.albums.length,
          itemBuilder: (context, index) => _AlbumTile(
            album: results.albums[index],
            key: ValueKey('search_album_${results.albums[index].title}'),
          ),
        );
      case _SearchFilter.all:
      case _SearchFilter.tracks:
        final tracks = results.tracks;
        final card = results.artist;
        if (tracks.isEmpty && card == null) {
          return EmptyState(
            icon: Icons.search_off,
            title: l10n.searchNothing,
            body: l10n.searchNothingHint,
          );
        }
        final leading = card != null ? 1 : 0;
        return ListView.builder(
          padding: bottomPadding,
          itemCount: tracks.length + leading,
          itemBuilder: (context, index) {
            if (leading == 1 && index == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ArtistCard(artist: card!),
              );
            }
            final trackIndex = index - leading;
            return _TrackTile(
              track: tracks[trackIndex],
              all: tracks,
              index: trackIndex,
            );
          },
        );
    }
  }
}

class _ArtistCard extends ConsumerWidget {
  const _ArtistCard({required this.artist});

  final SearchArtistHit artist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final avatar =
        ref.watch(artistAvatarProvider(artist.name)).value ?? artist.artworkUrl;
    return Material(
      key: const ValueKey('search_artist_card'),
      color: colors.surfaceContainerHigh.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () =>
            context.push('/artist/${Uri.encodeComponent(artist.name)}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              ClipOval(child: CoverArt(url: avatar, size: 44, radius: 0)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      artist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${l10n.artistSubtitle} · ${artist.trackCount}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _ArtistLikeButton(name: artist.name),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArtistTile extends ConsumerWidget {
  const _ArtistTile({super.key, required this.artist});

  final SearchArtistHit artist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final avatar =
        ref.watch(artistAvatarProvider(artist.name)).value ?? artist.artworkUrl;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: ClipOval(child: CoverArt(url: avatar, size: 44, radius: 0)),
      title: Text(artist.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${l10n.artistSubtitle} · ${artist.trackCount}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ArtistLikeButton(name: artist.name),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
      onTap: () => context.push('/artist/${Uri.encodeComponent(artist.name)}'),
    );
  }
}

/// Favorite toggle backed by the unified liked-artist storage.
class _ArtistLikeButton extends ConsumerWidget {
  const _ArtistLikeButton({required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final likedRows =
        ref.watch(likedArtistsProvider).value ?? const <LikedArtist>[];
    final liked = likedRows.any(
      (row) =>
          favoriteArtistNamesMatch(row.name, name) ||
          favoriteArtistNamesMatch(row.key, name),
    );
    return IconButton(
      key: ValueKey('search_artist_like_$name'),
      tooltip: liked ? l10n.artistLiked : l10n.artistLike,
      visualDensity: VisualDensity.compact,
      icon: Icon(
        liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        color: liked ? colors.error : null,
      ),
      onPressed: () => toggleFavoriteArtist(ref, name),
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({super.key, required this.album});

  final SearchAlbumHit album;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: CoverArt(url: album.artworkUrl, size: 44, radius: 8),
      title: Text(album.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        album.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.push(
        '/artist/${Uri.encodeComponent(album.artist)}'
        '/album/${Uri.encodeComponent(album.title)}',
      ),
    );
  }
}

class _TrackTile extends ConsumerWidget {
  const _TrackTile({
    required this.track,
    required this.all,
    required this.index,
  });

  final SourceTrack track;
  final List<SourceTrack> all;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final wide = MediaQuery.sizeOf(context).width > 800;
    return SpringTap(
      child: ListTile(
        contentPadding: wide
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
            : const EdgeInsets.symmetric(horizontal: 4),
        leading: CoverArt(
          url: track.artworkUrl,
          artist: track.artist,
          title: track.title,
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
            track.artist.trim().isNotEmpty
                ? track.artist.trim()
                : _sourceName(track.source),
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
          ref.read(playbackProvider.notifier).playAll(all, index: index);
          context.push('/player');
        },
      ),
    );
  }

  static String _sourceName(String source) => switch (source) {
    'youtube' || 'youtube_music' => 'YouTube Music',
    'soundcloud' => 'SoundCloud',
    'audius' => 'Audius',
    'ru_mp3' || 'rusmp3' => 'RusMp3',
    _ => source,
  };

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
