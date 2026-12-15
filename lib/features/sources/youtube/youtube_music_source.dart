import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/sources/models/play_count.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// YouTube Music client over the public InnerTube API.
///
/// InnerTube needs no OAuth for search, charts and the home page. The client
/// returns official studio tracks with play counts, which makes it the main
/// source for recommendations. Stream resolution stays in the YouTube source
/// chain (Piped/Invidious), because InnerTube stream URLs are not stable.
final class YouTubeMusicSource implements MusicSource {
  /// Creates the source.
  YouTubeMusicSource({
    required this.dio,
    this.language = 'en',
    this.region = 'RU',
  });

  static const String _apiKey = 'AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8';
  static const String _clientVersion = '1.20240401.00.00';
  static const String _base = 'https://music.youtube.com/youtubei/v1';

  /// HTTP client.
  final Dio dio;

  /// Language code for the InnerTube context.
  final String language;

  /// Region code for charts (fallback is `ZZ`).
  final String region;

  /// Searches songs through YouTube Music.
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final json = await _post(
      'search',
      {'query': query},
      gl: region,
      cancelToken: cancelToken,
    );
    if (json == null) return const <SourceTrack>[];
    final tracks = YtMusicParser.parseTracks(json);
    return tracks.take(limit).toList(growable: false);
  }

  /// Fetches the YouTube Music charts for [region] (or `ZZ` globally).
  Future<List<SourceTrack>> fetchCharts({String? region}) async {
    final gl = region ?? this.region;
    final json = await _post('browse', const {
      'browseId': 'FEmusic_charts',
    }, gl: gl);
    if (json == null) return const <SourceTrack>[];
    return YtMusicParser.parseTracks(json);
  }

  /// Fetches the YouTube Music home page shelves.
  Future<List<SourceTrack>> fetchHome({String? region}) async {
    final gl = region ?? this.region;
    final json = await _post('browse', const {
      'browseId': 'FEmusic_home',
    }, gl: gl);
    if (json == null) return const <SourceTrack>[];
    return YtMusicParser.parseTracks(json);
  }

  /// Charts with a regional RU -> ZZ fallback, then home as a last resort.
  Future<List<SourceTrack>> fetchChartsWithFallback() async {
    for (final gl in [region, 'ZZ']) {
      try {
        final charts = await fetchCharts(region: gl);
        if (charts.isNotEmpty) return charts;
      } catch (_) {
        // Try the next region.
      }
      try {
        final home = await fetchHome(region: gl);
        if (home.isNotEmpty) return home;
      } catch (_) {
        // Try the next region.
      }
    }
    return const <SourceTrack>[];
  }

  /// Streams are resolved by the Piped/Invidious source in the same chain.
  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    throw UnsupportedError(
      'YouTube Music stream is resolved by the YouTube source chain',
    );
  }

  Future<Map<String, dynamic>?> _post(
    String endpoint,
    Map<String, dynamic> body, {
    required String gl,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await dio.post<dynamic>(
        '$_base/$endpoint?key=$_apiKey',
        data: {
          ...body,
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': _clientVersion,
              'hl': language,
              'gl': gl,
            },
          },
        },
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.json,
          headers: {
            'User-Agent': NetworkLimits.browserUserAgent,
            'Content-Type': 'application/json',
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      final data = response.data;
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return data.cast<String, dynamic>();
      return null;
    } on DioException {
      return null;
    }
  }
}

/// Parses YouTube Music / InnerTube JSON into track models.
abstract final class YtMusicParser {
  /// Collects all tracks from a search, browse or charts response.
  static List<SourceTrack> parseTracks(dynamic json) {
    final out = <SourceTrack>[];
    final seen = <String>{};
    _collect(json, out, seen);
    return out;
  }

  static void _collect(dynamic node, List<SourceTrack> out, Set<String> seen) {
    if (node is List) {
      for (final item in node) {
        _collect(item, out, seen);
      }
      return;
    }
    if (node is! Map) return;
    if (node['musicResponsiveListItemRenderer'] is Map) {
      final track = _parseResponsive(
        (node['musicResponsiveListItemRenderer'] as Map)
            .cast<String, dynamic>(),
      );
      if (track != null && seen.add(track.id)) out.add(track);
    }
    if (node['twoRowItemRenderer'] is Map) {
      final track = _parseTwoRow(
        (node['twoRowItemRenderer'] as Map).cast<String, dynamic>(),
      );
      if (track != null && seen.add(track.id)) out.add(track);
    }
    for (final value in node.values) {
      _collect(value, out, seen);
    }
  }

  static SourceTrack? _parseResponsive(Map<String, dynamic> renderer) {
    final flex = renderer['flexColumns'];
    if (flex is! List || flex.isEmpty) return null;
    final title = _columnText(flex.first);
    if (title.isEmpty) return null;
    final subtitleParts = <String>[];
    for (var i = 1; i < flex.length; i++) {
      final text = _columnText(flex[i]);
      if (text.isNotEmpty) subtitleParts.add(text);
    }
    final subtitle = subtitleParts.join(' • ');
    final videoId = _videoId(renderer);
    if (videoId == null) return null;
    final runs = <String>[];
    for (var i = 1; i < flex.length; i++) {
      final column = flex[i];
      if (column is Map) {
        final colRenderer = column['musicResponsiveListItemFlexColumnRenderer'];
        if (colRenderer is Map && colRenderer['text'] is Map) {
          final textRuns = (colRenderer['text'] as Map)['runs'];
          if (textRuns is List) {
            for (final run in textRuns) {
              if (run is Map && run['text'] is String) {
                runs.add(run['text'] as String);
              }
            }
          }
        }
      }
    }
    final artist = _artistFromParts([...runs, subtitle]);
    final duration = _durationFrom(renderer, subtitle);
    final plays =
        parsePlayCount(subtitle) ??
        parsePlayCount(_runsText(renderer['subtitle'])) ??
        parsePlayCount(
          '${renderer['videoInfo'] ?? ''} ${renderer['lengthText'] ?? ''}',
        );
    final official = _isAtv(renderer);
    return SourceTrack(
      source: 'youtube',
      id: videoId,
      title: title,
      artist: artist,
      duration: duration,
      artworkUrl: _thumbnail(renderer),
      playCount: plays,
      isOfficial: official,
    );
  }

