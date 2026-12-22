import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/artist/presentation/artist_providers.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/utils/track_count_format.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

/// `true` when a stored artist name and a page name share at least one artist.
bool _matchesArtistName(String stored, String target) {
  final left = artistKeysOf(stored);
  final right = artistKeysOf(target);
  if (left.isEmpty || right.isEmpty) return false;
  for (final one in left) {
    for (final other in right) {
      if (one == other) return true;
    }
  }
  return false;
}

/// Artist page: header, actions, popular tracks and releases.
class ArtistScreen extends ConsumerWidget {
  /// Creates the artist page for [artist].
  const ArtistScreen({super.key, required this.artist});

  /// Artist name.
  final String artist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final name = artist.trim();
    final profileAsync = ref.watch(artistProfileProvider(artist));
    final releasesAsync = ref.watch(artistReleasesProvider(artist));
    final releases = releasesAsync.value ?? const <ArtistRelease>[];
    var data =
        profileAsync.value ??
        ArtistProfile(name: name, tracksLoading: name.isNotEmpty);
    if (data.avatarUrl == null) {
      for (final release in releases) {
        final art = release.artworkUrl;
        if (art != null && art.isNotEmpty) {
          data = data.withAvatar(art);
          break;
        }
      }
    }
    void retry() {
      ref.invalidate(artistProfileProvider(artist));
      ref.invalidate(artistReleasesProvider(artist));
    }

    return _ArtistPageFrame(
      title: artist,
      child: _ArtistContent(
        data: data,
        releases: releases,
        releasesLoading: releasesAsync.isLoading && name.isNotEmpty,
        tracksLoading:
            data.tracksLoading ||
            (profileAsync.isLoading && data.tracks.isEmpty && name.isNotEmpty),
        tracksFailed: profileAsync.hasError || data.tracksFailed,
        onRetry: retry,
        l10n: l10n,
      ),
    );
  }
}

