import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/artist/presentation/artist_providers.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

/// Onboarding artist picker shown on first launch.
///
/// The chosen artists are stored as recommendation seeds, so My Space tunes
/// its wave to the user's taste from the very first track.
class OnboardingScreen extends ConsumerStatefulWidget {
  /// Creates the screen.
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _selected = <String>{};
  String _query = '';

  /// Curated multi-genre popular artists with real photos from Deezer.
  static const List<String> _artists = <String>[
    'The Weeknd',
    'Taylor Swift',
    'Billie Eilish',
    'Ed Sheeran',
    'Drake',
    'Ariana Grande',
    'Eminem',
    'Rihanna',
    'Coldplay',
    'Imagine Dragons',
    'Linkin Park',
    'Dua Lipa',
    'Post Malone',
    'Kanye West',
    'SZA',
    'Bad Bunny',
    'Баста',
    'Скриптонит',
  ];

  @override
  void initState() {
    super.initState();
    try {
      _selected.addAll(ref.read(settingsProvider).favoriteArtists);
    } catch (_) {
      // Isolated tests may not provide settings.
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<String> get _visibleArtists {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _artists;
    return [
      for (final artist in _artists)
        if (artist.toLowerCase().contains(query)) artist,
    ];
  }

  void _toggle(String artist) {
    setState(() {
      if (_selected.contains(artist)) {
        _selected.remove(artist);
      } else {
        _selected.add(artist);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final visible = _visibleArtists;
    final query = _query.trim();
    final canAddQuery =
        query.isNotEmpty &&
        !_artists.any((a) => a.toLowerCase() == query.toLowerCase()) &&
        !_selected.any((a) => a.toLowerCase() == query.toLowerCase());

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.onboardingTitle,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.onboardingSubtitle,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    key: const ValueKey('onboarding_search'),
                    controller: _searchController,
                    onChanged: (value) => setState(() => _query = value),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: l10n.onboardingSearchHint,
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  if (_selected.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      l10n.onboardingSelectedCount(_selected.length),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final artist in _selected)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: InputChip(
                                label: Text(
                                  artist,
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                                onPressed: () => _toggle(artist),
                                onDeleted: () => _toggle(artist),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final columns = box.maxWidth >= 520 ? 4 : 3;
                        final tileWidth =
                            (box.maxWidth - (columns - 1) * 8) / columns;
                        return SingleChildScrollView(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final artist in visible)
                                SizedBox(
                                  width: tileWidth,
                                  child: _ArtistPickTile(
                                    artist: artist,
                                    selected: _selected.contains(artist),
                                    onTap: () => _toggle(artist),
                                  ),
                                ),
                              if (canAddQuery)
                                SizedBox(
                                  width: tileWidth,
                                  child: _AddArtistTile(
                                    artist: query,
                                    onTap: () {
                                      _toggle(query);
                                      _searchController.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: FilledButton(
                          key: const ValueKey('onboarding_start'),
                          onPressed: _finish,
                          child: Text(
                            l10n.onboardingStart,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: OutlinedButton(
                          key: const ValueKey('onboarding_skip'),
                          onPressed: _skip,
                          child: Text(
                            l10n.onboardingSkip,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _finish() {
    final notifier = ref.read(settingsProvider.notifier);
    notifier.setFavoriteArtists(_selected.toList());
    notifier.setFavoriteGenres(const <String>[]);
    notifier.setOnboardingDone(true);
    context.go('/');
  }

  void _skip() {
    final notifier = ref.read(settingsProvider.notifier);
    notifier.setOnboardingDone(true);
    context.go('/');
  }
}

/// Round artist photo tile with a selection check badge.
class _ArtistPickTile extends ConsumerWidget {
  const _ArtistPickTile({
    required this.artist,
    required this.selected,
    required this.onTap,
  });

  final String artist;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final avatar = ref.watch(artistAvatarProvider(artist)).value;
    return Material(
      color: selected
          ? colors.primaryContainer.withValues(alpha: 0.55)
          : colors.surfaceContainerHigh.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: ValueKey('onboarding_artist_$artist'),
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? colors.primary : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                    padding: const EdgeInsets.all(2),
                    child: ClipOval(
                      child: SizedBox.square(
                        dimension: 68,
                        child: _avatar(theme, avatar),
                      ),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: CircleAvatar(
                        radius: 11,
                        backgroundColor: colors.primary,
                        child: Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: colors.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                artist,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _avatar(ThemeData theme, String? url) {
    if (url != null && url.isNotEmpty) {
      return CoverArt(url: url, size: 68, radius: 0);
    }
    return ColoredBox(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Center(
        child: Text(
          artist.isEmpty ? '?' : artist.characters.first.toUpperCase(),
          style: theme.textTheme.titleLarge,
        ),
      ),
    );
  }
}

/// Extra tile shown when the live search query matches no curated artist.
class _AddArtistTile extends StatelessWidget {
  const _AddArtistTile({required this.artist, required this.onTap});

  final String artist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerHigh.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: ValueKey('onboarding_add_$artist'),
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.primaryContainer.withValues(alpha: 0.5),
                ),
                child: Icon(Icons.add_rounded, color: colors.primary, size: 30),
              ),
              const SizedBox(height: 8),
              Text(
                artist,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
