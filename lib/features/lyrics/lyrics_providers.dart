import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/lyrics/genius_client.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lrclib_client.dart';
import 'package:spacesound/features/lyrics/lyrics_cache_repository.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// LrcLib client.
final lrcLibClientProvider = Provider<LrcLibClient>(
  (ref) => LrcLibClient(ref.watch(dioProvider)),
);

/// Genius client (public frontend search, no API key).
final geniusLyricsProvider = Provider<GeniusLyricsProvider>(
  (ref) => GeniusLyricsProvider(ref.watch(dioProvider)),
);

/// Lyrics cascade: synced LRC sources first, then Genius as the smart reserve.
final lyricsCascadeProvider = Provider<LyricsCascade>(
  (ref) => LyricsCascade([
    LrcLibLyricsSource(ref.watch(lrcLibClientProvider)),
    ref.watch(geniusLyricsProvider),
  ]),
);

/// Local lyrics cache.
final lyricsCacheRepositoryProvider = Provider<LyricsCacheRepository>(
  (ref) => LyricsCacheRepository(ref.watch(databaseProvider)),
);

/// Shared manual lyrics timing offset (seconds) for one track.
///
/// Every lyrics view (compact preview, wide panel and fullscreen on desktop
/// and Android) watches this provider, so a change in one view applies to all
/// of them at once. The value is persisted per track title and artist.
final class LyricsOffsetNotifier extends Notifier<double> {
  /// Creates the notifier for [title] and [artist].
  LyricsOffsetNotifier(this.title, this.artist);

  /// Track title used for the persisted offset key.
  final String title;

  /// Track artist used for the persisted offset key.
  final String artist;

  @override
  double build() {
    try {
      return ref
          .read(settingsRepositoryProvider)
          .loadLyricsOffset(title, artist);
    } catch (_) {
      return 0.0;
    }
  }

  /// Shifts the lyrics by [delta] seconds and persists the new value.
  Future<void> adjust(double delta) async {
    final next = state + delta;
    state = next;
    try {
      await ref
          .read(settingsRepositoryProvider)
          .saveLyricsOffset(title, artist, next);
    } catch (_) {
      // Settings storage may be unavailable in tests.
    }
  }
}

/// Manual lyrics timing offset in seconds for a track.
final lyricsOffsetProvider =
    NotifierProvider.family<
      LyricsOffsetNotifier,
      double,
      ({String title, String artist})
    >((arg) => LyricsOffsetNotifier(arg.title, arg.artist));

/// Lyrics for one track. `null` means no provider has lyrics.
final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, SourceTrack>((
  ref,
  track,
) async {
  final cache = ref.watch(lyricsCacheRepositoryProvider);
  final cached = await cache.read(track.source, track.id);
  // Synced lyrics are final. A cached plain text is returned only if no
  // provider can upgrade it to timed LRC lines.
  if (cached != null && cached.isSynced) return cached;

  final cascade = ref.watch(lyricsCascadeProvider);
  Lyrics? lyrics;
  try {
    lyrics = await cascade.resolve(
      title: track.title,
      artist: track.artist,
      duration: track.duration,
    );
  } catch (_) {
    lyrics = null;
  }
  if (lyrics != null) {
    await cache.write(track.source, track.id, lyrics);
    return lyrics;
  }
  return cached;
});
