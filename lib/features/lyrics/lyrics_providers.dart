import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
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
