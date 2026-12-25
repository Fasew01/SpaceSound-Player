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

/// Persisted index of the lyrics variant chosen with the switch button.
///
/// The value is saved next to the lyrics timing offset, so the same text
/// version opens again on the next launch. It is clamped by the current
/// variant count at read time.
final class LyricsVariantNotifier extends Notifier<int> {
  /// Creates the notifier for [track].
  LyricsVariantNotifier(this.track);

  /// Track whose lyrics variant is chosen.
  final SourceTrack track;

  @override
  int build() {
    try {
      return ref
          .read(settingsRepositoryProvider)
          .loadLyricsVariant(track.title, track.artist);
    } catch (_) {
      return 0;
    }
  }

  /// Switches to the next variant of [count] and saves the choice.
  Future<void> next(int count) async {
    if (count <= 1) return;
    final next = (state + 1) % count;
    state = next;
    try {
      await ref
          .read(settingsRepositoryProvider)
          .saveLyricsVariant(track.title, track.artist, next);
    } catch (_) {
      // Settings storage may be unavailable in tests.
    }
  }
}

/// Chosen lyrics variant index for a track.
final lyricsVariantProvider =
    NotifierProvider.family<LyricsVariantNotifier, int, SourceTrack>(
      LyricsVariantNotifier.new,
    );

/// Fresh lyrics variants for one track from the network, best first.
///
/// The lookup runs even when the track came from the local lyrics cache, so
/// the switch button works for liked and already played tracks too.
final _remoteLyricsVariantsProvider = FutureProvider.autoDispose
    .family<List<Lyrics>, SourceTrack>((ref, track) async {
      final cascade = ref.watch(lyricsCascadeProvider);
      try {
        return await cascade.resolveVariants(
          title: track.title,
          artist: track.artist,
          album: track.album,
          duration: track.duration,
        );
      } catch (_) {
        return const <Lyrics>[];
      }
    });

/// All lyrics variants for one track, best first.
///
/// A cached synced text shows at once, while the fresh list loads in the
/// background; then the fresh list (best first) is used, so the switch button
/// appears for any track that has more than one record on LRCLIB. The cached
/// text stays in the list when LRCLIB no longer returns it. A saved non-zero
/// index keeps the chosen version after a restart.
final lyricsVariantsProvider = FutureProvider.autoDispose
    .family<List<Lyrics>, SourceTrack>((ref, track) async {
      var savedVariant = 0;
      try {
        savedVariant = ref
            .read(settingsRepositoryProvider)
            .loadLyricsVariant(track.title, track.artist);
      } catch (_) {
        savedVariant = 0;
      }
      final cache = ref.watch(lyricsCacheRepositoryProvider);
      // A cached synced text shows at once; the network list loads next to it
      // and arrives through this same provider.
      final fresh = ref.watch(_remoteLyricsVariantsProvider(track));
      final freshFuture = ref.watch(
        _remoteLyricsVariantsProvider(track).future,
      );
      final cached = await cache.read(track.source, track.id);
      final hasSyncedCache =
          cached != null && cached.isSynced && savedVariant == 0;

      List<Lyrics> remote;
      if (hasSyncedCache) {
        final ready = fresh.asData?.value;
        if (ready == null) return <Lyrics>[cached];
        remote = ready;
      } else {
        try {
          remote = await freshFuture;
        } catch (_) {
          remote = const <Lyrics>[];
        }
      }

      final variants = _merge(remote, cached: cached);
      if (variants.isEmpty) {
        return cached == null ? const <Lyrics>[] : <Lyrics>[cached];
      }
      final first = variants.first;
      if (savedVariant == 0 &&
          (cached == null || _lyricsKey(cached) != _lyricsKey(first))) {
        await cache.write(track.source, track.id, first);
      }
      return variants;
    });

/// Joins the fresh list with the cached text, without duplicates.
///
/// The fresh order wins. The cached text stays at the end only when no fresh
/// record has the same content.
List<Lyrics> _merge(List<Lyrics> remote, {Lyrics? cached}) {
  final seen = <String>{};
  final result = <Lyrics>[];
  for (final item in remote) {
    if (item.isEmpty) continue;
    if (!seen.add(_lyricsKey(item))) continue;
    result.add(item);
  }
  if (cached != null && !cached.isEmpty && seen.add(_lyricsKey(cached))) {
    result.add(cached);
  }
  return result;
}

String _lyricsKey(Lyrics lyrics) => lyrics.isSynced
    ? 's:${lyrics.lines.map((line) => '${line.time.inMilliseconds}:${line.text}').join('|')}'
    : 'p:${lyrics.plain ?? ''}';

/// Lyrics for one track. `null` means no provider has lyrics.
final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, SourceTrack>((
  ref,
  track,
) async {
  final variants = await ref.watch(lyricsVariantsProvider(track).future);
  if (variants.isEmpty) return null;
  final index = ref.watch(lyricsVariantProvider(track));
  return variants[index % variants.length];
});
