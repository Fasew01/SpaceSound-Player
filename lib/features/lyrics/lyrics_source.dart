import 'package:spacesound/features/lyrics/lrc_parser.dart';

/// One lyrics provider in the cascade.
abstract interface class LyricsSource {
  /// Stable provider id.
  String get id;

  /// `true` when the source can return timed LRC lines.
  bool get providesSynced;

  /// Finds lyrics for the track, or `null` when the source has nothing.
  Future<Lyrics?> fetchLyrics({
    required String title,
    required String artist,
    Duration? duration,
  });
}

/// Smart lyrics cascade: synced LRC always wins over plain text.
///
/// Synced-capable sources are asked first. A plain answer from one source does
/// not stop the search: the remaining synced sources are still checked. Only
/// when no source has timed lines does the cascade return the best plain text.
final class LyricsCascade {
  /// Creates the cascade. [sources] are tried in order inside each phase.
  const LyricsCascade(this.sources);

  /// Ordered providers.
  final List<LyricsSource> sources;

  /// Resolves the best lyrics for the track.
  Future<Lyrics?> resolve({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    Lyrics? bestPlain;
    for (final source in sources.where((item) => item.providesSynced)) {
      final found = await _safeFetch(
        source,
        title: title,
        artist: artist,
        duration: duration,
      );
      if (found == null || found.isEmpty) continue;
      if (found.isSynced) return found;
      bestPlain = _betterPlain(bestPlain, found);
    }
    for (final source in sources.where((item) => !item.providesSynced)) {
      final found = await _safeFetch(
        source,
        title: title,
        artist: artist,
        duration: duration,
      );
      if (found == null || found.isEmpty) continue;
      if (found.isSynced) return found;
      bestPlain = _betterPlain(bestPlain, found);
    }
    return bestPlain;
  }

  Future<Lyrics?> _safeFetch(
    LyricsSource source, {
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    try {
      return await source.fetchLyrics(
        title: title,
        artist: artist,
        duration: duration,
      );
    } catch (_) {
      return null;
    }
  }

  Lyrics _betterPlain(Lyrics? current, Lyrics candidate) {
    if (current == null) return candidate;
    final currentLength = (current.plain ?? '').length;
    final candidateLength = (candidate.plain ?? '').length;
    return candidateLength > currentLength ? candidate : current;
  }
}
