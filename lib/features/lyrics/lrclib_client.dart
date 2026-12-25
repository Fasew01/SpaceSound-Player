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

  /// Maximum allowed duration difference between a track and a synced LRC.
  static const int durationToleranceSeconds = 15;

  /// Maximum duration difference accepted for plain (non-synced) lyrics.
  static const int plainDurationToleranceSeconds = 6;

  /// Duration window used to compare two LRCLIB candidates when one of them
  /// has a junk album name.
  static const int albumDurationToleranceSeconds = 3;

  /// Upper bound of switchable lyrics variants kept for one track.
  static const int maxVariantCount = 8;

  /// Lyrics for the track, or `null` when LrcLib has nothing.
  Future<Lyrics?> fetch({
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  }) async {
    final variants = await fetchVariants(
      title: title,
      artist: artist,
      album: album,
      duration: duration,
    );
    return variants.isEmpty ? null : variants.first;
  }

  /// All usable lyrics variants for the track, best first.
  ///
  /// Synced lines always rank before plain text. Inside each group a candidate
  /// whose album matches [album] wins; without album info a junk album name
  /// (`unnamed`, `2:03`, `site.kz`, the track title itself) loses to a
  /// meaningful album of almost the same length. The rest follows the duration
  /// distance and the LRCLIB order. The list powers the lyrics switch button.
  Future<List<Lyrics>> fetchVariants({
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  }) async {
    final items = <dynamic>[];
    final exact = await _get('/get', {
      'artist_name': cleanLyricsText(artist),
      'track_name': cleanLyricsText(title),
      if (duration != null && duration > Duration.zero)
        'duration': '${duration.inSeconds}',
    });
    if (_exactMatches(exact, title: title, artist: artist) &&
        _durationMatches(exact, duration)) {
      items.add(exact);
    }
    final byNames = await _get('/search', {
      'track_name': cleanLyricsText(title),
      'artist_name': cleanLyricsText(artist),
    }, search: true);
    if (byNames is List) items.addAll(byNames);
    return _ranked(items, title, artist, album, duration, relaxed: false);
  }

  /// Smart lookup for reuploads: cleans tags, splits `artist - title`,
  /// tries the free-text search and caches nothing here (caching is done
  /// by the provider).
  Future<Lyrics?> fetchSmart({
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  }) async {
    Lyrics? plainFallback;
    for (final candidate in _candidates(title, artist)) {
      final variants = await fetchVariants(
        title: candidate.title,
        artist: candidate.artist,
        album: album,
        duration: duration,
      );
      if (variants.isEmpty) continue;
      final found = variants.first;
      if (found.isSynced) return found;
      plainFallback ??= found;
    }

    final cleaned = _clean(title);
    final cleanedArtist = _clean(artist);
    final byText = await _get(r'/search', {'q': cleaned}, search: true);
    final searched = _best(
      byText,
      cleaned,
      artist,
      duration,
      relaxed: true,
      album: album,
    );
    if (searched != null) {
      if (searched.isSynced) return searched;
      plainFallback ??= searched;
    }

    // LrcLib did not find anything — try the exact artist + clean title.
    final exact = await _get('/search', {
      'q': '$cleanedArtist $cleaned'.trim(),
    }, search: true);
    final exactSearched = _best(
      exact,
      cleaned,
      artist,
      duration,
      relaxed: true,
      album: album,
    );
    if (exactSearched != null) {
      if (exactSearched.isSynced) return exactSearched;
      plainFallback ??= exactSearched;
    }

    if (plainFallback != null) return plainFallback;
    return _lyricsOvh(artist: cleanedArtist, title: cleaned);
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
    if (diffSeconds.abs() < 2 || diffSeconds.abs() > durationToleranceSeconds) {
      return lyrics;
    }
    final offset = Duration(seconds: diffSeconds);
    return Lyrics(
      lines: <LyricsLine>[
        for (final line in lyrics.lines)
          LyricsLine(line.time + offset, line.text),
      ],
      plain: lyrics.plain,
    );
  }

  bool _exactMatches(
    dynamic data, {
    required String title,
    required String artist,
  }) {
    if (data is! Map) return false;
    final foundTitle = data['trackName'];
    if (foundTitle is! String) return false;
    return _titleKey(foundTitle) == _titleKey(title) &&
        _artistMatches(data, artist);
  }

  bool _artistMatches(dynamic data, String artist) {
    if (data is! Map) return false;
    final found = data['artistName'];
    if (found is! String) return false;
    final wanted = lyricsArtistKey(artist);
    return wanted.isNotEmpty && lyricsArtistKey(found) == wanted;
  }

  static bool _isSyncedItem(dynamic data) {
    if (data is! Map) return false;
    final synced = data['syncedLyrics'];
    return synced is String && synced.trim().isNotEmpty;
  }

  bool _durationMatches(
    dynamic data,
    Duration? duration, {
    int? toleranceSeconds,
  }) {
    if (duration == null || duration <= Duration.zero) return true;
    if (data is! Map) return true;
    final seconds = (data['duration'] as num?)?.toInt();
    if (seconds == null) return true;
    final tolerance =
        toleranceSeconds ??
        (_isSyncedItem(data)
            ? durationToleranceSeconds
            : plainDurationToleranceSeconds);
    return (seconds - duration.inSeconds).abs() <= tolerance;
  }

  Lyrics? _best(
    dynamic data,
    String title,
    String artist,
    Duration? duration, {
    required bool relaxed,
    String? album,
  }) {
    final ranked = _ranked(
      data,
      title,
      artist,
      album,
      duration,
      relaxed: relaxed,
    );
    return ranked.isEmpty ? null : ranked.first;
  }

  /// Ranks the usable candidates of one LRCLIB answer, best first.
  List<Lyrics> _ranked(
    dynamic data,
    String title,
    String artist,
    String? album,
    Duration? duration, {
    required bool relaxed,
  }) {
    if (data is! List) return const <Lyrics>[];
    final wanted = _titleKey(title);
    if (wanted.isEmpty) return const <Lyrics>[];
    final wantedAlbum = _meaningfulAlbumKey(album, title);
    final entries = <_LyricsCandidate>[];
    for (var index = 0; index < data.length; index++) {
      final item = data[index];
      if (item is! Map<String, dynamic>) continue;
      final foundTitle = item['trackName'];
      if (foundTitle is! String) continue;
      if (!_artistMatches(item, artist)) continue;
      final foundKey = _titleKey(foundTitle);
      if (foundKey.isEmpty) continue;
      final matches =
          foundKey == wanted ||
          (relaxed && (foundKey.contains(wanted) || wanted.contains(foundKey)));
      if (!matches) continue;
      // Synced LRC whose length differs by more than 15 seconds belongs to a
      // different edit; plain text uses the tighter tolerance.
      if (!_durationMatches(item, duration)) continue;
      final parsed = _parse(item);
      if (parsed == null) continue;
      final seconds = (item['duration'] as num?)?.toInt();
      final distance = duration != null && seconds != null
          ? (seconds - duration.inSeconds).abs()
          : 0;
      final albumName = item['albumName'] is String
          ? item['albumName'] as String
          : '';
      entries.add(
        _LyricsCandidate(
          lyrics: _applyDurationOffset(parsed, item, duration),
          synced: parsed.isSynced,
          distance: distance,
          index: index,
          albumScore: _albumScore(albumName, wantedAlbum),
          junkAlbum: _isJunkAlbumName(albumName, wanted),
          durationSeconds: seconds,
        ),
      );
    }
    if (entries.isEmpty) return const <Lyrics>[];

    // A junk album loses only when a real album of almost the same length
    // sits next to it in the same group (synced or plain).
    bool demoted(_LyricsCandidate entry) {
      if (wantedAlbum != null || !entry.junkAlbum) return false;
      final seconds = entry.durationSeconds;
      if (seconds == null) return false;
      for (final other in entries) {
        if (other == entry || other.junkAlbum || other.synced != entry.synced) {
          continue;
        }
        final otherSeconds = other.durationSeconds;
        if (otherSeconds == null) continue;
        if ((otherSeconds - seconds).abs() <= albumDurationToleranceSeconds) {
          return true;
        }
      }
      return false;
    }

    entries.sort((a, b) {
      // Clean timed lines always beat plain text.
      final bySynced = (b.synced ? 1 : 0) - (a.synced ? 1 : 0);
      if (bySynced != 0) return bySynced;
      if (wantedAlbum != null) {
        final byAlbum = b.albumScore - a.albumScore;
        if (byAlbum != 0) return byAlbum;
      } else {
        final byJunk = (demoted(a) ? 1 : 0) - (demoted(b) ? 1 : 0);
        if (byJunk != 0) return byJunk;
      }
      final byDistance = a.distance - b.distance;
      if (byDistance != 0) return byDistance;
      return a.index - b.index;
    });

    final seen = <String>{};
    final result = <Lyrics>[];
    for (final entry in entries) {
      final key = entry.lyrics.isSynced
          ? 's:${entry.lyrics.lines.map((line) => '${line.time.inMilliseconds}:${line.text}').join('|')}'
          : 'p:${entry.lyrics.plain ?? ''}';
      if (!seen.add(key)) continue;
      result.add(entry.lyrics);
      if (result.length >= maxVariantCount) break;
    }
    return result;
  }

  /// Album key used for ranking, or `null` when the track has no useful
  /// album (empty or the same as its own title).
  String? _meaningfulAlbumKey(String? album, String title) {
    final value = album?.trim() ?? '';
    if (value.isEmpty) return null;
    final key = _albumKey(value);
    if (key.isEmpty || key == _titleKey(title)) return null;
    return key;
  }

  int _albumScore(String albumName, String? wantedAlbumKey) {
    if (wantedAlbumKey == null) return 0;
    final key = _albumKey(albumName);
    if (key.isEmpty) return 0;
    if (key == wantedAlbumKey) return 2;
    if (key.contains(wantedAlbumKey) || wantedAlbumKey.contains(key)) return 1;
    return 0;
  }

  /// `true` for album names that are clearly not a real release.
  static bool _isJunkAlbumName(String albumName, String titleKey) {
    final raw = albumName.trim();
    if (raw.isEmpty) return true;
    final lower = raw.toLowerCase();
    switch (lower) {
      case 'unnamed':
      case 'unknown':
      case 'unknown album':
      case 'no album':
      case 'n/a':
      case 'na':
      case 'none':
        return true;
    }
    // Timing strings such as `2:03` or `1:02:03`.
    if (RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$').hasMatch(lower)) return true;
    // Domain names and pirate catalogue tags.
    if (RegExp(
      r'\.(?:kz|ru|com|net|org|mp3|fm)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return true;
    }
    if (lower.contains('lmusic') || lower.contains('muzofond')) return true;
    final key = _albumKey(raw);
    return key.isEmpty || key == titleKey;
  }

  static String _albumKey(String value) => value
      .toLowerCase()
      .replaceAll('ё', 'е')
      .replaceAll(RegExp(r'[^a-zа-я0-9]+'), '')
      .trim();

  List<({String title, String artist})> _candidates(
    String title,
    String artist,
  ) {
    final cleaned = _clean(title);
    final cleanedArtist = _clean(artist);
    final result = <({String title, String artist})>{};
    result.add((title: cleaned, artist: cleanedArtist));

    for (final separator in const [' - ', ' — ', ' – ', ' -- ']) {
      if (!cleaned.contains(separator)) continue;
      final parts = cleaned.split(separator);
      if (parts.length < 2) continue;
      final left = _clean(parts.first);
      final right = _clean(parts.sublist(1).join(separator));
      result.add((title: right, artist: cleanedArtist));
      result.add((title: right, artist: left));
      result.add((title: left, artist: right));
    }
    return result.toList();
  }

  String _clean(String value) => cleanLyricsText(value);

  String _titleKey(String value) => lyricsTitleKey(value);
}

/// One parsed LRCLIB candidate with its ranking inputs.
final class _LyricsCandidate {
  const _LyricsCandidate({
    required this.lyrics,
    required this.synced,
    required this.distance,
    required this.index,
    required this.albumScore,
    required this.junkAlbum,
    required this.durationSeconds,
  });

  final Lyrics lyrics;
  final bool synced;
  final int distance;
  final int index;
  final int albumScore;
  final bool junkAlbum;
  final int? durationSeconds;
}

/// LRCLIB provider adapter for the lyrics cascade.
final class LrcLibLyricsSource implements LyricsSource, VariantLyricsSource {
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
    String? album,
    Duration? duration,
  }) => _client.fetchSmart(
    title: title,
    artist: artist,
    album: album,
    duration: duration,
  );

  @override
  Future<List<Lyrics>> fetchLyricsVariants({
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  }) => _client.fetchVariants(
    title: title,
    artist: artist,
    album: album,
    duration: duration,
  );
}
