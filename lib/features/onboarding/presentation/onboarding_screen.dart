import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/artist/presentation/artist_providers.dart';
import 'package:spacesound/features/artist/presentation/favorite_artists.dart';
import 'package:spacesound/features/my_space/domain/cold_start.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/artist_hit.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

/// Onboarding artist picker shown on first launch and from settings.
///
/// The chosen artists are stored as recommendation seeds, so My Space tunes
/// its wave to the user's taste from the very first track. An empty search
/// field shows a curated starter list; typing two or more characters starts a
/// live artist search through YouTube Music, Deezer and iTunes.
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
  Timer? _debounceTimer;
  int _searchToken = 0;
  List<ArtistHit> _hits = const <ArtistHit>[];
  bool _searching = false;
  bool _searched = false;

  /// Debounce before a live artist search request.
  static const Duration _searchDebounce = Duration(milliseconds: 350);

  /// Minimum query length for a live artist search.
  static const int _minQueryLength = 2;

  /// Curated multi-genre popular artists for the app locale.
  ///
  /// Shared with the zero-signal cold start pool so onboarding picks and the
  /// first wave always come from the same starter artists.
  List<String> get _artists {
    var russian = false;
    try {
      final language = ref.read(settingsProvider).language;
      if (language == AppLanguage.ru) {
        russian = true;
      } else if (language == AppLanguage.en) {
        russian = false;
      } else {
        russian = ui.PlatformDispatcher.instance.locale.languageCode == 'ru';
      }
    } catch (_) {
      russian = ui.PlatformDispatcher.instance.locale.languageCode == 'ru';
    }
    return onboardingArtists(russian: russian);
  }

  @override
  void initState() {
    super.initState();
    try {
      _selected.addAll(ref.read(settingsProvider).favoriteArtists);
    } catch (_) {
      // Isolated tests may not provide settings.
    }
    unawaited(_loadLikedArtists());
  }

  /// The unified liked-artist table is the source of truth; onboarding also
  /// picks up artists liked later from Search or the Artist page.
  Future<void> _loadLikedArtists() async {
    try {
      final rows = await ref.read(likedArtistsRepositoryProvider).all();
      if (!mounted || rows.isEmpty) return;
      setState(() {
        for (final row in rows) {
          final name = row.name.trim();
          if (name.isEmpty) continue;
          final exists = _selected.any(
            (artist) => favoriteArtistNamesMatch(artist, name),
          );
          if (!exists) _selected.add(name);
        }
      });
    } catch (_) {
      // The database may be unavailable in isolated widget tests.
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  List<ArtistHit> get _displayedArtists {
    final query = _query.trim();
    if (query.isEmpty) {
      return [for (final artist in _artists) ArtistHit(name: artist)];
    }
    if (query.length < _minQueryLength) {
      final lower = query.toLowerCase();
      return [
        for (final artist in _artists)
          if (artist.toLowerCase().contains(lower)) ArtistHit(name: artist),
      ];
    }
    return _hits;
  }

  void _onQueryChanged(String value) {
    _debounceTimer?.cancel();
    final trimmed = value.trim();
    final token = ++_searchToken;
    setState(() {
      _query = value;
      _hits = const <ArtistHit>[];
      _searched = false;
      _searching = trimmed.length >= _minQueryLength;
    });
    if (trimmed.length < _minQueryLength) return;
    _debounceTimer = Timer(_searchDebounce, () => _runSearch(trimmed, token));
  }

  Future<void> _runSearch(String query, int token) async {
    List<ArtistHit> results = const <ArtistHit>[];
    try {
      results = await ref.read(artistSearchServiceProvider).search(query);
    } catch (_) {
      // A failed search leaves the manual add tile available.
    }
    if (!mounted || token != _searchToken) return;
    setState(() {
      _hits = results;
      _searching = false;
      _searched = true;
    });
  }

  void _clearSearch() {
    _debounceTimer?.cancel();
    _searchToken++;
    _searchController.clear();
    setState(() {
      _query = '';
      _hits = const <ArtistHit>[];
      _searching = false;
      _searched = false;
    });
  }

  bool _isSelected(String artist) =>
      _selected.any((picked) => favoriteArtistNamesMatch(picked, artist));

  void _toggle(String artist) {
    final name = artist.trim();
    if (name.isEmpty) return;
    setState(() {
      final existing = _selected
          .where((picked) => favoriteArtistNamesMatch(picked, name))
          .toList(growable: false);
      if (existing.isNotEmpty) {
        for (final picked in existing) {
          _selected.remove(picked);
        }
      } else {
        _selected.add(name);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final visible = _displayedArtists;
    final query = _query.trim();
    final canAddQuery =
        query.isNotEmpty &&
        !visible.any((hit) => favoriteArtistNamesMatch(hit.name, query)) &&
        !_isSelected(query);
    final nothingFound =
        query.length >= _minQueryLength &&
        !_searching &&
        _searched &&
        _hits.isEmpty;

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
                    onChanged: _onQueryChanged,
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
                              onPressed: _clearSearch,
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  if (_searching)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: LinearProgressIndicator(
                        key: ValueKey('onboarding_search_loading'),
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
                  if (nothingFound)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        l10n.onboardingNothingFound,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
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
                              for (final hit in visible)
                                SizedBox(
                                  width: tileWidth,
                                  child: _ArtistPickTile(
                                    artist: hit.name,
                                    avatarUrl: hit.avatarUrl,
                                    selected: _isSelected(hit.name),
                                    onTap: () => _toggle(hit.name),
                                  ),
                                ),
                              if (canAddQuery)
                                SizedBox(
                                  width: tileWidth,
                                  child: _AddArtistTile(
                                    artist: query,
                                    onTap: () {
                                      _toggle(query);
                                      _clearSearch();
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

  Future<void> _finish() async {
    final notifier = ref.read(settingsProvider.notifier);
    final selected = _selected.toList();
    notifier.setFavoriteArtists(selected);
    notifier.setFavoriteGenres(const <String>[]);
    notifier.setOnboardingDone(true);
    try {
      await replaceFavoriteArtists(ref, selected);
    } catch (_) {
      // The database may be unavailable in isolated widget tests.
    }
    if (!mounted) return;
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
    this.avatarUrl,
  });

  final String artist;
  final String? avatarUrl;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final provided = avatarUrl?.trim() ?? '';
    final avatar = provided.isNotEmpty
        ? provided
        : ref.watch(artistAvatarProvider(artist)).value;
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

/// Extra tile shown when the query matches no live or curated artist.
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
