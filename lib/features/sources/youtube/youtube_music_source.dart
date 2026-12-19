import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/utils/isolate_parse.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show isNonMusicTrack;
import 'package:spacesound/features/sources/models/artwork_url.dart';
import 'package:spacesound/features/sources/models/play_count.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/stream_probe.dart';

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
    this.log,
  });

  static const String _apiKey = 'AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8';
  static const String _clientVersion = '1.20240401.00.00';
  static const String _base = 'https://music.youtube.com/youtubei/v1';
  static const String _playerBase = 'https://www.youtube.com/youtubei/v1';

  /// InnerTube clients that return direct audio URLs without a PO token.
  static const List<_InnerTubeClient> _streamClients = [
    _InnerTubeClient(
      name: 'ANDROID_VR',
      version: '1.60.19',
      clientNumber: '28',
      userAgent:
          'com.google.android.apps.youtube.vr.oculus/1.60.19 '
          '(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
      extraClient: {
        'androidSdkVersion': 32,
        'osName': 'Android',
        'osVersion': '12L',
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
      },
    ),
    _InnerTubeClient(
      name: 'IOS',
      version: '19.45.4',
      clientNumber: '5',
      userAgent:
          'com.google.ios.youtube/19.45.4 '
          '(iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X;)',
      extraClient: {
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '17.5.1.21F90',
      },
    ),
    _InnerTubeClient(
      name: 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
      version: '2.0',
      clientNumber: '85',
      userAgent: NetworkLimits.browserUserAgent,
      extraClient: {
        'thirdParty': {'embedUrl': 'https://www.youtube.com/'},
      },
    ),
  ];

  /// HTTP client.
  final Dio dio;

  /// Language code for the InnerTube context.
  final String language;

  /// Region code for charts (fallback is `ZZ`).
  final String region;

  /// Optional log sink for network failures.
  final void Function(String message)? log;

  /// Session token returned by InnerTube, when the server sends one.
  String? visitorData;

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
    final tracks = await parseInIsolate(() => YtMusicParser.parseTracks(json));
    return tracks.take(limit).toList(growable: false);
  }

  /// Fetches the YouTube Music charts for [region] (or `ZZ` globally).
  Future<List<SourceTrack>> fetchCharts({String? region}) async {
    final gl = region ?? this.region;
    final json = await _post('browse', const {
      'browseId': 'FEmusic_charts',
    }, gl: gl);
    if (json == null) return const <SourceTrack>[];
    return parseInIsolate(() => YtMusicParser.parseTracks(json));
  }

  /// Fetches the YouTube Music home page shelves.
  Future<List<SourceTrack>> fetchHome({String? region}) async {
    final gl = region ?? this.region;
    final json = await _post('browse', const {
      'browseId': 'FEmusic_home',
    }, gl: gl);
    if (json == null) return const <SourceTrack>[];
    return parseInIsolate(() => YtMusicParser.parseTracks(json));
  }

  /// Charts with a regional RU -> ZZ fallback, then home as a last resort.
  Future<List<SourceTrack>> fetchChartsWithFallback() async {
    for (final gl in [region, 'ZZ']) {
      try {
        final charts = await fetchCharts(region: gl);
        if (charts.isNotEmpty) return charts;
      } catch (error) {
        log?.call('youtube music charts $gl failed: $error');
      }
      try {
        final home = await fetchHome(region: gl);
        if (home.isNotEmpty) return home;
      } catch (error) {
        log?.call('youtube music home $gl failed: $error');
      }
    }
    return const <SourceTrack>[];
  }

  /// Fetches a YouTube Music Radio (`RDAMVM...`) mix for [videoId].
  ///
  /// Radio tracks are similar artists and songs around one seed, which is the
  /// core of the My Space recommendations.
  Future<List<SourceTrack>> fetchRadio(
    String videoId, {
    String? playlistId,
  }) async {
    final json = await _post('next', {
      'videoId': videoId,
      'playlistId': playlistId ?? 'RDAMVM$videoId',
    }, gl: region);
    if (json == null) return const <SourceTrack>[];
    return parseInIsolate(() => YtMusicParser.parseTracks(json));
  }

  /// Resolves a direct audio stream through the InnerTube `player` API.
  ///
  /// Tries mobile and TV clients in turn. For each client the best
  /// `audio/mp4` (m4a) format wins; `audio/webm` is the backup. Every
  /// candidate URL is checked with [StreamProbe] before it is returned.
  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    Object? lastError;
    for (final client in _streamClients) {
      try {
        final json = await _player(ref.sourceId, client);
        if (json == null) continue;
        final status = _playabilityStatus(json);
        if (status != null && status != 'OK') {
          lastError = StateError('YouTube player status $status');
          continue;
        }
        for (final uri in parseAudioStreamUris(json)) {
          if (await StreamProbe.isPlayable(dio, uri, requireAudio: true)) {
            return uri;
          }
        }
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ??
        StateError('YouTube stream unavailable for ${ref.sourceId}');
  }

  /// Collects playable audio URLs from a `player` response, best first.
  static List<Uri> parseAudioStreamUris(dynamic json) {
    if (json is! Map) return const <Uri>[];
    final streaming = json['streamingData'];
    if (streaming is! Map) return const <Uri>[];
    final adaptive = streaming['adaptiveFormats'];
    final candidates = <Map<String, dynamic>>[];
    if (adaptive is List) {
      for (final entry in adaptive) {
        if (entry is! Map) continue;
        final map = entry.cast<String, dynamic>();
        final mime = (map['mimeType'] ?? '').toString().toLowerCase();
        if (!mime.startsWith('audio/')) continue;
        final url = map['url']?.toString() ?? '';
        if (url.isEmpty) continue;
        final uri = Uri.tryParse(url);
        if (uri == null) continue;
        if (!StreamProbe.isFresh(uri)) continue;
        candidates.add(map);
      }
    }
    candidates.sort((a, b) {
      final prefA = _containerPref(_containerOf(a));
      final prefB = _containerPref(_containerOf(b));
      if (prefA != prefB) return prefA.compareTo(prefB);
      final bitA = (a['bitrate'] as num?)?.toInt() ?? 0;
      final bitB = (b['bitrate'] as num?)?.toInt() ?? 0;
      return bitB.compareTo(bitA);
    });
    return [for (final map in candidates) ?Uri.tryParse(map['url'].toString())];
  }

  static String _containerOf(Map<String, dynamic> stream) {
    final mime = (stream['mimeType'] ?? '').toString().toLowerCase();
    if (mime.contains('mp4') || mime.contains('m4a')) return 'm4a';
    if (mime.contains('webm') || mime.contains('opus')) return 'webm';
    return mime;
  }

  static int _containerPref(String container) {
    switch (container) {
      case 'm4a':
        return 0;
      case 'webm':
        return 1;
      default:
        return 2;
    }
  }

  static String? _playabilityStatus(Map<dynamic, dynamic> json) {
    final status = json['playabilityStatus'];
    if (status is Map) return status['status']?.toString();
    return null;
  }

  Future<Map<String, dynamic>?> _player(
    String videoId,
    _InnerTubeClient client,
  ) async {
    try {
      final response = await dio.post<dynamic>(
        '$_playerBase/player?key=$_apiKey&prettyPrint=false',
        data: {
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {
            'client': {
              'clientName': client.name,
              'clientVersion': client.version,
              'hl': language,
              'gl': region,
              ...client.extraClient,
            },
          },
        },
        options: Options(
          responseType: ResponseType.json,
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 6),
          headers: {
            'Content-Type': 'application/json',
            'User-Agent': client.userAgent,
            'X-YouTube-Client-Name': client.clientNumber,
            'X-YouTube-Client-Version': client.version,
            'Origin': 'https://www.youtube.com',
            'Accept-Language': language,
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      final data = response.data;
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return data.cast<String, dynamic>();
      return null;
    } on DioException catch (error) {
      log?.call('youtube music player failed: ${error.type.name}');
      return null;
    }
  }

  void _captureVisitorData(Map<String, dynamic> data) {
    final context = data['responseContext'];
    if (context is Map) {
      final token = context['visitorData'];
      if (token is String && token.isNotEmpty) visitorData = token;
    }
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
              if (visitorData != null) 'visitorData': visitorData,
            },
          },
        },
        cancelToken: cancelToken,
        options: Options(
          // Raw text is decoded on a background isolate: large JSON trees
          // never block the UI thread.
          responseType: ResponseType.plain,
          headers: {
            'User-Agent': NetworkLimits.browserUserAgent,
            'Content-Type': 'application/json',
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (response.statusCode != 200) return null;
      final raw = response.data;
      final dynamic data;
      if (raw is String) {
        data = await decodeJsonInIsolate(raw);
      } else {
        data = raw;
      }
      if (data is Map<String, dynamic>) {
        _captureVisitorData(data);
        return data;
      }
      if (data is Map) {
        final map = data.cast<String, dynamic>();
        _captureVisitorData(map);
        return map;
      }
      return null;
    } on DioException catch (error) {
      log?.call('youtube music $endpoint failed: ${error.type.name}');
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
    if (node['playlistPanelVideoRenderer'] is Map) {
      final track = _parsePlaylistPanel(
        (node['playlistPanelVideoRenderer'] as Map).cast<String, dynamic>(),
      );
      if (track != null && seen.add(track.id)) out.add(track);
    }
    for (final value in node.values) {
      _collect(value, out, seen);
    }
  }

  static SourceTrack? _parseResponsive(Map<String, dynamic> renderer) {
    if (_isPodcastRenderer(renderer)) return null;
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
    final official =
        _isAtv(renderer) || _isSongsCategory(renderer, runs, subtitle);
    final track = SourceTrack(
      source: 'youtube',
      id: videoId,
      title: title,
      artist: artist,
      duration: duration,
      artworkUrl: _thumbnail(renderer, videoId: videoId),
      playCount: plays,
      isOfficial: official,
    );
    return isNonMusicTrack(track) ? null : track;
  }

  static SourceTrack? _parseTwoRow(Map<String, dynamic> renderer) {
    if (_isPodcastRenderer(renderer)) return null;
    final title = _runsText(renderer['title']);
    if (title.isEmpty) return null;
    final videoId = _videoId(renderer);
    if (videoId == null) return null;
    final subtitle = _runsText(renderer['subtitle']);
    final track = SourceTrack(
      source: 'youtube',
      id: videoId,
      title: title,
      artist: _artistFromParts([subtitle]),
      duration: _durationFrom(renderer, subtitle),
      artworkUrl: _thumbnail(renderer, videoId: videoId),
      playCount: parsePlayCount(subtitle),
      isOfficial: _isAtv(renderer),
    );
    return isNonMusicTrack(track) ? null : track;
  }

  /// Parses a queue/radio item (`playlistPanelVideoRenderer`).
  static SourceTrack? _parsePlaylistPanel(Map<String, dynamic> renderer) {
    if (_isPodcastRenderer(renderer)) return null;
    final title = _runsText(renderer['title']);
    if (title.isEmpty) return null;
    final rawId = renderer['videoId'];
    final videoId = rawId is String && rawId.isNotEmpty
        ? rawId
        : _videoId(renderer);
    if (videoId == null) return null;
    final byline =
        '${_runsText(renderer['longBylineText'])} '
        '${_runsText(renderer['shortBylineText'])}';
    final length = _runsText(renderer['lengthText']);
    final duration = _durationPattern.firstMatch(length);
    final track = SourceTrack(
      source: 'youtube',
      id: videoId,
      title: title,
      artist: _artistFromParts([byline]),
      duration: duration == null ? null : _parseDuration(duration.group(0)!),
      artworkUrl: _thumbnail(renderer, videoId: videoId),
      playCount: parsePlayCount(_runsText(renderer['shortViewCountText'])),
      isOfficial: _isAtv(renderer),
    );
    return isNonMusicTrack(track) ? null : track;
  }

  static bool _isPodcastRenderer(Map<String, dynamic> renderer) {
    final type = _findString(renderer, 'musicVideoType');
    if (type == 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE') return true;
    return renderer.toString().contains('MUSIC_VIDEO_TYPE_PODCAST_EPISODE');
  }

  /// `true` when YTM marks the result as a song (`Songs` category).
  static bool _isSongsCategory(
    Map<String, dynamic> renderer,
    List<String> runs,
    String subtitle,
  ) {
    final raw = renderer.toString();
    if (raw.contains('"category":"Songs"') ||
        raw.contains('"category": "Songs"') ||
        raw.contains('"category":"Песни"')) {
      return true;
    }
    final lowerSubtitle = subtitle.toLowerCase();
    if (lowerSubtitle.startsWith('song') || lowerSubtitle.startsWith('песня')) {
      return true;
    }
    for (final run in runs) {
      for (final piece in run.split(RegExp(r'[•·|]'))) {
        final value = piece.trim().toLowerCase();
        if (value == 'song' ||
            value == 'songs' ||
            value == 'песня' ||
            value == 'песни') {
          return true;
        }
      }
    }
    for (final piece in subtitle.split(RegExp(r'[•·|]'))) {
      final value = piece.trim().toLowerCase();
      if (value == 'song' ||
          value == 'songs' ||
          value == 'песня' ||
          value == 'песни') {
        return true;
      }
    }
    return false;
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

  static String? _thumbnail(Map<String, dynamic> renderer, {String? videoId}) {
    String? raw;
    final thumb = renderer['thumbnail'];
    if (thumb is Map && thumb['thumbnails'] is List) {
      final list = thumb['thumbnails'] as List;
      if (list.isNotEmpty) {
        final last = list.last;
        if (last is Map && last['url'] is String) {
          raw = last['url'] as String;
        }
      }
    }
    if (raw == null) {
      final stack = <dynamic>[renderer];
      while (stack.isNotEmpty) {
        final node = stack.removeLast();
        if (node is Map) {
          final thumbs = node['thumbnails'];
          if (thumbs is List && thumbs.isNotEmpty) {
            final last = thumbs.last;
            if (last is Map && last['url'] is String) {
              raw = last['url'] as String;
              break;
            }
          }
          stack.addAll(node.values);
        } else if (node is List) {
          stack.addAll(node);
        }
      }
    }
    return upgradeYouTubeThumbnail(raw, videoId: videoId);
  }
}

final class _InnerTubeClient {
  const _InnerTubeClient({
    required this.name,
    required this.version,
    required this.clientNumber,
    required this.userAgent,
    this.extraClient = const <String, Object>{},
  });

  final String name;
  final String version;
  final String clientNumber;
  final String userAgent;
  final Map<String, Object> extraClient;
}
