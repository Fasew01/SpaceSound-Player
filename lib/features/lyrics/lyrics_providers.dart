import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lrclib_client.dart';
import 'package:spacesound/features/lyrics/lyrics_cache_repository.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// LrcLib client.
final lrcLibClientProvider = Provider<LrcLibClient>(
  (ref) => LrcLibClient(ref.watch(dioProvider)),
);

/// Local lyrics cache.
final lyricsCacheRepositoryProvider = Provider<LyricsCacheRepository>(
  (ref) => LyricsCacheRepository(ref.watch(databaseProvider)),
);

/// Lyrics for one track. `null` means LrcLib has none.
final lyricsProvider = FutureProvider.autoDispose
    .family<Lyrics?, SourceTrack>((ref, track) async {
      final cache = ref.watch(lyricsCacheRepositoryProvider);
      final cached = await cache.read(track.source, track.id);
      if (cached != null) return cached;

      final client = ref.watch(lrcLibClientProvider);
      final lyrics = await client.fetchSmart(
        title: track.title,
        artist: track.artist,
        duration: track.duration,
      );
      if (lyrics != null) {
        await cache.write(track.source, track.id, lyrics);
      }
      return lyrics;
    });
