import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';

/// Keeps the `favoriteArtists` setting in sync with the unified liked-artists
/// table. Onboarding and Settings read this list; Search and Artist read the
/// table. Writing both from one place makes a picked artist immediately show
/// as liked everywhere.
void syncFavoriteArtistSetting(
  WidgetRef ref,
  String name, {
  bool liked = true,
}) {
  try {
    final current = List<String>.from(
      ref.read(settingsProvider).favoriteArtists,
    );
    final exists = current.any(
      (artist) => favoriteArtistNamesMatch(artist, name),
    );
    if (liked && !exists) {
      current.add(name.trim());
    } else if (!liked) {
      current.removeWhere((artist) => favoriteArtistNamesMatch(artist, name));
    } else {
      return;
    }
    ref.read(settingsProvider.notifier).setFavoriteArtists(current);
  } catch (_) {
    // Settings may be unavailable in isolated widget tests.
  }
}

/// Adds or removes [name] from the unified favorite-artist storage.
///
/// Returns the new liked state.
Future<bool> toggleFavoriteArtist(WidgetRef ref, String name) async {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return false;
  final repo = ref.read(likedArtistsRepositoryProvider);
  final nextLiked = await repo.toggle(trimmed);
  syncFavoriteArtistSetting(ref, trimmed, liked: nextLiked);
  ref.invalidate(likedArtistsProvider);
  ref.invalidate(dislikedArtistsProvider);
  try {
    await ref
        .read(mySpaceProvider.notifier)
        .handleArtistLike(trimmed, liked: nextLiked);
  } catch (_) {
    // Recommendations may be unavailable in isolated widget tests.
  }
  return nextLiked;
}

/// Removes [name] from the unified favorite-artist storage and settings.
Future<void> removeFavoriteArtist(WidgetRef ref, String name) async {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return;
  await ref.read(likedArtistsRepositoryProvider).remove(trimmed);
  syncFavoriteArtistSetting(ref, trimmed, liked: false);
  ref.invalidate(likedArtistsProvider);
  ref.invalidate(dislikedArtistsProvider);
  try {
    await ref
        .read(mySpaceProvider.notifier)
        .handleArtistLike(trimmed, liked: false);
  } catch (_) {
    // Recommendations may be unavailable in isolated widget tests.
  }
}

/// Replaces the liked-artist table with [names] (used by onboarding).
Future<void> replaceFavoriteArtists(
  WidgetRef ref,
  Iterable<String> names,
) async {
  final repo = ref.read(likedArtistsRepositoryProvider);
  final wanted = <String>[];
  final wantedKeys = <String>{};
  for (final name in names) {
    final trimmed = name.trim();
    final key = favoriteArtistKey(trimmed);
    if (key.isEmpty || !wantedKeys.add(key)) continue;
    wanted.add(trimmed);
  }
  final existing = await repo.all();
  for (final row in existing) {
    if (!wantedKeys.contains(favoriteArtistKey(row.name)) &&
        !wantedKeys.contains(favoriteArtistKey(row.key))) {
      await repo.remove(row.name);
    }
  }
  for (final name in wanted) {
    await repo.add(name);
  }
  ref.invalidate(likedArtistsProvider);
  ref.invalidate(dislikedArtistsProvider);
}
