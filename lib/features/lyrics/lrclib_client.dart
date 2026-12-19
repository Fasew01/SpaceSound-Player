import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:spacesound/core/utils/isolate_parse.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';

/// Client for `lrclib.net`: finds synced lyrics for a track (spec 8.5).
final class LrcLibClient {
  /// Creates the client.
  const LrcLibClient(this._dio);

  static final Uri _base = Uri.parse('https://lrclib.net/api/');

  final Dio _dio;

  /// Maximum allowed duration difference between a track and its lyrics.
  static const int durationToleranceSeconds = 6;

  /// Lyrics for the track, or `null` when LrcLib has nothing.
  Future<Lyrics?> fetch({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    Lyrics? plainFallback;
    final exact = await _get('/get', {
      'artist_name': artist,
      'track_name': title,
      if (duration != null && duration > Duration.zero)
        'duration': '${duration.inSeconds}',
    });
    if (_durationMatches(exact, duration)) {
      final found = _parse(exact);
      if (found != null && found.isSynced) {
        return _applyDurationOffset(found, exact, duration);
      }
      if (found != null) plainFallback = found;
    }

    final byNames = await _get('/search', {
      'track_name': title,
      'artist_name': artist,
    }, search: true);
    final names = _best(byNames, title, duration, relaxed: false);
    if (names != null) {
      if (names.isSynced) return names;
      plainFallback ??= names;
    }

    return plainFallback;
  }

  /// Smart lookup for reuploads: cleans tags, splits `artist - title`,
  /// tries the free-text search and caches nothing here (caching is done
  /// by the provider).
  Future<Lyrics?> fetchSmart({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    Lyrics? plainFallback;
    for (final candidate in _candidates(title, artist)) {
      final found = await fetch(
        title: candidate.title,
        artist: candidate.artist,
        duration: duration,
      );
      if (found == null) continue;
      if (found.isSynced) return found;
      plainFallback ??= found;
    }

    final cleaned = _clean(title);
    final byText = await _get(r'/search', {'q': cleaned}, search: true);
    final searched = _best(byText, cleaned, duration, relaxed: true);
    if (searched != null) {
      if (searched.isSynced) return searched;
      plainFallback ??= searched;
    }

    // LrcLib did not find anything — try the exact artist + clean title.
    final exact = await _get('/search', {
      'q': '$artist $cleaned',
    }, search: true);
    final exactSearched = _best(exact, cleaned, duration, relaxed: true);
    if (exactSearched != null) {
      if (exactSearched.isSynced) return exactSearched;
      plainFallback ??= exactSearched;
    }

    if (plainFallback != null) return plainFallback;
    return _lyricsOvh(artist: artist, title: cleaned);
  }

  /// Fallback to the free lyrics.ovh database: returns plain lyrics only.
  Future<Lyrics?> _lyricsOvh({
    required String artist,
    required String title,
  }) async {
    final path = _lyricsOvhPath(artist, title);
    if (path.isEmpty) return null;
    try {
      final response = await _dio.get<String>(
        path,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      final body = (response.data ?? '').trim();
      if (body.isEmpty) return null;
      final parsed = _parseLyricsOvh(body);
      if (parsed == null || parsed.isEmpty) return null;
      return Lyrics(lines: const [], plain: parsed);
    } on DioException {
      return null;
    }
  }

  String _lyricsOvhPath(String artist, String title) {
    final safeArtist = _lyricsOvhSafe(artist);
    final safeTitle = _lyricsOvhSafe(title);
    if (safeArtist.isEmpty || safeTitle.isEmpty) return '';
    return Uri.parse('https://lyrics.ovh/$safeArtist/$safeTitle').toString();
  }

  static String _lyricsOvhSafe(String value) {
    final raw = value.toLowerCase().trim();
    final joined = raw.replaceAll(RegExp(r'[^a-z0-9 ]'), ' ');
    return joined.trim().replaceAll(RegExp(r' +'), '-');
  }

  static String? _parseLyricsOvh(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      final lyrics = decoded['lyrics'];
      if (lyrics is String && lyrics.trim().isNotEmpty) {
        return lyrics.trim();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<dynamic> _get(
    String path,
    Map<String, String> query, {
    bool search = false,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '${_base.toString()}${path.replaceFirst('/', '')}',
        queryParameters: query,
        options: Options(
          // JSON is decoded on a background isolate.
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      final data = response.data;
      if (data is String) {
        if (data.trim().isEmpty) return null;
        return await decodeJsonInIsolate(data);
      }
      return data;
    } on DioException {
      return null;
    }
  }

  Lyrics? _parse(dynamic data) {
    if (data is! Map<String, dynamic>) return null;
    final synced = data['syncedLyrics'];
    if (synced is String && synced.trim().isNotEmpty) {
      final lines = LrcParser.parse(synced);
      if (lines.isNotEmpty) return Lyrics(lines: lines);
    }
    final plain = data['plainLyrics'];
    if (plain is String && plain.trim().isNotEmpty) {
      return Lyrics(lines: const [], plain: plain.trim());
    }
    return null;
  }

  /// Softly shifts the LRC timecodes when the chosen candidate is an album
  /// or radio edit whose length differs from the track by 2..6 seconds.
  Lyrics _applyDurationOffset(
    Lyrics lyrics,
    dynamic item,
    Duration? trackDuration,
  ) {
    if (!lyrics.isSynced ||
        trackDuration == null ||
        trackDuration <= Duration.zero) {
      return lyrics;
    }
    if (item is! Map) return lyrics;
    final seconds = (item['duration'] as num?)?.toInt();
    if (seconds == null || seconds <= 0) return lyrics;
    final diffSeconds = trackDuration.inSeconds - seconds;
    if (diffSeconds.abs() < 2 || diffSeconds.abs() > 6) return lyrics;
    final offset = Duration(seconds: diffSeconds);
    return Lyrics(
      lines: <LyricsLine>[
        for (final line in lyrics.lines)
          LyricsLine(line.time + offset, line.text),
      ],
      plain: lyrics.plain,
    );
  }

  bool _durationMatches(
    dynamic data,
    Duration? duration, {
    int toleranceSeconds = durationToleranceSeconds,
  }) {
    if (duration == null || duration <= Duration.zero) return true;
    if (data is! Map) return true;
    final seconds = (data['duration'] as num?)?.toInt();
    if (seconds == null) return true;
    return (seconds - duration.inSeconds).abs() <= toleranceSeconds;
  }

  Lyrics? _best(
    dynamic data,
    String title,
    Duration? duration, {
    required bool relaxed,
  }) {
    if (data is! List) return null;
    final wanted = _titleKey(title);
    if (wanted.isEmpty) return null;
    Lyrics? bestSynced;
    Lyrics? bestPlain;
    dynamic bestSyncedItem;
    var syncedDistance = 1 << 30;
    var plainDistance = 1 << 30;
    for (final item in data) {
      if (item is! Map<String, dynamic>) continue;
      final foundTitle = item['trackName'];
      if (foundTitle is! String) continue;
      final foundKey = _titleKey(foundTitle);
      if (foundKey.isEmpty) continue;
      final matches =
          foundKey == wanted ||
          (relaxed && (foundKey.contains(wanted) || wanted.contains(foundKey)));
      if (!matches) continue;
      // A synced/plain candidate whose length differs from the real track by
      // more than the tolerance is usually a remix, sped-up or live version.
      if (!_durationMatches(item, duration)) continue;
      final parsed = _parse(item);
      if (parsed == null) continue;
      final seconds = (item['duration'] as num?)?.toInt();
      final distance = duration != null && seconds != null
          ? (seconds - duration.inSeconds).abs()
          : 0;
      if (parsed.isSynced) {
        if (distance < syncedDistance) {
          bestSynced = parsed;
          bestSyncedItem = item;
          syncedDistance = distance;
        }
      } else if (distance < plainDistance) {
        bestPlain = parsed;
        plainDistance = distance;
      }
    }
    if (bestSynced != null) {
      bestSynced = _applyDurationOffset(bestSynced, bestSyncedItem, duration);
    }
    // Exact synced lines always win over plain text.
    return bestSynced ?? bestPlain;
  }

  List<({String title, String artist})> _candidates(
    String title,
    String artist,
  ) {
    final cleaned = _clean(title);
    final result = <({String title, String artist})>{};
    result.add((title: cleaned, artist: artist));
    result.add((title: title, artist: artist));

    for (final separator in const [' - ', ' — ', ' – ', ' -- ']) {
      if (!cleaned.contains(separator)) continue;
      final parts = cleaned.split(separator);
      if (parts.length < 2) continue;
      final left = _clean(parts.first);
      final right = _clean(parts.sublist(1).join(separator));
      result.add((title: right, artist: left));
      result.add((title: left, artist: right));
    }
    return result.toList();
  }

  String _clean(String value) {
    var v = value;
    // Remove co-author attributions: "(при уч. ...)", "[при уч. ...]",
    // "при уч. ...", "(совм. с ...)", "совм. с ...", "(feat. ...)", "ft. ...".
    v = v.replaceAll(
      RegExp(
        r'\s*(?:\((при уч\.|совм\. с|feat\.)[^)]*\)'
        r'|\[(?:при уч\.|совм\. с)[^\]]*\]'
        r'|(?:при уч\.|совм\. с|feat\.|ft\.)\s+\S.*)',
      ),
      '',
    );
    const tags =
        r'official|audio|lyrics|lyric|slowed|reverb|video|visualizer|explicit|'
        r'clean|hd|hq|4k|8k|remaster(?:ed)?|remix|rmx|mashup|bootleg|'
        r'sped\s*up|speed\s*up|nightcore|bass\s*boosted|tiktok|version|'
        r'live|acoustic|instrumental|karaoke|караоке|минус|cover|кавер|'
        r'премьера|клип|lyric\s+video|color\s+coded|m/?v';
    // Any bracket that contains a known tag is an upload suffix, not a title.
    v = v.replaceAll(
      RegExp('\\([^)]*(?:$tags)[^)]*\\)', caseSensitive: false),
      '',
    );
    v = v.replaceAll(
      RegExp('\\[[^\\]]*(?:$tags)[^\\]]*\\]', caseSensitive: false),
      '',
    );
    v = v.replaceAll(
      RegExp('\\{[^\\}]*(?:$tags)[^\\}]*\\}', caseSensitive: false),
      '',
    );
    // A trailing dash tag: "- Official Audio", "- Lyrics", "- HD", "- Remix".
    v = v.replaceAll(
      RegExp(
        '\\s*[-–—|]\\s*(?:$tags)(?:\\s+(?:version|edit|audio|video))?\\s*\$',
        caseSensitive: false,
      ),
      '',
    );
    // A plain trailing tag without a dash, e.g. "Song HD" or "Song Lyrics".
    v = v.replaceAll(
      RegExp(
        r'\s+(?:official\s+(?:music\s+)?(?:audio|video)|lyrics?|hd|hq|4k)\s*$',
        caseSensitive: false,
      ),
      '',
    );
    for (final tag in const [
      r'\s*feat\.?\s*',
      r'\s*ft\.?\s*',
      r'\s*\(feat\.?\s*',
      r'\s*[,\s]+&\s*',
    ]) {
      v = v.replaceAll(RegExp(tag, caseSensitive: false), ' ');
    }
    return v.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  String _titleKey(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*\]|\{.*?\}'), ' ')
      .replaceAll(RegExp(r'[^a-zа-яё0-9]+'), '')
      .trim();
}

/// LRCLIB provider adapter for the lyrics cascade.
final class LrcLibLyricsSource implements LyricsSource {
  /// Creates the adapter.
  const LrcLibLyricsSource(this._client);

  final LrcLibClient _client;

  @override
  String get id => 'lrclib';

  @override
  bool get providesSynced => true;

  @override
  Future<Lyrics?> fetchLyrics({
    required String title,
    required String artist,
    Duration? duration,
  }) => _client.fetchSmart(title: title, artist: artist, duration: duration);
}
