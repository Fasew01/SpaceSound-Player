import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/presentation/cosmic_orb.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/onboarding/presentation/onboarding_screen.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Start tab: endless recommendation queue with a mood switch (spec 8.3).
class MySpaceScreen extends ConsumerStatefulWidget {
  /// Creates the My Space tab.
  const MySpaceScreen({super.key});

  @override
  ConsumerState<MySpaceScreen> createState() => _MySpaceScreenState();
}

class _MySpaceScreenState extends ConsumerState<MySpaceScreen>
    with SingleTickerProviderStateMixin {
  late final Ticker _cosmosTicker;
  late final ValueNotifier<double> _cosmosTime = ValueNotifier<double>(0);
  double _cosmosBaseSeconds = 0;
  late final List<_Star> _stars = _createStars();

  @override
  void initState() {
    super.initState();
    // One continuous clock drives the starfield and the orb. The elapsed time
    // is kept in seconds, with no loop reset and no separate breath controller.
    _cosmosTicker = createTicker(_onCosmosTick);
    Future.microtask(_loadFirstPage);
  }

  void _onCosmosTick(Duration elapsed) {
    _cosmosTime.value = _cosmosBaseSeconds + elapsed.inMicroseconds / 1000000.0;
  }

  void _syncCosmosTicker(bool playing) {
    if (playing) {
      if (!_cosmosTicker.isActive) _cosmosTicker.start();
    } else if (_cosmosTicker.isActive) {
      // Keep the current phase: pausing must not jump the rings.
      _cosmosBaseSeconds = _cosmosTime.value;
      _cosmosTicker.stop();
    }
  }

  void _loadFirstPage() {
    final state = ref.read(mySpaceProvider);
    if (state.tracks.isEmpty && !state.loading) {
      ref.read(mySpaceProvider.notifier).loadMore();
    }
  }

  @override
  void dispose() {
    _cosmosTicker.dispose();
    _cosmosTime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Activates the queue watcher that keeps 5 wave tracks ready.
    ref.watch(waveAutoRefillProvider);
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final likes = ref.watch(likesProvider);
    if (!likes.hasValue) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!settings.onboardingDone && (likes.value?.isEmpty ?? true)) {
      return const OnboardingScreen();
    }
    final state = ref.watch(mySpaceProvider);
    final playing = ref.watch(playbackProvider.select((s) => s.playing));
    final current = ref.watch(playbackProvider.select((s) => s.current));
    final artworkLikes = ref.watch(likesWithArtworkProvider);
    final history = ref.watch(recentHistoryProvider);
    final playlists = ref.watch(playlistsProvider);

    _syncCosmosTicker(playing);

    final accent = _accentColor(state.mood);
    final trackLabel = current != null
        ? '${current.title} — ${current.artist}'
        : (state.tracks.isEmpty ? l10n.mySpaceEmptyTitle : l10n.mySpaceLaunch);
    final quickCards = _quickCards(
      context: context,
      l10n: l10n,
      likesCount: artworkLikes.value?.length ?? 0,
      historyCount: history.value?.length ?? 0,
      playlists: playlists.value ?? const <Playlist>[],
    );

    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: AnimatedBuilder(
              animation: _cosmosTime,
              builder: (context, _) => CustomPaint(
                painter: _StarfieldPainter(
                  progress: (_cosmosTime.value % 24.0) / 24.0,
                  stars: _stars,
                ),
              ),
            ),
          ),
        ),
        ScreenBody(
          title: l10n.navMySpace,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final desktop =
                  constraints.maxWidth >= 1000 && constraints.maxHeight >= 620;
              final orbSize = desktop
                  ? math.max(
                      240.0,
                      math.min(
                        constraints.maxWidth * 0.42,
                        constraints.maxHeight - 310,
                      ),
                    )
                  : math.max(
                      170.0,
                      math.min(
                        constraints.maxWidth * 0.7,
                        constraints.maxHeight * 0.58,
                      ),
                    );

              final stage = _WaveStage(
                orb: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _cosmosTime,
                    builder: (context, _) => CosmicOrb(
                      size: orbSize,
                      time: _cosmosTime.value,
                      playing: playing,
                      mood: state.mood,
                      onTap: () => _launchWave(state),
                      showPlayAlways: !desktop,
                    ),
                  ),
                ),
                trackLabel: trackLabel,
                accent: accent,
                l10n: l10n,
                onTune: () => _openTuneSheet(
                  context,
                  state,
                  ref.read(mySpaceProvider.notifier),
                  l10n,
                ),
                onQueue: () => _openQueueSheet(context, state, l10n),
              );

              if (desktop) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: Center(child: stage)),
                    const SizedBox(height: 8),
                    _QuickAccessRow(
                      cards: quickCards,
                      height: 108,
                      cardWidth: 236,
                    ),
                  ],
                );
              }

              return SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 4),
                    stage,
                    const SizedBox(height: 18),
                    _QuickAccessRow(
                      cards: quickCards,
                      height: 96,
                      cardWidth: 210,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Starts the wave, pauses it, or loads the first page when it is empty.
  void _launchWave(MySpaceState state) {
    if (state.tracks.isEmpty) {
      ref.read(mySpaceProvider.notifier).loadMore();
      return;
    }
    final playback = ref.read(playbackProvider.notifier);
    final snapshot = ref.read(playbackProvider);
    if (snapshot.wave && snapshot.current != null) {
      playback.togglePlay();
    } else {
      playback.playAll(state.tracks, index: 0, wave: true);
    }
  }

  List<_QuickCardData> _quickCards({
    required BuildContext context,
    required AppLocalizations l10n,
    required int likesCount,
    required int historyCount,
    required List<Playlist> playlists,
  }) {
    final pinned = playlists.where((p) => p.isPinned).toList()
      ..sort((a, b) => a.pinnedOrder!.compareTo(b.pinnedOrder!));
    final cards = <_QuickCardData>[
      _QuickCardData(
        title: l10n.libraryLikes,
        subtitle: l10n.plTracks(likesCount),
        icon: Icons.favorite_rounded,
        colors: const [Color(0xFF8C5CFF), Color(0xFF3F51B5)],
        onTap: () => context.go('/library/likes'),
      ),
      _QuickCardData(
        title: l10n.mySpaceQuickRecent,
        subtitle: l10n.plTracks(historyCount),
        icon: Icons.history_rounded,
        colors: const [Color(0xFF1F3A5F), Color(0xFF0B1E33)],
        onTap: () => context.go('/library/history'),
      ),
      for (final playlist in pinned.take(PlaylistsController.maxPinned))
        _QuickCardData(
          title: playlist.name,
          subtitle: l10n.plTracks(playlist.tracks.length),
          icon: Icons.queue_music_rounded,
          colors: const [Color(0xFF2A2F45), Color(0xFF141826)],
          artworkUrl: playlist.tracks.isEmpty
              ? null
              : playlist.tracks.first.artworkUrl,
          coverPath: playlist.coverPath,
          onTap: () => context.go('/library/playlists/${playlist.id}'),
        ),
    ];
    if (pinned.length < PlaylistsController.maxPinned) {
      cards.add(
        _QuickCardData(
          key: const ValueKey('my_space_pin_playlist'),
          title: l10n.plPinHome,
          subtitle: l10n.plTracks(playlists.length),
          icon: Icons.push_pin_outlined,
          colors: const [Color(0xFF2A2F45), Color(0xFF141826)],
          onTap: () => _openPinPlaylistDialog(context),
        ),
      );
    }
    return cards;
  }

  Future<void> _openPinPlaylistDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Consumer(
        builder: (context, ref, _) {
          final l10n = AppLocalizations.of(context);
          final playlists =
              ref.watch(playlistsProvider).value ?? const <Playlist>[];
          final available = playlists
              .where((p) => !p.isPinned)
              .toList(growable: false);
          final pinnedCount = playlists.where((p) => p.isPinned).length;
          return AlertDialog(
            title: Text(l10n.plPinDialogTitle),
            content: SizedBox(
              width: 360,
              child: available.isEmpty
                  ? Text(l10n.plNoPlaylistsToPin)
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: available.length,
                      itemBuilder: (context, index) {
                        final playlist = available[index];
                        return ListTile(
                          key: ValueKey('pin_choice_${playlist.id}'),
                          contentPadding: EdgeInsets.zero,
                          leading: CoverArt(
                            url: playlist.tracks.isEmpty
                                ? null
                                : playlist.tracks.first.artworkUrl,
                            filePath: playlist.coverPath,
                            size: 42,
                            radius: 8,
                          ),
                          title: Text(
                            playlist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(l10n.plTracks(playlist.tracks.length)),
                          trailing: const Icon(Icons.push_pin_outlined),
                          onTap: () async {
                            if (pinnedCount >= PlaylistsController.maxPinned) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(l10n.plPinLimit)),
                              );
                              return;
                            }
                            final ok = await ref
                                .read(playlistsProvider.notifier)
                                .togglePinned(playlist.id);
                            if (!ok && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(l10n.plPinLimit)),
                              );
                              return;
                            }
                            if (dialogContext.mounted) {
                              Navigator.of(dialogContext).pop();
                            }
                          },
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  context.go('/library');
                },
                child: Text(l10n.plGoLibrary),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(l10n.plCancel),
              ),
            ],
          );
        },
      ),
    );
  }

  void _openTuneSheet(
    BuildContext context,
    MySpaceState state,
    MySpaceController notifier,
    AppLocalizations l10n,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0B0E17),
      showDragHandle: true,
      sheetAnimationStyle: const AnimationStyle(
        duration: Motion.slow,
        reverseDuration: Motion.base,
        curve: Motion.spring,
        reverseCurve: Motion.settle,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        // A Consumer rebuilds the open sheet, so a chip repaints at once.
        return Consumer(
          builder: (context, sheetRef, _) {
            final current = sheetRef.watch(mySpaceProvider);
            return SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.mySpaceTune,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                              // Always in the tree: no conditional swap can
                              // race the animation and hide the button while
                              // filters are active.
                              Visibility(
                                visible: current.hasActiveFilters,
                                maintainSize: true,
                                maintainAnimation: true,
                                maintainState: true,
                                child: TextButton(
                                  key: const ValueKey('my_space_reset_button'),
                                  onPressed: current.hasActiveFilters
                                      ? () => notifier.setFilters(
                                          mood: Mood.any,
                                          vocal: VocalFilter.any,
                                          language: LanguageFilter.any,
                                          familiarity: Familiarity.balance,
                                        )
                                      : null,
                                  child: Text(l10n.mySpaceReset),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => Navigator.pop(context),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _FilterGroup(
                            title: l10n.mySpaceFilterMood,
                            children: Mood.values.map((m) {
                              final label = switch (m) {
                                Mood.any => l10n.moodAny,
                                Mood.calm => l10n.moodCalm,
                                Mood.energy => l10n.moodEnergy,
                                Mood.sad => l10n.mySpaceSad,
                                Mood.focus => l10n.moodFocus,
                                Mood.night => l10n.moodNight,
                                Mood.drive => l10n.mySpaceDrive,
                              };
                              return _NeonChip(
                                label: label,
                                selected: current.mood == m,
                                onTap: () => notifier.setMood(m),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          _FilterGroup(
                            title: l10n.mySpaceFilterCharacter,
                            children: VocalFilter.values.map((v) {
                              final label = switch (v) {
                                VocalFilter.any => l10n.mySpaceAny,
                                VocalFilter.vocal => l10n.mySpaceVocal,
                                VocalFilter.remix => l10n.mySpaceRemix,
                              };
                              return _NeonChip(
                                label: label,
                                selected: current.vocal == v,
                                onTap: () => notifier.setFilters(vocal: v),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          _FilterGroup(
                            title: l10n.mySpaceFilterLanguage,
                            children: LanguageFilter.values.map((v) {
                              final label = switch (v) {
                                LanguageFilter.any => l10n.mySpaceAny,
                                LanguageFilter.ru => l10n.mySpaceRu,
                                LanguageFilter.foreign => l10n.mySpaceForeign,
                              };
                              return _NeonChip(
                                label: label,
                                selected: current.language == v,
                                onTap: () => notifier.setFilters(language: v),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          _FilterGroup(
                            title: l10n.mySpaceFilterFamiliarity,
                            children: Familiarity.values.map((v) {
                              final label = switch (v) {
                                Familiarity.favorites => l10n.mySpaceFavorites,
                                Familiarity.balance => l10n.mySpaceBalance,
                                Familiarity.discover => l10n.mySpaceDiscover,
                              };
                              return _NeonChip(
                                label: label,
                                selected: current.familiarity == v,
                                onTap: () =>
                                    notifier.setFilters(familiarity: v),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openQueueSheet(
    BuildContext context,
    MySpaceState state,
    AppLocalizations l10n,
  ) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: const AnimationStyle(
        duration: Motion.slow,
        reverseDuration: Motion.base,
        curve: Motion.spring,
        reverseCurve: Motion.settle,
      ),
      builder: (context) {
        final wide = MediaQuery.sizeOf(context).width > 800;
        return ListView.builder(
          itemCount: state.tracks.length,
          itemBuilder: (context, index) {
            final track = state.tracks[index];
            return SpringTap(
              child: ListTile(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: wide ? 20 : 16,
                  vertical: wide ? 6 : 0,
                ),
                leading: CoverArt(
                  url: track.artworkUrl,
                  size: wide ? 56 : 40,
                  radius: 10,
                ),
                title: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: wide ? Theme.of(context).textTheme.titleMedium : null,
                ),
                subtitle: ArtistLink(artist: track.artist, maxLines: 1),
                onTap: () {
                  ref
                      .read(playbackProvider.notifier)
                      .playAll(state.tracks, index: index);
                  Navigator.pop(context);
                },
              ),
            );
          },
        );
      },
    );
  }
}

Color _accentColor(Mood mood) {
  switch (mood) {
    case Mood.any:
      return const Color(0xFF8AB4F8);
    case Mood.calm:
    case Mood.focus:
      return const Color(0xFF00E5FF);
    case Mood.energy:
    case Mood.drive:
      return const Color(0xFFFFB300);
    case Mood.sad:
    case Mood.night:
      return const Color(0xFFB388FF);
  }
}

/// Orb, status line and the wave controls underneath it.
class _WaveStage extends StatelessWidget {
  const _WaveStage({
    required this.orb,
    required this.trackLabel,
    required this.accent,
    required this.l10n,
    required this.onTune,
    required this.onQueue,
  });

  final Widget orb;
  final String trackLabel;
  final Color accent;
  final AppLocalizations l10n;
  final VoidCallback onTune;
  final VoidCallback onQueue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        orb,
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: Motion.base,
          switchInCurve: Motion.settle,
          switchOutCurve: Motion.settle,
          child: Text(
            trackLabel,
            key: ValueKey(trackLabel),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              color: accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 14),
        // Both pills stay on one compact line; FittedBox protects narrow
        // Android widths from overflowing instead of wrapping into a second row.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _StagePill(
                key: const ValueKey('my_space_tune'),
                icon: Icons.tune,
                label: l10n.mySpaceTune,
                onTap: onTune,
              ),
              const SizedBox(width: 10),
              _StagePill(
                key: const ValueKey('my_space_queue'),
                icon: Icons.queue_music_rounded,
                label: l10n.mySpaceQueue,
                onTap: onQueue,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Compact translucent outlined pill used under the wave label.
class _StagePill extends StatelessWidget {
  const _StagePill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white.withValues(alpha: 0.88),
        backgroundColor: Colors.white.withValues(alpha: 0.055),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
        shape: const StadiumBorder(),
      ),
    );
  }
}

/// Data for one compact quick-access card.
final class _QuickCardData {
  const _QuickCardData({
    this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.colors,
    required this.onTap,
    this.artworkUrl,
    this.coverPath,
  });

  final Key? key;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> colors;
  final VoidCallback onTap;
  final String? artworkUrl;
  final String? coverPath;
}

/// Horizontal row of likes, recent tracks and user playlists.
class _QuickAccessRow extends StatelessWidget {
  const _QuickAccessRow({
    required this.cards,
    required this.height,
    required this.cardWidth,
  });

  final List<_QuickCardData> cards;
  final double height;
  final double cardWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gaps = math.max(0, cards.length - 1) * 12.0;
          final total = cards.length * cardWidth + gaps;
          if (total <= constraints.maxWidth) {
            // A short row sits symmetrically in the middle of the content.
            return Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < cards.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    SizedBox(
                      width: cardWidth,
                      child: _QuickAccessCard(
                        key: cards[i].key,
                        data: cards[i],
                      ),
                    ),
                  ],
                ],
              ),
            );
          }
          // Desktop window narrower than the full row (e.g. 1024x680):
          // shrink all cards equally so none of them disappears off screen.
          const minCardWidth = 156.0;
          final fitted = (constraints.maxWidth - gaps) / cards.length;
          if (fitted >= minCardWidth) {
            return Row(
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      width: fitted,
                      child: _QuickAccessCard(
                        key: cards[i].key,
                        data: cards[i],
                      ),
                    ),
                  ),
                ],
              ],
            );
          }
          return ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            itemCount: cards.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              return SizedBox(
                width: cardWidth,
                child: _QuickAccessCard(
                  key: cards[index].key,
                  data: cards[index],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _QuickAccessCard extends StatelessWidget {
  const _QuickAccessCard({super.key, required this.data});

  final _QuickCardData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final artwork = data.artworkUrl;
    final coverPath = data.coverPath;
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: data.onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child:
                      (coverPath != null && coverPath.isNotEmpty) ||
                          (artwork != null && artwork.isNotEmpty)
                      ? CoverArt(url: artwork, filePath: coverPath, radius: 0)
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: data.colors,
                            ),
                          ),
                          child: Icon(data.icon, color: Colors.white, size: 26),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      data.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One background star. Positions are computed once, never per frame.
final class _Star {
  const _Star({
    required this.x,
    required this.y,
    required this.radius,
    required this.base,
    required this.phase,
    required this.color,
  });

  final double x;
  final double y;
  final double radius;
  final double base;
  final double phase;
  final Color color;
}

List<_Star> _createStars() {
  final rng = math.Random(42);
  return List<_Star>.generate(170, (i) {
    final choice = rng.nextInt(3);
    return _Star(
      x: rng.nextDouble(),
      y: rng.nextDouble(),
      base: 0.25 + rng.nextDouble() * 0.75,
      phase: i * 0.73,
      radius: 0.4 + rng.nextDouble() * 1.3,
      color: switch (choice) {
        0 => const Color(0xFFFFFFFF),
        1 => const Color(0xFF90CAF9),
        _ => const Color(0xFFFFE082),
      },
    );
  });
}

class _StarfieldPainter extends CustomPainter {
  _StarfieldPainter({required this.progress, required this.stars});

  final double progress;
  final List<_Star> stars;

  @override
  void paint(Canvas canvas, Size size) {
    final starPaint = Paint();
    for (final star in stars) {
      final twinkle =
          0.55 + 0.45 * math.sin(progress * math.pi * 2 + star.phase);
      starPaint.color = star.color.withValues(
        alpha: (star.base * twinkle).clamp(0.0, 1.0),
      );
      canvas.drawCircle(
        Offset(star.x * size.width, star.y * size.height),
        star.radius,
        starPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StarfieldPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _FilterGroup extends StatelessWidget {
  const _FilterGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: children),
      ],
    );
  }
}

class _NeonChip extends StatelessWidget {
  const _NeonChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      scale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: Motion.base,
        curve: Motion.spring,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF7C4DFF).withValues(alpha: 0.2)
              : const Color(0xFF141A2A),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? const Color(0xFF7C4DFF)
                : const Color(0xFF7C4DFF).withValues(alpha: 0.4),
            width: selected ? 2 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF7C4DFF) : const Color(0xB3FFFFFF),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
