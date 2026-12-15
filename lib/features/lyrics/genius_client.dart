import 'package:dio/dio.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';

/// Genius lyrics provider: public web search and HTML lyrics parsing.
///
/// No API key is needed: the provider uses the public frontend endpoints
/// `/api/search/multi` (or `/api/search/song`) and reads the track page.
final class GeniusLyricsProvider implements LyricsSource {
  /// Creates the provider.
  const GeniusLyricsProvider(this._dio);

  final Dio _dio;

  @override
  String get id => 'genius';

  @override
  bool get providesSynced => false;

  @override
  Future<Lyrics?> fetchLyrics({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    final query = '$title $artist'.trim();
    if (query.isEmpty) return null;
    final hit = await _search(query, title: title, artist: artist);
    if (hit == null) return null;
    final text = await _fetchPage(hit.url);
    if (text == null || text.isEmpty) return null;
    return Lyrics(lines: const [], plain: text);
  }

  Future<({String url, String title, String artist})?> _search(
    String query, {
    required String title,
    required String artist,
  }) async {
    for (final path in const [
      'https://genius.com/api/search/multi',
      'https://genius.com/api/search/song',
    ]) {
      try {
        final response = await _dio.get<dynamic>(
          path,
          queryParameters: {'q': query},
          options: Options(
            responseType: ResponseType.json,
            headers: {'User-Agent': NetworkLimits.browserUserAgent},
            validateStatus: (status) => status != null && status < 500,
          ),
        );
        if (response.statusCode != 200) continue;
        final hits = parseSearchHits(response.data);
        final best = pickBestHit(hits, title: title, artist: artist);
        if (best != null) return best;
      } on DioException {
        // Try the next endpoint.
      }
    }
    return null;
  }

  Future<String?> _fetchPage(String url) async {
    try {
      final response = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: {'User-Agent': NetworkLimits.browserUserAgent},
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      return parseHtml(response.data ?? '');
    } on DioException {
      return null;
    }
  }

  /// Extracts song hits from a Genius search response.
  static List<({String url, String title, String artist})> parseSearchHits(
    dynamic data,
  ) {
    final out = <({String url, String title, String artist})>[];
    if (data is! Map) return out;
    final response = data['response'];
    if (response is! Map) return out;
    final sections = response['sections'];
    if (sections is List) {
      for (final section in sections) {
        if (section is! Map) continue;
        final hits = section['hits'];
        if (hits is! List) continue;
        for (final hit in hits) {
          if (hit is! Map) continue;
          final result = hit['result'];
          if (result is Map) _addHit(result, out);
        }
      }
    }
    final songs = response['songs'];
    if (songs is List) {
      for (final item in songs) {
        if (item is Map) _addHit(item, out);
      }
    }
    return out;
  }

  static void _addHit(
    Map<dynamic, dynamic> result,
    List<({String url, String title, String artist})> out,
  ) {
    final url = result['url'];
    final title = result['title'];
    if (url is! String || url.isEmpty || title is! String) return;
    final primary = result['primary_artist'];
    final artist = primary is Map
        ? '${primary['name'] ?? ''}'
        : '${result['artist_names'] ?? ''}';
    out.add((url: url, title: title, artist: artist));
  }

  /// Picks the hit whose title and artist match the track.
  static ({String url, String title, String artist})? pickBestHit(
    List<({String url, String title, String artist})> hits, {
    required String title,
    required String artist,
  }) {
    final wantedTitle = _normalize(title);
    final wantedArtist = _normalize(artist);
    ({String url, String title, String artist})? best;
    var bestScore = -1;
    for (final hit in hits) {
      final hitTitle = _normalize(hit.title);
      final hitArtist = _normalize(hit.artist);
      if (hitTitle.isEmpty) continue;
      final titleMatch =
          hitTitle == wantedTitle ||
          hitTitle.contains(wantedTitle) ||
          wantedTitle.contains(hitTitle);
      final artistMatch =
          wantedArtist.isEmpty ||
          hitArtist.contains(wantedArtist) ||
          wantedArtist.contains(hitArtist) ||
          _sharesArtistToken(hitArtist, wantedArtist);
      if (!titleMatch || !artistMatch) continue;
      final score =
          (hitTitle == wantedTitle ? 2 : 1) +
          (hitArtist == wantedArtist ? 2 : 1);
      if (score > bestScore) {
        bestScore = score;
        best = hit;
      }
    }
    return best;
  }

  static bool _sharesArtistToken(String left, String right) {
    final leftTokens = left.split(' ').where((token) => token.length > 2);
    for (final token in leftTokens) {
      if (right.contains(token)) return true;
    }
    return false;
  }

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ')
      .replaceAll(RegExp(r'[^a-zа-я0-9]+'), ' ')
      .trim();

  /// Parses lyrics text from a Genius HTML page.
  ///
  /// Reads every `<div data-lyrics-container="true">` block, turns `<br>` into
  /// line breaks, removes the remaining tags and decodes HTML entities.
  static String? parseHtml(String html) {
    if (html.isEmpty) return null;
    final blocks = <String>[];
    final opening = RegExp(
      "<div\\b[^>]*\\bdata-lyrics-container\\s*=\\s*[\"']true[\"'][^>]*>",
      caseSensitive: false,
    );
    var searchFrom = 0;
    while (searchFrom < html.length) {
      final match = opening.firstMatch(html.substring(searchFrom));
      if (match == null) break;
      final contentStart = searchFrom + match.end;
      final contentEnd = _matchingDivEnd(html, contentStart);
      if (contentEnd < 0) break;
      final raw = html.substring(contentStart, contentEnd);
      final text = _htmlToText(raw);
      if (text.isNotEmpty) blocks.add(text);
      searchFrom = contentEnd + 6;
    }
    if (blocks.isEmpty) return null;
    return blocks.join('\n\n').trim();
  }

  /// Finds the index of the closing `</div>` that matches the current div.
  static int _matchingDivEnd(String html, int from) {
    final tag = RegExp(r'<(/?)div\b[^>]*>', caseSensitive: false);
    var depth = 1;
    for (final match in tag.allMatches(html, from)) {
      if (match.group(1) == '/') {
        depth--;
        if (depth == 0) return match.start;
      } else {
        depth++;
      }
    }
    return -1;
  }

  static String _htmlToText(String raw) {
    var value = raw
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    value = _decodeEntities(value);
    value = value
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return value.trim();
  }

  static String _decodeEntities(String value) {
    var out = value
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'");
    out = out.replaceAllMapped(RegExp(r'&#(x?[0-9a-fA-F]+);'), (match) {
      final raw = match.group(1)!;
      final code = raw.startsWith('x') || raw.startsWith('X')
          ? int.tryParse(raw.substring(1), radix: 16)
          : int.tryParse(raw);
      if (code == null) return match.group(0)!;
      try {
        return String.fromCharCode(code);
      } catch (_) {
        return match.group(0)!;
      }
    });
    return out;
  }
}
