import 'package:spacesound/features/lyrics/lrc_parser.dart';

const String _lyricsUploadTags =
    r'official|audio|lyrics?|lyric\s+video|video|visualizer|explicit|clean|'
    r'hd|hq|4k|8k|remaster(?:ed)?|remix|rmx|mashup|bootleg|slowed|reverb|'
    r'sped\s*up|speed\s*up|nightcore|bass\s*boosted|tiktok|version|live|'
    r'acoustic|instrumental|karaoke|караоке|минус|cover|кавер|премьера|'
    r'клип|color\s+coded|m/?v';

final RegExp _lyricsBracketTag = RegExp(
  r'[\(\[\{][^\)\]\}]*(?:' +
      _lyricsUploadTags +
      r'|feat\.?|ft\.?|featuring|при\s+уч\.?|совм\.?\s+с)[^\)\]\}]*[\)\]\}]',
  caseSensitive: false,
);

/// Removes upload tags from a lyrics query: `(Official Video)`, `(Audio)`,
/// `(feat. ...)`, `[Explicit]`, `remix`, and similar upload suffixes.
String cleanLyricsText(String value) {
  var v = value.trim();
  v = v.replaceAll(_lyricsBracketTag, ' ');
  // Plain feature attribution: "Song feat. Artist" / "Song ft Artist".
  v = v.replaceAll(
    RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s+.*$', caseSensitive: false),
    '',
  );
  // A trailing dash tag: "- Official Audio", "- Lyrics", "- Remix".
  v = v.replaceAll(
    RegExp(
      '\\s*[-–—|]\\s*(?:$_lyricsUploadTags)'
      r'(?:\s+(?:version|edit|audio|video|remix))?\s*$',
      caseSensitive: false,
    ),
    '',
  );
  // A plain trailing tag without a dash, e.g. "Song HD" or "Song Remix".
  v = v.replaceAll(
    RegExp(
      '\\s+(?:$_lyricsUploadTags|official\\s+(?:music\\s+)?(?:audio|video))'
      r'\s*$',
      caseSensitive: false,
    ),
    '',
  );
  // Repeat once for stacked suffixes like "Song (Audio) Remix".
  v = v.replaceAll(_lyricsBracketTag, ' ');
  v = v.replaceAll(
    RegExp(
      '\\s+(?:$_lyricsUploadTags|official\\s+(?:music\\s+)?(?:audio|video))'
      r'\s*$',
      caseSensitive: false,
    ),
    '',
  );
  return v.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// Normalized title key used to compare track and lyrics titles.
String lyricsTitleKey(String value) => value
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'\(.*?\)|\[.*?\]|\{.*?\}'), ' ')
    .replaceAll(RegExp(r'[^a-zа-я0-9]+'), '')
    .trim();

/// Normalized artist key. Two artists match only when these keys are equal,
/// so a same-named song by another artist is never accepted.
String lyricsArtistKey(String value) =>
    cleanLyricsText(value)
        .toLowerCase()
        .replaceAll('ё', 'е')
        .replaceAll(RegExp(r'[^a-zа-я0-9]+'), '')
        .trim();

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
    String? album,
    Duration? duration,
  });
}

/// A lyrics source that can return several versions of the text for one
/// track (for example several LRCLIB records with the same title).
///
/// The user can switch between them in the lyrics window; the chosen index is
/// saved per track.
abstract interface class VariantLyricsSource {
  /// All usable variants, best first.
  Future<List<Lyrics>> fetchLyricsVariants({
    required String title,
    required String artist,
    String? album,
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
    String? album,
    Duration? duration,
  }) async {
    final variants = await resolveVariants(
      title: title,
      artist: artist,
      album: album,
      duration: duration,
    );
    return variants.isEmpty ? null : variants.first;
  }

  /// Resolves every usable lyrics variant, best first.
  ///
  /// Sources that return timed lines decide the result; their variants stay
  /// switchable. Plain text is kept only when no source has timed lines.
  Future<List<Lyrics>> resolveVariants({
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  }) async {
    Lyrics? bestPlain;
    for (final source in sources.where((item) => item.providesSynced)) {
      final found = await _safeVariants(
        source,
        title: title,
        artist: artist,
        album: album,
        duration: duration,
      );
      if (found.isEmpty) continue;
      if (found.any((item) => item.isSynced)) {
        return <Lyrics>[
          for (final item in found)
            if (item.isSynced) item,
          for (final item in found)
            if (!item.isSynced) item,
        ];
      }
      for (final item in found) {
        bestPlain = _betterPlain(bestPlain, item);
      }
    }
    for (final source in sources.where((item) => !item.providesSynced)) {
      final found = await _safeVariants(
        source,
        title: title,
        artist: artist,
        album: album,
        duration: duration,
      );
      if (found.isEmpty) continue;
      if (found.any((item) => item.isSynced)) return found;
      for (final item in found) {
        bestPlain = _betterPlain(bestPlain, item);
      }
    }
    return bestPlain == null ? const <Lyrics>[] : <Lyrics>[bestPlain];
  }

  Future<List<Lyrics>> _safeVariants(
    LyricsSource source, {
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  }) async {
    try {
      if (source is VariantLyricsSource) {
        final list = await (source as VariantLyricsSource).fetchLyricsVariants(
          title: title,
          artist: artist,
          album: album,
          duration: duration,
        );
        return <Lyrics>[
          for (final item in list)
            if (!item.isEmpty) item,
        ];
      }
      final found = await source.fetchLyrics(
        title: title,
        artist: artist,
        album: album,
        duration: duration,
      );
      if (found == null || found.isEmpty) return const <Lyrics>[];
      return <Lyrics>[found];
    } catch (_) {
      return const <Lyrics>[];
    }
  }

  Lyrics _betterPlain(Lyrics? current, Lyrics candidate) {
    if (current == null) return candidate;
    final currentLength = (current.plain ?? '').length;
    final candidateLength = (candidate.plain ?? '').length;
    return candidateLength > currentLength ? candidate : current;
  }
}