/// Shared page frame: gradient background, top back bar and a bounded body.
class _ArtistPageFrame extends StatelessWidget {
  const _ArtistPageFrame({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canPop = Navigator.canPop(context);
    return Scaffold(
      backgroundColor: colors.surface,
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    colors.primary.withValues(alpha: 0.14),
                    colors.surface.withValues(alpha: 0.0),
                    colors.surface,
                  ],
                  stops: const [0.0, 0.42, 1.0],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 20, 0),
                  child: Row(
                    children: [
                      if (canPop)
                        IconButton(
                          key: const ValueKey('artist_back_button'),
                          tooltip: MaterialLocalizations.of(context)
                              .backButtonTooltip,
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: () => Navigator.maybePop(context),
                        )
                      else
                        const SizedBox(width: 8),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: child),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistLoading extends StatelessWidget {
  const _ArtistLoading({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox.square(
            dimension: 34,
            child: CircularProgressIndicator(strokeWidth: 3),
          ),
          const SizedBox(height: 16),
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _ArtistError extends StatelessWidget {
  const _ArtistError({
    required this.message,
    required this.retryLabel,
    required this.onRetry,
  });

  final String message;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.cloud_off_rounded,
                size: 34,
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('artist_retry_button'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(retryLabel),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtistContent extends ConsumerWidget {
  const _ArtistContent({
    required this.data,
    required this.releases,
    required this.releasesLoading,
    required this.tracksLoading,
    required this.tracksFailed,
    required this.onRetry,
    required this.l10n,
  });

  final ArtistProfile data;
  final List<ArtistRelease> releases;
  final bool releasesLoading;
  final bool tracksLoading;
  final bool tracksFailed;
  final VoidCallback onRetry;
  final AppLocalizations l10n;

  void _playTracks(
    WidgetRef ref,
    BuildContext context,
    List<SourceTrack> list,
  ) {
    if (list.isEmpty) return;
    ref.read(playbackProvider.notifier).playAll(list);
    context.push('/player');
  }

  Future<void> _toggleLike(
    WidgetRef ref,
    BuildContext context,
    bool currentlyLiked,
  ) async {
    final name = data.name.trim();
    if (name.isEmpty) return;
    final repo = ref.read(likedArtistsRepositoryProvider);
    final bool nextLiked;
    if (currentlyLiked) {
      await repo.remove(name);
      nextLiked = false;
    } else {
      nextLiked = await repo.toggle(name);
    }
    if (!context.mounted) return;
    ref.invalidate(likedArtistsProvider);
    ref.invalidate(dislikedArtistsProvider);
    try {
      await ref
          .read(mySpaceProvider.notifier)
          .handleArtistLike(name, liked: nextLiked);
    } catch (_) {
      // Recommendations may be unavailable in isolated widget tests.
    }
  }

  Future<void> _toggleDislike(
    WidgetRef ref,
    BuildContext context,
    bool currentlyDisliked,
  ) async {
    final name = data.name.trim();
    if (name.isEmpty) return;
    final repo = ref.read(dislikedArtistsRepositoryProvider);
    final bool nextDisliked;
    if (currentlyDisliked) {
      await repo.remove(name);
      nextDisliked = false;
    } else {
      nextDisliked = await repo.toggle(name);
    }
    if (!context.mounted) return;
    ref.invalidate(likedArtistsProvider);
    ref.invalidate(dislikedArtistsProvider);
    try {
      await ref
          .read(mySpaceProvider.notifier)
          .handleArtistDislike(name, disliked: nextDisliked);
    } catch (_) {
      // Recommendations may be unavailable in isolated widget tests.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final likedRows =
        ref.watch(likedArtistsProvider).value ?? const <LikedArtist>[];
    final dislikedRows =
        ref.watch(dislikedArtistsProvider).value ?? const <DislikedArtist>[];
    final liked = likedRows.any(
      (row) =>
          _matchesArtistName(row.name, data.name) ||
          _matchesArtistName(row.key, data.name),
    );
    final disliked = dislikedRows.any(
      (row) =>
          _matchesArtistName(row.name, data.name) ||
          _matchesArtistName(row.key, data.name),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final horizontal = wide ? 40.0 : 20.0;
        final tracks = data.tracks;
        final albums = releases
            .where((release) => release.kind == ArtistReleaseKind.album)
            .toList(growable: false);
        final singles = releases
            .where((release) => release.kind == ArtistReleaseKind.single)
            .toList(growable: false);
        final onPlay = tracks.isEmpty
            ? null
            : () => _playTracks(ref, context, tracks);
        final onShuffle = tracks.isEmpty
            ? null
            : () {
                final shuffled = [...tracks]..shuffle();
                _playTracks(ref, context, shuffled);
              };
        final onWave = tracks.isEmpty
            ? null
            : () => _playTracks(ref, context, tracks);
        return ListView(
          padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 36),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ArtistHeader(
                      profile: data,
                      wide: wide,
                      l10n: l10n,
                      onPlay: onPlay,
                      onShuffle: onShuffle,
                      onWave: onWave,
                      liked: liked,
                      disliked: disliked,
                      onLike: data.name.trim().isEmpty
                          ? null
                          : () => _toggleLike(ref, context, liked),
                      onDislike: data.name.trim().isEmpty
                          ? null
                          : () => _toggleDislike(ref, context, disliked),
                    ),
                    if (tracks.isNotEmpty) ...[
                      const SizedBox(height: 32),
                      _SectionTitle(text: l10n.artistPopular),
                      const SizedBox(height: 10),
                      if (data.tracksLoading && tracks.length < 20)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 6),
                          child: LinearProgressIndicator(minHeight: 2),
                        ),
                      for (var i = 0; i < tracks.length; i++)
                        _ArtistTrackTile(
                          index: i,
                          track: tracks[i],
                          onTap: () {
                            ref
                                .read(playbackProvider.notifier)
                                .playAll(tracks, index: i);
                            context.push('/player');
                          },
                        ),
                    ] else if (tracksLoading) ...[
                      const SizedBox(height: 32),
                      _SectionTitle(text: l10n.artistPopular),
                      const SizedBox(height: 10),
                      const _TracksSkeleton(),
                    ] else if (tracksFailed) ...[
                      const SizedBox(height: 28),
                      _ArtistError(
                        message: l10n.artistEmpty,
                        retryLabel: l10n.searchRetry,
                        onRetry: onRetry,
                      ),
                    ],
                    if (releasesLoading) ...[
                      _ReleaseSkeletonSection(
                        sectionKey: 'albums',
                        title: l10n.artistAlbums,
                      ),
                      const SizedBox(height: 28),
                      _ReleaseSkeletonSection(
                        sectionKey: 'singles',
                        title: l10n.artistSingles,
                      ),
                    ] else ...[
                      if (albums.isNotEmpty) ...[
                        const SizedBox(height: 28),
                        _ReleaseSection(
                          sectionKey: 'albums',
                          title: l10n.artistAlbums,
                          releases: albums,
                          artistName: data.name,
                          l10n: l10n,
                        ),
                      ],
                      if (singles.isNotEmpty) ...[
                        const SizedBox(height: 28),
                        _ReleaseSection(
                          sectionKey: 'singles',
                          title: l10n.artistSingles,
                          releases: singles,
                          artistName: data.name,
                          l10n: l10n,
                        ),
                      ],
                    ],
                    if (tracks.isEmpty &&
                        !tracksLoading &&
                        !tracksFailed &&
                        !releasesLoading &&
                        releases.isEmpty) ...[
                      const SizedBox(height: 28),
                      _ArtistError(
                        message: l10n.artistNoData,
                        retryLabel: l10n.searchRetry,
                        onRetry: onRetry,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ArtistHeader extends StatelessWidget {
  const _ArtistHeader({
    required this.profile,
    required this.wide,
    required this.l10n,
    required this.onPlay,
    required this.onShuffle,
    required this.onWave,
    required this.liked,
    required this.disliked,
    required this.onLike,
    required this.onDislike,
  });

  final ArtistProfile profile;
  final bool wide;
  final AppLocalizations l10n;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;
  final VoidCallback? onWave;
  final bool liked;
  final bool disliked;
  final VoidCallback? onLike;
  final VoidCallback? onDislike;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final subtitle = profile.tracks.isEmpty
        ? l10n.artistSubtitle
        : '${l10n.artistSubtitle} • '
              '${formatTrackCount(profile.tracks.length, languageCode: l10n.localeName)}';
    final actions = Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          key: const ValueKey('artist_play_button'),
          onPressed: onPlay,
          icon: const Icon(Icons.play_arrow_rounded, size: 20),
          label: Text(l10n.plListenAll),
        ),
        FilledButton.tonalIcon(
          key: const ValueKey('artist_shuffle_button'),
          onPressed: onShuffle,
          icon: const Icon(Icons.shuffle_rounded, size: 18),
          label: Text(l10n.artistShuffle),
        ),
        OutlinedButton.icon(
          key: const ValueKey('artist_wave_button'),
          onPressed: onWave,
          icon: const Icon(Icons.graphic_eq_rounded, size: 18),
          label: Text(l10n.artistWave),
        ),
        OutlinedButton.icon(
          key: const ValueKey('artist_like_button'),
          onPressed: onLike,
          style: OutlinedButton.styleFrom(
            foregroundColor: liked ? colors.error : null,
            side: BorderSide(
              color: liked
                  ? colors.error.withValues(alpha: 0.7)
                  : colors.outlineVariant,
            ),
          ),
          icon: Icon(
            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            size: 18,
          ),
          label: Text(liked ? l10n.artistLiked : l10n.artistLike),
        ),
        IconButton(
          key: const ValueKey('artist_dislike_button'),
          tooltip: disliked ? l10n.artistUndislike : l10n.artistDislike,
          onPressed: onDislike,
          style: IconButton.styleFrom(
            foregroundColor: disliked
                ? colors.primary
                : colors.onSurfaceVariant,
          ),
          icon: Icon(
            disliked ? Icons.thumb_down_rounded : Icons.thumb_down_outlined,
          ),
        ),
      ],
    );
    final nameStyle = theme.textTheme.headlineLarge?.copyWith(
      fontWeight: FontWeight.w800,
      height: 1.05,
      fontSize: wide ? 44 : 30,
    );
    final nameLink = ArtistLink(
      artist: profile.name,
      maxLines: 2,
      style: nameStyle,
    );
    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _ArtistAvatar(profile: profile, size: 172),
          const SizedBox(width: 30),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.artistSubtitle.toUpperCase(),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                nameLink,
                const SizedBox(height: 10),
                Text(
                  subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 22),
                actions,
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(child: _ArtistAvatar(profile: profile, size: 118)),
        const SizedBox(height: 18),
        Text(
          l10n.artistSubtitle.toUpperCase(),
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.primary,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        nameLink,
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        actions,
      ],
    );
  }
}

class _ArtistAvatar extends ConsumerWidget {
  const _ArtistAvatar({required this.profile, required this.size});

  final ArtistProfile profile;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final realPhoto = ref.watch(artistAvatarProvider(profile.name)).value;
    final avatar = (realPhoto != null && realPhoto.isNotEmpty)
        ? realPhoto
        : profile.avatarUrl;
    final initial = profile.name.trim().isEmpty
        ? '?'
        : profile.name.trim().characters.first.toUpperCase();
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.primary.withValues(alpha: 0.55),
            colors.primaryContainer,
          ],
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            color: colors.onPrimaryContainer,
            fontSize: size * 0.38,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: 0.22),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipOval(
        child: avatar != null && avatar.isNotEmpty
            ? CoverArt(
                url: avatar,
                radius: 0,
                memCacheWidth: 320,
                memCacheHeight: 320,
              )
            : fallback,
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 18,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        Text(
          text,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

/// One horizontal release shelf with desktop arrows, mouse-wheel scrolling
/// and a "Show all" toggle that expands every loaded release into a grid.
class _ReleaseSection extends StatefulWidget {
  const _ReleaseSection({
    required this.sectionKey,
    required this.title,
    required this.releases,
    required this.artistName,
    required this.l10n,
  });

  final String sectionKey;
  final String title;
  final List<ArtistRelease> releases;
  final String artistName;
  final AppLocalizations l10n;

  @override
  State<_ReleaseSection> createState() => _ReleaseSectionState();
}

class _ReleaseSectionState extends State<_ReleaseSection> {
  final ScrollController _controller = ScrollController();
  bool _expanded = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _controller.animateTo(
      target.toDouble(),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final position = _controller.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _controller.jumpTo(target.toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final releases = widget.releases;
    final canExpand = releases.length > 4;
    final showArrows = MediaQuery.sizeOf(context).width >= 768;
    return Column(
      key: ValueKey('artist_${widget.sectionKey}_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _SectionTitle(text: widget.title)),
            if (canExpand && !_expanded && showArrows) ...[
              IconButton(
                key: ValueKey('artist_prev_${widget.sectionKey}'),
                tooltip: MaterialLocalizations.of(context).previousPageTooltip,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_left_rounded),
                onPressed: () => _scrollBy(-(152 + 16) * 2),
              ),
              IconButton(
                key: ValueKey('artist_next_${widget.sectionKey}'),
                tooltip: MaterialLocalizations.of(context).nextPageTooltip,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_right_rounded),
                onPressed: () => _scrollBy((152 + 16) * 2),
              ),
            ],
            if (canExpand)
              TextButton(
                key: ValueKey('artist_show_all_${widget.sectionKey}'),
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(
                  _expanded
                      ? widget.l10n.artistShowLess
                      : widget.l10n.artistShowAll,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (_expanded)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 220,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 0.72,
            ),
            itemCount: releases.length,
            itemBuilder: (context, index) {
              final release = releases[index];
              return _ReleaseCard(
                title: release.title,
                artist: widget.artistName,
                artworkUrl: release.artworkUrl,
                year: release.releaseDate?.year,
                width: null,
                onTap: () => _openRelease(context, release),
              );
            },
          )
        else
          SizedBox(
            height: 228,
            child: Listener(
              onPointerSignal: _onPointerSignal,
              child: ListView.separated(
                controller: _controller,
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                itemCount: releases.length,
                separatorBuilder: (_, _) => const SizedBox(width: 16),
                itemBuilder: (context, index) {
                  final release = releases[index];
                  return _ReleaseCard(
                    title: release.title,
                    artist: widget.artistName,
                    artworkUrl: release.artworkUrl,
                    year: release.releaseDate?.year,
                    onTap: () => _openRelease(context, release),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  void _openRelease(BuildContext context, ArtistRelease release) {
    final base =
        '/artist/${Uri.encodeComponent(widget.artistName)}'
        '/album/${Uri.encodeComponent(release.title)}';
    final params = <String, String>{
      'source': release.source,
      if (release.id != null && release.id!.trim().isNotEmpty)
        'id': release.id!.trim(),
      if (release.artworkUrl != null && release.artworkUrl!.isNotEmpty)
        'artwork': release.artworkUrl!,
    };
    final query = Uri(queryParameters: params).query;
    context.push(query.isEmpty ? base : '$base?$query');
  }
}

/// Local loading placeholder for popular tracks while the first source
/// answers.
class _TracksSkeleton extends StatelessWidget {
  const _TracksSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget tile() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 180,
                  height: 12,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 110,
                  height: 10,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Column(
      key: const ValueKey('artist_tracks_loading'),
      children: [for (var i = 0; i < 3; i++) tile()],
    );
  }
}

/// Local skeleton shelf shown while catalogue releases load in background.
class _ReleaseSkeletonSection extends StatelessWidget {
  const _ReleaseSkeletonSection({
    required this.sectionKey,
    required this.title,
  });

  final String sectionKey;
  final String title;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget card() => Padding(
      padding: const EdgeInsets.only(right: 16),
      child: SizedBox(
        width: 152,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 144,
              height: 144,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: 112,
              height: 11,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      key: ValueKey('artist_${sectionKey}_loading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(text: title),
        const SizedBox(height: 14),
        SizedBox(
          height: 178,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            children: [for (var i = 0; i < 5; i++) card()],
          ),
        ),
      ],
    );
  }
}

class _ArtistTrackTile extends StatelessWidget {
  const _ArtistTrackTile({
    required this.index,
    required this.track,
    required this.onTap,
  });

  final int index;
  final SourceTrack track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final album = track.album?.trim();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        hoverColor: colors.primary.withValues(alpha: 0.08),
        splashColor: colors.primary.withValues(alpha: 0.12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: CoverArt(
                  url: track.artworkUrl,
                  artist: track.artist,
                  title: track.title,
                  size: 48,
                  radius: 0,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (album == null || album.isEmpty)
                      ArtistLink(
                        artist: track.artist,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 13,
                        ),
                        maxLines: 1,
                      )
                    else
                      Row(
                        children: [
                          Flexible(
                            child: ArtistLink(
                              artist: track.artist,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 13,
                              ),
                              maxLines: 1,
                            ),
                          ),
                          Text(
                            ' • ',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                          Flexible(
                            child: AlbumLink(
                              artist: track.artist,
                              album: track.album!,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 13,
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              if (track.duration != null) ...[
                const SizedBox(width: 12),
                Text(
                  _formatDuration(track.duration!),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Icon(
                Icons.play_arrow_rounded,
                size: 20,
                color: colors.onSurfaceVariant.withValues(alpha: 0.7),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({
    required this.title,
    required this.artworkUrl,
    required this.year,
    required this.onTap,
    this.artist,
    this.width = 152,
  });

  final String title;
  final String? artist;
  final String? artworkUrl;
  final int? year;
  final VoidCallback onTap;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cover = artworkUrl;
    final coverImage = cover != null && cover.isNotEmpty
        ? CoverArt(
            url: cover,
            artist: artist,
            title: title,
            radius: 0,
            memCacheWidth: 300,
            memCacheHeight: 300,
          )
        : ColoredBox(
            color: colors.surfaceContainerHigh,
            child: Icon(Icons.album_rounded, size: 46, color: colors.primary),
          );
    final squareCover = width == null
        ? AspectRatio(aspectRatio: 1, child: coverImage)
        : SizedBox.square(dimension: 144, child: coverImage);
    return SizedBox(
      key: ValueKey('artist_release_$title'),
      width: width,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: squareCover,
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              if (year != null) ...[
                const SizedBox(height: 3),
                Text(
                  '$year',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Tracks of one album opened from the artist page.
class AlbumTracksScreen extends ConsumerWidget {
  /// Creates the album track list for [artist] and [album].
  const AlbumTracksScreen({
    super.key,
    required this.artist,
    required this.album,
    this.releaseId,
    this.source,
    this.artworkUrl,
  });

  /// Album artist.
  final String artist;

  /// Album title.
  final String album;

  /// Catalogue collection id, when the release came from a catalogue.
  final String? releaseId;

  /// Catalogue name (`itunes` or `deezer`), when known.
  final String? source;

  /// Native artwork of the catalogue release, when known.
  final String? artworkUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final query = (
      artist: artist,
      album: album,
      source: source,
      id: releaseId,
      artworkUrl: artworkUrl,
    );
    final tracks = ref.watch(artistAlbumTracksProvider(query));
    final colors = Theme.of(context).colorScheme;
    return _ArtistPageFrame(
      title: album,
      child: tracks.when(
        loading: () => _ArtistLoading(label: l10n.artistLoading),
        error: (_, _) => _ArtistError(
          message: l10n.artistTracksEmpty,
          retryLabel: l10n.searchRetry,
          onRetry: () => ref.invalidate(artistAlbumTracksProvider(query)),
        ),
        data: (list) {
          if (list.isEmpty) {
            return _ArtistError(
              message: l10n.artistTracksEmpty,
              retryLabel: l10n.searchRetry,
              onRetry: () => ref.invalidate(artistAlbumTracksProvider(query)),
            );
          }
          final albumArtist = albumDisplayArtist(artist, list);
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (artworkUrl != null && artworkUrl!.isNotEmpty) ...[
                            CoverArt(
                              url: artworkUrl,
                              artist: artist,
                              title: album,
                              size: 96,
                              radius: 14,
                            ),
                            const SizedBox(width: 16),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  album,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 6),
                                ArtistLink(
                                  artist: albumArtist,
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      for (var i = 0; i < list.length; i++)
                        _AlbumTrackTile(
                          index: i,
                          track: list[i],
                          onTap: () {
                            ref
                                .read(playbackProvider.notifier)
                                .playAll(list, index: i);
                            context.push('/player');
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AlbumTrackTile extends StatelessWidget {
  const _AlbumTrackTile({
    required this.index,
    required this.track,
    required this.onTap,
  });

  final int index;
  final SourceTrack track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        hoverColor: colors.primary.withValues(alpha: 0.08),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              CoverArt(
                url: track.artworkUrl,
                artist: track.artist,
                title: track.title,
                size: 48,
                radius: 10,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    ArtistLink(
                      artist: track.artist,
                      maxLines: 1,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (track.duration != null)
                Text(
                  _formatDuration(track.duration!),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatDuration(Duration value) {
  final minutes = value.inMinutes;
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}
