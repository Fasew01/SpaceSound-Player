import 'package:dio/dio.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';

/// Client for `lrclib.net`: finds synced lyrics for a track (spec 8.5).
final class LrcLibClient {
  /// Creates the client.
  const LrcLibClient(this._dio);

  static final Uri _base = Uri.parse('https://lrclib.net/api/');

  final Dio _dio;

  /// Lyrics for the track, or `null` when LrcLib has nothing.
  Future<Lyrics?> fetch({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    final exact = await _get('/get', {
      'artist_name': artist,
      'track_name': title,
      if (duration != null && duration > Duration.zero)
        'duration': '${duration.inSeconds}',
    });
    final found = _parse(exact);
    if (found != null) return found;

    final byNames = await _get('/search', {
      'track_name': title,
      'artist_name': artist,
    }, search: true);
    final names = _best(byNames, title, duration, relaxed: false);
    if (names != null) return names;

    return null;
  }

  /// Smart lookup for reuploads: cleans tags, splits `artist - title`,
  /// tries the free-text search and caches nothing here (caching is done
  /// by the provider).
  Future<Lyrics?> fetchSmart({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    for (final candidate in _candidates(title, artist)) {
      final found = await fetch(
        title: candidate.title,
        artist: candidate.artist,
        duration: duration,
      );
      if (found != null) return found;
    }

    final cleaned = _clean(title);
    final byText = await _get('/search', {'q': cleaned}, search: true);
    return _best(byText, cleaned, duration, relaxed: true);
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
          responseType: ResponseType.json,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      return response.data;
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

  Lyrics? _best(
    dynamic data,
    String title,
    Duration? duration, {
    required bool relaxed,
  }) {
    if (data is! List) return null;
    final wanted = _titleKey(title);
    Lyrics? strict;
    Lyrics? loose;
    var strictDistance = 1 << 30;
    var looseDistance = 1 << 30;
    for (final item in data) {
      if (item is! Map<String, dynamic>) continue;
      final foundTitle = item['trackName'];
      if (foundTitle is! String) continue;
      final foundKey = _titleKey(foundTitle);
      final matches =
          foundKey == wanted ||
          (relaxed && (foundKey.contains(wanted) || wanted.contains(foundKey)));
      if (!matches) continue;
      final parsed = _parse(item);
      if (parsed == null) continue;
      final seconds = (item['duration'] as num?)?.toInt();
      final distance = duration != null && seconds != null
          ? (seconds - duration.inSeconds).abs()
          : 0;
      if (distance <= 15 && distance < strictDistance) {
        strict = parsed;
        strictDistance = distance;
      }
      if (distance < looseDistance) {
        loose = parsed;
        looseDistance = distance;
      }
    }
    return strict ?? loose;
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
    v = v.replaceAll(
      RegExp(
        r'\s*\([^)]*(?:official|audio|lyrics|slowed|video|visualizer|explicit|hd|4k)[^)]*\)',
        caseSensitive: false,
      ),
      '',
    );
    v = v.replaceAll(
      RegExp(
        r'\s*\[[^\]]*(?:official|audio|lyrics|slowed|video|visualizer|explicit|hd|4k)[^\]]*\]',
        caseSensitive: false,
      ),
      '',
    );
    return v.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  String _titleKey(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '')
      .trim();
}