  static SourceTrack? _parseTwoRow(Map<String, dynamic> renderer) {
    final title = _runsText(renderer['title']);
    if (title.isEmpty) return null;
    final videoId = _videoId(renderer);
    if (videoId == null) return null;
    final subtitle = _runsText(renderer['subtitle']);
    return SourceTrack(
      source: 'youtube',
      id: videoId,
      title: title,
      artist: _artistFromParts([subtitle]),
      duration: _durationFrom(renderer, subtitle),
      artworkUrl: _thumbnail(renderer),
      playCount: parsePlayCount(subtitle),
      isOfficial: _isAtv(renderer),
    );
  }

  static String _columnText(dynamic column) {
    if (column is! Map) return '';
    final renderer = column['musicResponsiveListItemFlexColumnRenderer'];
    if (renderer is! Map) return '';
    return _runsText(renderer['text']);
  }

  static String _runsText(dynamic node) {
    if (node is String) return node;
    if (node is! Map) return '';
    final runs = node['runs'];
    if (runs is List) {
      return runs
          .whereType<Map>()
          .map((run) => run['text']?.toString() ?? '')
          .join()
          .trim();
    }
    final simple = node['simpleText'];
    return simple is String ? simple.trim() : '';
  }

  static String? _videoId(Map<String, dynamic> renderer) {
    final stack = <dynamic>[renderer];
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      if (node is Map) {
        final watch = node['watchEndpoint'];
        if (watch is Map) {
          final id = watch['videoId'];
          if (id is String && id.isNotEmpty) return id;
        }
        stack.addAll(node.values);
      } else if (node is List) {
        stack.addAll(node);
      }
    }
    return null;
  }

  static bool _isAtv(Map<String, dynamic> renderer) {
    final type = _findString(renderer, 'musicVideoType');
    if (type == 'MUSIC_VIDEO_TYPE_ATV') return true;
    // Some responses keep the type only in the navigation payload.
    return renderer.toString().contains('MUSIC_VIDEO_TYPE_ATV');
  }

  static String? _findString(dynamic node, String key) {
    if (node is Map) {
      final value = node[key];
      if (value is String && value.isNotEmpty) return value;
      for (final child in node.values) {
        final found = _findString(child, key);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final child in node) {
        final found = _findString(child, key);
        if (found != null) return found;
      }
    }
    return null;
  }

  static String _artistFromParts(List<String> parts) {
    for (final part in parts) {
      for (final piece in part.split('•')) {
        final value = piece.trim();
        if (value.isEmpty) continue;
        if (_durationOnly.hasMatch(value)) continue;
        if (parsePlayCount(value) != null &&
            RegExp(
              r'просмотр|прослуш|plays?|views?|воспр|слушат',
              caseSensitive: false,
            ).hasMatch(value)) {
          continue;
        }
        if (_isMetaLabel(value)) continue;
        return value;
      }
    }
    return 'YouTube Music';
  }

  static final RegExp _durationOnly = RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$');

  static bool _isMetaLabel(String value) {
    final lower = value.toLowerCase();
    return lower == 'song' ||
        lower == 'video' ||
        lower == 'album' ||
        lower == 'single' ||
        lower == 'ep' ||
        lower == 'песня' ||
        lower == 'видео' ||
        lower == 'альбом' ||
        lower == 'сингл';
  }

  static Duration? _durationFrom(Map<String, dynamic> renderer, String text) {
    final found = _durationPattern.firstMatch(text);
    if (found != null) return _parseDuration(found.group(0)!);
    final length = _runsText(renderer['lengthText']);
    final fromLength = _durationPattern.firstMatch(length);
    if (fromLength != null) return _parseDuration(fromLength.group(0)!);
    final fixed = _findString(renderer, 'lengthText');
    if (fixed != null) return _parseDuration(fixed);
    return null;
  }

  static final RegExp _durationPattern = RegExp(
    r'\b(?:\d{1,2}:)?\d{1,2}:\d{2}\b',
  );

  static Duration? _parseDuration(String raw) {
    final parts = raw.trim().split(':').map(int.tryParse).toList();
    if (parts.any((part) => part == null)) return null;
    if (parts.length == 2) {
      return Duration(minutes: parts[0]!, seconds: parts[1]!);
    }
    if (parts.length == 3) {
      return Duration(hours: parts[0]!, minutes: parts[1]!, seconds: parts[2]!);
    }
    return null;
  }

  static String? _thumbnail(Map<String, dynamic> renderer) {
    final stack = <dynamic>[renderer];
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      if (node is Map) {
        final thumbs = node['thumbnails'];
        if (thumbs is List && thumbs.isNotEmpty) {
          final last = thumbs.last;
          if (last is Map && last['url'] is String) {
            return (last['url'] as String).replaceFirst(r'w60', r'w544');
          }
        }
        stack.addAll(node.values);
      } else if (node is List) {
        stack.addAll(node);
      }
    }
    return null;
  }
}
