import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/utils/isolate_parse.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show isNonMusicTrack;
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart'
    show artistCreditMatches;
import 'package:spacesound/features/sources/models/artist_hit.dart';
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
    this.preferLowBitrate,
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

  /// Optional smart-bitrate hook: returns `true` when a long track should use
  /// a lower bitrate (repeated buffering or mobile data saver). Never based
  /// on latency alone.
  final bool Function(TrackRef ref)? preferLowBitrate;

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

  /// Searches artist channels through YouTube Music (InnerTube).
  ///
  /// Only channel results are kept: song and album rows are skipped, so the
  /// picker gets real artist names with channel photos.
  Future<List<ArtistHit>> searchArtists(
    String query, {
    int limit = 24,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <ArtistHit>[];
    final json = await _post(
      'search',
      {'query': trimmed},
      gl: region,
      cancelToken: cancelToken,
    );
    if (json == null) return const <ArtistHit>[];
    return YtMusicParser.parseArtists(json, limit: limit);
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

  /// Fetches the Related tab for [videoId].
  ///
  /// `next` returns the watch-next/related graph, and its `browseId` targets
  /// are followed through `browse` so related shelves are not skipped.
  Future<List<SourceTrack>> fetchRelated(String videoId) async {
    if (videoId.trim().isEmpty) return const <SourceTrack>[];
    final json = await _post('next', {
      'videoId': videoId,
      'playlistId': 'RDAMVM$videoId',
    }, gl: region);
    if (json == null) return const <SourceTrack>[];
    final out = <SourceTrack>[];
    final seen = <String>{};
    void addAll(List<SourceTrack> tracks) {
      for (final track in tracks) {
        if (seen.add(track.id)) out.add(track);
      }
    }

    addAll(await parseInIsolate(() => YtMusicParser.parseTracks(json)));
    final browseIds = _relatedBrowseIds(json);
    for (final browseId in browseIds.take(2)) {
      try {
        final relatedJson = await _post('browse', {
          'browseId': browseId,
        }, gl: region);
        if (relatedJson == null) continue;
        addAll(
          await parseInIsolate(() => YtMusicParser.parseTracks(relatedJson)),
        );
        if (out.length >= 25) break;
      } catch (error) {
        log?.call('youtube music related $browseId failed: $error');
      }
    }
    return out.take(30).toList(growable: false);
  }

  /// Browse targets that carry related tracks in a `next` response.
  static List<String> _relatedBrowseIds(dynamic json) {
    final ids = <String>[];
    final seen = <String>{};
    void walk(Object? node) {
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
        return;
      }
      if (node is! Map) return;
      for (final key in const ['browseId', 'browse_id']) {
        final value = node[key];
        if (value is String &&
            value.isNotEmpty &&
            (value.startsWith('MPTR') || value.startsWith('FEmusic')) &&
            seen.add(value)) {
          ids.add(value);
        }
      }
      for (final value in node.values) {
        if (value is Map || value is List) walk(value);
      }
    }

    walk(json);
    return ids;
  }

  /// Fetches albums and singles from the artist channel card on YouTube Music.
  ///
  /// The channel is found by exact artist name, then its `browse` tab is read
  /// directly (instead of a general text search that picks namesakes).
  Future<List<ArtistRelease>> fetchArtistReleases(
    String artist, {
    int limit = 40,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const <ArtistRelease>[];
    final channelId = await _resolveArtistChannelId(name);
    if (channelId == null) return const <ArtistRelease>[];
    final json = await _post('browse', {
      'browseId': channelId,
      'params': 'ggMCCAI%3D',
    }, gl: region);
    if (json == null) return const <ArtistRelease>[];
    return parseArtistAlbumReleases(json, artist: name, limit: limit);
  }

  /// Finds the channel id of [name] in the YouTube artist search results.
  Future<String?> _resolveArtistChannelId(String name) async {
    try {
      final response = await dio.get<String>(
        'https://www.youtube.com/results',
        queryParameters: {'search_query': name, 'sp': 'EgIQAg%3D%3D'},
        options: Options(
          responseType: ResponseType.plain,
          headers: const {
            'User-Agent': NetworkLimits.browserUserAgent,
            'Accept-Language': 'ru,en;q=0.8',
          },
        ),
      );
      final html = response.data ?? '';
      const marker = 'ytInitialData';
      final index = html.indexOf(marker);
      if (index < 0) return null;
      final braceStart = html.indexOf('{', index);
      if (braceStart < 0) return null;
      var depth = 0;
      var inString = false;
      var escaped = false;
      var end = -1;
      for (var i = braceStart; i < html.length; i++) {
        final char = html.codeUnitAt(i);
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (char == 0x5C) {
            escaped = true;
          } else if (char == 0x22) {
            inString = false;
          }
          continue;
        }
        if (char == 0x22) {
          inString = true;
        } else if (char == 0x7B) {
          depth++;
        } else if (char == 0x7D) {
          depth--;
          if (depth == 0) {
            end = i;
            break;
          }
        }
      }
      if (end < 0) return null;
      final data = jsonDecode(html.substring(braceStart, end + 1));
      String? found;
      void walk(Object? node) {
        if (found != null) return;
        if (node is List) {
          for (final item in node) {
            walk(item);
          }
          return;
        }
        if (node is! Map) return;
        final channel = node['channelRenderer'];
        if (channel is Map) {
          final titleNode = channel['title'];
          final title = titleNode is Map
              ? YtMusicParser._runsText(titleNode)
              : titleNode?.toString() ?? '';
          final id = channel['channelId']?.toString();
          if (id != null && id.isNotEmpty && artistCreditMatches(title, name)) {
            found = id;
            return;
          }
        }
        for (final value in node.values) {
          if (value is Map || value is List) walk(value);
        }
      }

      walk(data);
      return found;
    } catch (_) {
      return null;
    }
  }

  /// Parses album and single cards from a YouTube Music channel response.
  static List<ArtistRelease> parseArtistAlbumReleases(
    dynamic json, {
    required String artist,
    int limit = 40,
  }) {
    final out = <ArtistRelease>[];
    final seen = <String>{};
    void walk(Object? node) {
      if (out.length >= limit) return;
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
        return;
      }
      if (node is! Map) return;
      final renderer = node['musicTwoRowItemRenderer'];
      if (renderer is Map) {
        final title = YtMusicParser._runsText(renderer['title']);
        final subtitle = YtMusicParser._runsText(renderer['subtitle']);
        String? browseId;
        final nav = renderer['navigationEndpoint'];
        if (nav is Map) {
          final browse = nav['browseEndpoint'];
          if (browse is Map) {
            final id = browse['browseId']?.toString();
            if (id != null &&
                (id.startsWith('MPRE') || id.startsWith('OLAK'))) {
              browseId = id;
            }
          }
        }
        if (title.isNotEmpty && browseId != null) {
          final key = normalizeReleaseTitle(title);
          if (key.isNotEmpty && seen.add(key)) {
            String? artwork;
            final thumb = renderer['thumbnailRenderer'];
            if (thumb is Map) {
              final list = thumb['musicThumbnailRenderer'];
              if (list is Map && list['thumbnail'] is Map) {
                final thumbs = (list['thumbnail'] as Map)['thumbnails'];
                if (thumbs is List && thumbs.isNotEmpty) {
                  final last = thumbs.last;
                  if (last is Map && last['url'] is String) {
                    artwork = last['url'] as String;
                  }
                }
              }
            }
            final yearMatch = RegExp(r'\b(19|20)\d{2}\b').firstMatch(subtitle);
            final year = yearMatch == null
                ? null
                : int.tryParse(yearMatch.group(0)!);
            out.add(
              ArtistRelease(
                title: title,
                artist: artist,
                source: 'youtube',
                kind: classifyReleaseKind(title: title, type: subtitle),
                artworkUrl: artwork,
                releaseDate: year == null ? null : DateTime(year),
                id: browseId,
              ),
            );
          }
        }
      }
      for (final value in node.values) {
        if (value is Map || value is List) walk(value);
      }
    }

    walk(json);
    return out;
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
        final preferLow = preferLowBitrate?.call(ref) ?? false;
        if (preferLow) {
          log?.call(
            'youtube ${ref.sourceId}: smart bitrate lowered '
            '(duration=${ref.duration?.inSeconds}s)',
          );
        }
        for (final uri in parseAudioStreamUris(
          json,
          preferLowBitrate: preferLow,
        )) {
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
  ///
  /// By default the highest bitrate wins (m4a preferred). With
  /// [preferLowBitrate] the lowest-bitrate Opus/M4A stream is offered first.
  static List<Uri> parseAudioStreamUris(
    dynamic json, {
    bool preferLowBitrate = false,
  }) {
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
      final bitA = (a['bitrate'] as num?)?.toInt() ?? 0;
      final bitB = (b['bitrate'] as num?)?.toInt() ?? 0;
      if (preferLowBitrate) {
        // Lower bitrate first; Opus/webm and M4A are both accepted.
        if (bitA != bitB) return bitA.compareTo(bitB);
        return _containerPref(_containerOf(a))
            .compareTo(_containerPref(_containerOf(b)));
      }
      final prefA = _containerPref(_containerOf(a));
      final prefB = _containerPref(_containerOf(b));
      if (prefA != prefB) return prefA.compareTo(prefB);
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
  /// Collects artist channel results from a YouTube Music search response.
  static List<ArtistHit> parseArtists(dynamic json, {int limit = 24}) {
    final out = <ArtistHit>[];
    final seen = <String>{};
    void collect(dynamic node) {
      if (out.length >= limit) return;
      if (node is List) {
        for (final item in node) {
          if (out.length >= limit) return;
          collect(item);
        }
        return;
      }
      if (node is! Map) return;
      final raw = node['musicResponsiveListItemRenderer'];
      if (raw is Map) {
        final hit = _parseArtistRenderer(raw.cast<String, dynamic>());
        if (hit != null && seen.add(hit.name.toLowerCase())) out.add(hit);
      }
      for (final value in node.values) {
        if (out.length >= limit) return;
        collect(value);
      }
    }

    collect(json);
    return out.length > limit ? out.take(limit).toList(growable: false) : out;
  }

  static ArtistHit? _parseArtistRenderer(Map<String, dynamic> renderer) {
    final flex = renderer['flexColumns'];
    if (flex is! List || flex.isEmpty) return null;
    final first = _columnRuns(flex.first);
    String? name;
    for (final run in first) {
      final endpoint = run['navigationEndpoint'];
      if (endpoint is! Map) continue;
      final browse = endpoint['browseEndpoint'];
      if (browse is! Map) continue;
      final configs = browse['browseEndpointContextSupportedConfigs'];
      final musicConfig = configs is Map
          ? configs['browseEndpointContextMusicConfig']
          : null;
      final pageType = musicConfig is Map ? musicConfig['pageType'] : null;
      if (pageType != 'MUSIC_PAGE_TYPE_ARTIST') continue;
      final text = run['text'];
      if (text is String && text.trim().isNotEmpty) {
        name = text.trim();
        break;
      }
    }
    if (name == null) return null;
    final thumbnails = _thumbnailUrls(renderer);
    final avatar = thumbnails.isEmpty ? null : thumbnails.last;
    return ArtistHit(name: name, avatarUrl: avatar, source: 'youtube');
  }

  static List<Map<String, dynamic>> _columnRuns(dynamic column) {
    if (column is! Map) return const <Map<String, dynamic>>[];
    final renderer = column['musicResponsiveListItemFlexColumnRenderer'];
    if (renderer is! Map) return const <Map<String, dynamic>>[];
    final text = renderer['text'];
    if (text is! Map) return const <Map<String, dynamic>>[];
    final runs = text['runs'];
    if (runs is! List) return const <Map<String, dynamic>>[];
    return [
      for (final run in runs)
        if (run is Map) run.cast<String, dynamic>(),
    ];
  }

  static List<String> _thumbnailUrls(Map<String, dynamic> renderer) {
    final thumbnail = renderer['thumbnail'];
    if (thumbnail is! Map) return const <String>[];
    final music = thumbnail['musicThumbnailRenderer'];
    if (music is! Map) return const <String>[];
    final inner = music['thumbnail'];
    if (inner is! Map) return const <String>[];
    final list = inner['thumbnails'];
    if (list is! List) return const <String>[];
    return [
      for (final item in list)
        if (item is Map && item['url'] is String && item['url'].isNotEmpty)
          upgradeYouTubeThumbnail(item['url'] as String) ??
              item['url'] as String,
    ];
  }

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
