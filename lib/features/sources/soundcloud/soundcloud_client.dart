import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/host_cooldown.dart';
import 'package:spacesound/core/utils/isolate_parse.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show isNonMusicTrack;
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_models.dart';

/// Thin SoundCloud API client: `client_id` discovery, search, stream resolve.
final class SoundCloudClient {
  /// Creates the client. [dio] carries proxy and timeout settings.
  SoundCloudClient({
    required this.dio,
    this.store,
    this.log,
    this.loadMirrors,
    HostCooldownRegistry? cooldown,
  }) : cooldown = cooldown ?? soundCloudHostCooldown;

  static final Uri _api = Uri.parse('https://api-v2.soundcloud.com');
  static final RegExp _scriptPattern = RegExp(
    r'src="(https://a-v2\.sndcdn\.com/assets/[^"]+\.js)"',
  );
  static final RegExp _clientIdPattern = RegExp(
    r'client_id:"([A-Za-z0-9]{32})"',
  );

  /// HTTP client with proxy settings.
  final Dio dio;

  /// Cache for the web `client_id`.
  final ClientIdStore? store;

  /// Optional log sink.
  final void Function(String message)? log;

  /// Loads proxy/mirror prefixes used when direct SoundCloud fails.
  final Future<List<Uri>> Function()? loadMirrors;

  /// Shared host cooldown registry (SoundCloud HLS receive timeouts).
  final HostCooldownRegistry cooldown;

  List<Uri>? _mirrors;
  String? _memoryId;
  Future<String>? _clientIdFuture;

  /// Public web `client_id`. Cached in memory and on disk.
  ///
  /// Concurrent callers share one scrape, so parallel SoundCloud queries do
  /// not download the web player bundle several times.
  Future<String> clientId({bool refresh = false}) {
    if (!refresh && _memoryId != null) return Future<String>.value(_memoryId!);
    final running = _clientIdFuture;
    if (running != null) return running;
    final future = _loadClientId(refresh: refresh);
    _clientIdFuture = future;
    return future.whenComplete(() {
      if (identical(_clientIdFuture, future)) _clientIdFuture = null;
    });
  }

  Future<String> _loadClientId({required bool refresh}) async {
    if (!refresh && _memoryId != null) return _memoryId!;
    if (!refresh && store != null) {
      final cached = await store!.read();
      if (cached != null) {
        _memoryId = cached;
        return cached;
      }
    }
    final id = await _scrapeClientId();
    _memoryId = id;
    await store?.write(id);
    log?.call('soundcloud: client_id from web');
    return id;
  }

  /// Searches tracks. Previews are returned but marked with `isPreview`.
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final stopwatch = Stopwatch()..start();
    final json = await _apiGet(
      '/search/tracks',
      query: {'q': query, 'limit': '$limit', 'offset': '$offset'},
      cancelToken: cancelToken,
    );
    final collection = json['collection'];
    if (collection is! List) return const <SourceTrack>[];
    // Large result trees are parsed on a background isolate.
    final tracks = await parseInIsolate(
      () => parseSoundCloudSearchInIsolate(collection),
    );
    log?.call(
      'soundcloud: search "$query" ${tracks.length} hits in '
      '${stopwatch.elapsedMilliseconds} ms',
    );
    return tracks;
  }

  /// Loads `/tracks/{trackId}/related`, filtering reposts, podcasts and long
  /// DJ sets.
  Future<List<SourceTrack>> fetchRelated(
    String trackId, {
    int limit = 25,
  }) async {
    final id = trackId.trim();
    if (id.isEmpty) return const <SourceTrack>[];
    try {
      final json = await _apiGetAny(
        '/tracks/$id/related',
        query: {'limit': '$limit'},
      );
      final collection = json is Map
          ? (json['collection'] ?? json['tracks'])
          : json;
      if (collection is! List) return const <SourceTrack>[];
      return await parseInIsolate(
        () => parseSoundCloudGraphInIsolate(collection, limit: limit),
      );
    } catch (error) {
      log?.call('soundcloud: related for $trackId failed: $error');
      return const <SourceTrack>[];
    }
  }

  /// Loads a trending genre chart (`/charts?kind=trending&genre=...`).
  Future<List<SourceTrack>> fetchGenreChart(
    String genre, {
    int limit = 25,
  }) async {
    final mapped = _mapGenreToSoundCloud(genre);
    if (mapped == null) return const <SourceTrack>[];
    try {
      final json = await _apiGetAny(
        '/charts',
        query: {
          'kind': 'trending',
          'genre': 'soundcloud:genres:$mapped',
          'limit': '$limit',
        },
      );
      final collection = json is Map
          ? (json['collection'] ?? json['tracks'])
          : json;
      if (collection is! List) return const <SourceTrack>[];
      return await parseInIsolate(
        () => parseSoundCloudGraphInIsolate(
          collection,
          limit: limit,
          chart: true,
        ),
      );
    } catch (error) {
      log?.call('soundcloud: genre chart $genre failed: $error');
      return const <SourceTrack>[];
    }
  }

  /// Maps an app genre key to a SoundCloud genre slug.
  static String? _mapGenreToSoundCloud(String genre) {
    const map = <String, String>{
      'pop': 'pop',
      'rock': 'rock',
      'rap': 'hiphoprap',
      'electronic': 'electronic',
      'phonk': 'electronic',
      'indie': 'indie',
      'metal': 'metal',
      'lofi': 'chillout',
      'classical': 'classical',
      'rnb': 'r&b',
    };
    final key = genre.trim().toLowerCase();
    if (key.isEmpty) return null;
    return map[key] ?? key;
  }

  /// Searches public SoundCloud user profiles and returns the first real
  /// avatar URL (placeholders are ignored), used as an artist photo fallback.
  Future<String?> searchUserAvatar(String query) async {
    final json = await _apiGet(
      '/search/users',
      query: {'q': query, 'limit': '5'},
    );
    final collection = json['collection'];
    if (collection is! List) return null;
    for (final raw in collection) {
      if (raw is! Map) continue;
      final user = raw.cast<String, dynamic>();
      final url = user['avatar_url'];
      if (url is! String || url.isEmpty) continue;
      final lower = url.toLowerCase();
      if (lower.contains('placeholder') || lower.contains('default_avatar')) {
        continue;
      }
      return url;
    }
    return null;
  }

  /// Resolves a public playlist or track URL into tracks.
  Future<List<SourceTrack>> resolvePlaylist(String url) async {
    final resolved = await resolvePlaylistDetails(url);
    return resolved.tracks;
  }

  /// Resolves a public playlist or track URL, keeping the playlist title.
  ///
  /// Short share links (`on.soundcloud.com/...`) are followed first. When
  /// the public API refuses the URL, the playlist is parsed from the page's
  /// hydration JSON instead.
  Future<({String? title, List<SourceTrack> tracks})> resolvePlaylistDetails(
    String url,
  ) async {
    var canonical = url.trim();
    if (canonical.isEmpty) {
      return (title: null, tracks: const <SourceTrack>[]);
    }
    try {
      canonical = await _resolveRedirect(Uri.parse(canonical));
    } catch (_) {
      // Keep the original URL when redirect resolution fails.
    }
    final parsed = Uri.tryParse(canonical);
    final cleaned =
        parsed == null || (parsed.query.isEmpty && parsed.fragment.isEmpty)
        ? canonical
        : Uri(
            scheme: parsed.scheme,
            userInfo: parsed.userInfo,
            host: parsed.host,
            port: parsed.hasPort ? parsed.port : null,
            path: parsed.path,
          ).toString();
    final candidates = <String>[canonical];
    if (cleaned != canonical) candidates.add(cleaned);

    for (final url in candidates) {
      try {
        final json = await _apiGet('/resolve', query: {'url': url});
        final kind = json['kind'];
        if (kind == 'user' ||
            (json['username'] is String && json['tracks'] is! List)) {
          final userId = json['id'];
          final username = json['username'] ?? json['permalink'];
          if (userId is num) {
            final tracks = await _fetchUserTracks(userId.toInt());
            return (
              title: username is String && username.trim().isNotEmpty
                  ? username.trim()
                  : null,
              tracks: tracks,
            );
          }
        }
        final title = json['title'];
        if (json['tracks'] is List) {
          final tracks = await _resolveRawTracks(json['tracks'] as List);
          return (
            title: title is String && title.trim().isNotEmpty
                ? title.trim()
                : null,
            tracks: tracks,
          );
        }
        final track = SoundCloudTrack.tryParse(json);
        if (track != null) {
          return (title: null, tracks: [track.toSourceTrack()]);
        }
      } catch (error) {
        log?.call('soundcloud: API resolve failed for $url: $error');
      }
      // Hydration fallback: the public page embeds the playlist JSON even when
      // the API requires a fresh client_id or rejects the share link.
      try {
        final html = await _getText(Uri.parse(url));
        final hydrated = await _parseHydration(html);
        if (hydrated.title != null || hydrated.tracks.isNotEmpty) {
          return hydrated;
        }
      } catch (error) {
        log?.call('soundcloud: hydration resolve failed for $url: $error');
      }
    }
    return (title: null, tracks: const <SourceTrack>[]);
  }

  /// Loads all public tracks of a SoundCloud user profile.
  Future<List<SourceTrack>> _fetchUserTracks(int userId) async {
    final tracks = <SourceTrack>[];
    final seen = <String>{};
    var offset = 0;
    while (offset < 2000) {
      final json = await _apiGet(
        '/users/$userId/tracks',
        query: {
          'limit': '200',
          'offset': '$offset',
          'linked_partitioning': '1',
        },
      );
      final rawCollection = json['collection'] ?? json['tracks'];
      if (rawCollection is! List || rawCollection.isEmpty) break;
      for (final raw in rawCollection) {
        if (raw is! Map) continue;
        final track = SoundCloudTrack.tryParse(raw.cast<String, dynamic>());
        if (track == null) continue;
        final parsed = track.toSourceTrack();
        if (seen.add(parsed.id)) tracks.add(parsed);
      }
      if (rawCollection.length < 200) break;
      offset += rawCollection.length;
    }
    return tracks;
  }

  /// Resolves playlist track entries, hydrating `{id: ...}` stubs that
  /// SoundCloud returns for all but the first few playlist tracks.
  Future<List<SourceTrack>> _resolveRawTracks(List rawTracks) async {
    final orderedIds = <int>[];
    final byId = <int, SourceTrack>{};
    final pending = <int>{};
    for (final raw in rawTracks) {
      int? id;
      Map? sound;
      if (raw is num) {
        id = raw.toInt();
      } else if (raw is Map) {
        final wrapped = raw['track'];
        sound = wrapped is Map ? wrapped : raw;
        final rawId = sound['id'];
        if (rawId is num) {
          id = rawId.toInt();
        } else if (rawId is String) {
          id = int.tryParse(rawId);
        }
      }
      if (id == null) continue;
      orderedIds.add(id);
      final title = sound?['title'];
      if (sound != null && title is String && title.trim().isNotEmpty) {
        final parsed = SoundCloudTrack.tryParse(sound.cast<String, dynamic>());
        if (parsed != null) {
          byId[id] = parsed.toSourceTrack();
          continue;
        }
      }
      pending.add(id);
    }
    if (pending.isNotEmpty) {
      final fetched = await _fetchTracksByIds(pending.toList());
      byId.addAll(fetched);
    }
    final result = <SourceTrack>[];
    final seen = <String>{};
    for (final id in orderedIds) {
      final track = byId[id];
      if (track == null) continue;
      if (seen.add(track.id)) result.add(track);
    }
    return result;
  }

  /// Fetches full track objects by numeric id in batches of 50.
  Future<Map<int, SourceTrack>> _fetchTracksByIds(List<int> ids) async {
    final result = <int, SourceTrack>{};
    const batchSize = 50;
    for (var start = 0; start < ids.length; start += batchSize) {
      final batch = ids.sublist(
        start,
        start + batchSize > ids.length ? ids.length : start + batchSize,
      );
      try {
        final response = await _apiGetAny(
          '/tracks',
          query: {'ids': batch.join(',')},
        );
        final list = response is List
            ? response
            : (response is Map && response['collection'] is List
                  ? response['collection'] as List
                  : const <Object>[]);
        for (final raw in list) {
          if (raw is! Map) continue;
          final track = SoundCloudTrack.tryParse(raw.cast<String, dynamic>());
          if (track != null) {
            result[track.id] = track.toSourceTrack();
          }
        }
      } catch (error) {
        log?.call('soundcloud: batch track hydration failed: $error');
      }
    }
    return result;
  }

  Future<String> _resolveRedirect(Uri uri) async {
    var current = uri;
    for (var hop = 0; hop < 5; hop++) {
      final short =
          current.host == 'on.soundcloud.com' ||
          current.host == 'snd.sc' ||
          current.host == 'soundcloud.app.goo.gl';
      if (!short) return current.toString();
      final response = await dio.get<dynamic>(
        current.toString(),
        options: Options(
          followRedirects: false,
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
          connectTimeout: NetworkLimits.soundCloudConnectTimeout,
          receiveTimeout: NetworkLimits.soundCloudReceiveTimeout,
          headers: const {'User-Agent': NetworkLimits.browserUserAgent},
        ),
      );
      final location = response.headers.value('location');
      if (location == null || location.isEmpty) return current.toString();
      current = current.resolve(location);
    }
    return current.toString();
  }

  Future<({String? title, List<SourceTrack> tracks})> _parseHydration(
    String html,
  ) async {
    const marker = 'window.__sc_hydration = ';
    final start = html.indexOf(marker);
    if (start < 0) return (title: null, tracks: const <SourceTrack>[]);
    final bodyStart = start + marker.length;
    final end = html.indexOf('</script>', bodyStart);
    final raw = html
        .substring(bodyStart, end < 0 ? html.length : end)
        .trim()
        .replaceFirst(RegExp(r';\s*$'), '');
    final decoded = jsonDecode(raw);
    if (decoded is! List) return (title: null, tracks: const <SourceTrack>[]);
    String? title;
    final tracks = <SourceTrack>[];
    final seen = <String>{};
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final kind = entry['hydratable'];
      final data = entry['data'];
      if (kind == 'playlist' && data is Map) {
        final name = data['title'];
        if (name is String && name.trim().isNotEmpty) title = name.trim();
        final list = data['tracks'];
        if (list is List) {
          for (final track in await _resolveRawTracks(list)) {
            if (seen.add(track.id)) tracks.add(track);
          }
        }
      } else if (kind == 'user' && data is Map) {
        final name = data['username'] ?? data['permalink'];
        if (name is String && name.trim().isNotEmpty) title = name.trim();
        final id = data['id'];
        if (id is num) {
          for (final track in await _fetchUserTracks(id.toInt())) {
            if (seen.add(track.id)) tracks.add(track);
          }
        }
      } else if (kind == 'sound' && data is Map) {
        final track = SoundCloudTrack.tryParse(data.cast<String, dynamic>());
        if (track != null) {
          final parsed = track.toSourceTrack();
          if (seen.add(parsed.id)) tracks.add(parsed);
        }
      }
    }
    return (title: title, tracks: tracks);
  }

  /// Reads one track by id.
  Future<SoundCloudTrack> fetchTrack(String id) async {
    final json = await _apiGet('/tracks/$id');
    final track = SoundCloudTrack.tryParse(json);
    if (track == null) {
      throw StateError('SoundCloud returned an unknown track $id');
    }
    return track;
  }

  /// Resolves a playable URL: progressive file or plain HLS playlist.
  ///
  /// With [preferProgressive] the plain MP3 file is tried first. Each
  /// transcoding is resolved in turn, so one broken preset cannot block the
  /// track.
  Future<Uri> resolvePlayable(
    TrackRef ref, {
    bool preferProgressive = true,
  }) async => (await resolvePlayableInfo(
    ref,
    preferProgressive: preferProgressive,
  )).uri;

  /// Resolves a playable URL and reports whether it is a Go+ preview.
  ///
  /// A true short track (an interlude of 35 seconds and less that the app
  /// already knows is short) is not treated as a preview. The flag lets the
  /// resolver keep a 30-second fragment as the last fallback only.
  Future<({Uri uri, bool isPreview})> resolvePlayableInfo(
    TrackRef ref, {
    bool preferProgressive = true,
  }) async {
    final stopwatch = Stopwatch()..start();
    final track = await fetchTrack(ref.sourceId);
    final uri = await _resolveTrackStream(
      track,
      ref,
      preferProgressive: preferProgressive,
      stopwatch: stopwatch,
    );
    return (
      uri: uri,
      isPreview: isGoPlusPreview(track, expected: ref.duration),
    );
  }

  /// `true` when [track] is a cut Go+ fragment rather than a full upload.
  static bool isGoPlusPreview(SoundCloudTrack track, {Duration? expected}) {
    // The app already knows the track is short: play it as is.
    if (expected != null &&
        expected > Duration.zero &&
        expected <= SoundCloudTrack.previewMaxDuration) {
      return false;
    }
    return track.isPreview;
  }

  Future<Uri> _resolveTrackStream(
    SoundCloudTrack track,
    TrackRef ref, {
    required bool preferProgressive,
    required Stopwatch stopwatch,
  }) async {
    var candidates = track.streams();
    if (preferProgressive) {
      // Plain MP3 first on every platform: ExoPlayer plays it directly
      // without the local HLS bridge; HLS is only the fallback.
      candidates = [
        ...candidates.where((t) => t.isProgressive),
        ...candidates.where((t) => t.isHls),
        ...candidates.where((t) => !t.isProgressive && !t.isHls),
      ];
    }
    if (candidates.isEmpty) {
      throw StateError('No playable stream for ${ref.sourceId}');
    }
    Object? lastError;
    for (final transcoding in candidates) {
      try {
        final json = await _apiGet(transcoding.url, absolute: true);
        final url = json['url'];
        if (url is! String || url.isEmpty) {
          throw StateError('SoundCloud returned no stream URL');
        }
        final uri = Uri.parse(url);
        // A stalled HLS host is never played again during its cooldown: skip
        // this transcoding and let the caller fall through to the next source.
        if (_isHlsUri(uri) && cooldown.isCoolingUri(uri)) {
          lastError = StateError(
            'SoundCloud HLS host ${uri.host} is in cooldown',
          );
          log?.call(
            'soundcloud: playable ${ref.sourceId} '
            '${transcoding.protocol}/${transcoding.preset} skipped, '
            '${uri.host} cooling',
          );
          continue;
        }
        log?.call(
          'soundcloud: playable ${ref.sourceId} '
          '${transcoding.protocol}/${transcoding.preset} in '
          '${stopwatch.elapsedMilliseconds} ms -> ${uri.host}',
        );
        return uri;
      } catch (error) {
        lastError = error;
        log?.call(
          'soundcloud: playable ${ref.sourceId} '
          '${transcoding.protocol}/${transcoding.preset} failed: $error',
        );
      }
    }
    throw lastError ?? StateError('SoundCloud stream unavailable');
  }

  /// Cheap availability check for the diagnostics screen.
  Future<void> probe() async {
    await searchTracks('soundcloud', limit: 1);
  }

  Future<String> _scrapeClientId() async {
    final html = await _getText(Uri.parse('https://soundcloud.com/'));
    final scripts = _scriptPattern
        .allMatches(html)
        .map((match) => match.group(1)!)
        .toList();
    for (final script in scripts.reversed) {
      final js = await _getText(Uri.parse(script));
      final match = _clientIdPattern.firstMatch(js);
      final id = match?.group(1);
      if (id != null) return id;
    }
    throw StateError('SoundCloud client_id not found');
  }

  Future<Map<String, dynamic>> _apiGet(
    String path, {
    Map<String, String> query = const <String, String>{},
    CancelToken? cancelToken,
    bool absolute = false,
  }) async {
    final data = await _apiGetAny(
      path,
      query: query,
      cancelToken: cancelToken,
      absolute: absolute,
    );
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return data.cast<String, dynamic>();
    throw const FormatException('SoundCloud returned a non-object body');
  }

  Future<dynamic> _apiGetAny(
    String path, {
    Map<String, String> query = const <String, String>{},
    CancelToken? cancelToken,
    bool absolute = false,
  }) async {
    final uri = absolute ? Uri.parse(path) : _api.resolve(path);
    var id = await clientId();
    var response = await _get(
      uri,
      query: {...query, 'client_id': id},
      cancelToken: cancelToken,
    );

    if (response.statusCode == 401 || response.statusCode == 403) {
      id = await clientId(refresh: true);
      response = await _get(
        uri,
        query: {...query, 'client_id': id},
        cancelToken: cancelToken,
      );
    }

    if (response.statusCode != 200) {
      throw StateError('SoundCloud HTTP ${response.statusCode} for $uri');
    }
    return _decodeJsonAsync(response.data);
  }

  Future<Response<dynamic>> _get(
    Uri uri, {
    required Map<String, String> query,
    CancelToken? cancelToken,
    ResponseType responseType = ResponseType.plain,
  }) {
    final target = uri.replace(
      queryParameters: {...uri.queryParameters, ...query},
    );
    return _request(
      target,
      cancelToken: cancelToken,
      responseType: responseType,
    );
  }

  Future<String> _getText(Uri target) async {
    final response = await _request(target, responseType: ResponseType.plain);
    final data = response.data;
    if (data is String) return data;
    return data?.toString() ?? '';
  }

  /// Performs one SoundCloud GET with its own timeouts. When the direct
  /// connection times out or fails, the configured proxy mirrors are tried.
  Future<Response<dynamic>> _request(
    Uri target, {
    ResponseType responseType = ResponseType.json,
    CancelToken? cancelToken,
  }) async {
    final options = Options(
      responseType: responseType,
      connectTimeout: NetworkLimits.soundCloudConnectTimeout,
      receiveTimeout: NetworkLimits.soundCloudReceiveTimeout,
      sendTimeout: NetworkLimits.soundCloudSendTimeout,
      headers: const {'User-Agent': NetworkLimits.browserUserAgent},
    );
    try {
      return await dio.get<dynamic>(
        target.toString(),
        cancelToken: cancelToken,
        options: options,
      );
    } on DioException catch (error, stack) {
      if (error.type == DioExceptionType.receiveTimeout) {
        cooldown.markUri(target);
        log?.call(
          'soundcloud: ${target.host} receiveTimeout, cooling '
          '${HostCooldownRegistry.defaultCooldown.inMinutes} min',
        );
      }
      if (!_isConnectionFailure(error) || (cancelToken?.isCancelled ?? false)) {
        rethrow;
      }
      final mirrors = await _mirrorsForFallback();
      Object lastError = error;
      StackTrace lastStack = stack;
      for (final mirror in mirrors) {
        final proxied = _proxyUri(mirror, target);
        if (proxied == null) continue;
        try {
          final response = await dio.get<dynamic>(
            proxied.toString(),
            cancelToken: cancelToken,
            options: options,
          );
          log?.call(
            'soundcloud: mirror ${mirror.host} served '
            '${target.host}${target.path}',
          );
          return response;
        } on DioException catch (mirrorError, mirrorStack) {
          if (cancelToken?.isCancelled ?? false) rethrow;
          lastError = mirrorError;
          lastStack = mirrorStack;
        } catch (mirrorError, mirrorStack) {
          lastError = mirrorError;
          lastStack = mirrorStack;
        }
      }
      Error.throwWithStackTrace(lastError, lastStack);
    }
  }

  Future<List<Uri>> _mirrorsForFallback() async {
    final cached = _mirrors;
    if (cached != null) return cached;
    try {
      final loaded = await loadMirrors?.call() ?? const <Uri>[];
      if (loaded.isNotEmpty) _mirrors = loaded;
      return loaded;
    } catch (_) {
      return const <Uri>[];
    }
  }

  static bool _isHlsUri(Uri uri) {
    final path = uri.path.toLowerCase();
    if (path.endsWith('.m3u8')) return true;
    return uri.toString().toLowerCase().contains('.m3u8');
  }

  static bool _isConnectionFailure(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.unknown:
        return error.error is SocketException;
      case DioExceptionType.badResponse:
      case DioExceptionType.cancel:
      case DioExceptionType.badCertificate:
      case DioExceptionType.transformTimeout:
        return false;
    }
  }

  static Uri? _proxyUri(Uri mirror, Uri target) {
    final template = mirror.toString();
    final encoded = Uri.encodeComponent(target.toString());
    final raw = template.contains('{url}')
        ? template.replaceAll('{url}', encoded)
        : '$template$encoded';
    return Uri.tryParse(raw);
  }

  static Future<Object?> _decodeJsonAsync(Object? data) async {
    if (data is String) {
      try {
        return await decodeJsonInIsolate(data);
      } on FormatException {
        return data;
      }
    }
    return data;
  }
}

/// Top-level isolate parser for a related-tracks or genre-chart collection.
///
/// Drops podcasts, reposts, previews and long DJ sets/mixes. Deduplicates ids
/// and caps one uploader to four tracks per page.
List<SourceTrack> parseSoundCloudGraphInIsolate(
  List collection, {
  int limit = 25,
  bool chart = false,
}) {
  final seenIds = <String>{};
  final profileCounts = <String, int>{};
  final tracks = <SourceTrack>[];
  final longMix = RegExp(
    r'\b(dj\s*set|live\s*set|podcast|mixtape|full\s*album|megamix)\b',
  );
  for (final raw in collection) {
    if (tracks.length >= limit) break;
    var map = raw;
    if (chart && raw is Map && raw['track'] is Map) {
      map = raw['track'];
    }
    if (map is! Map) continue;
    final track = SoundCloudTrack.tryParse(map.cast<String, dynamic>());
    if (track == null) continue;
    final parsed = track.toSourceTrack();
    if (parsed.isPreview || isNonMusicTrack(parsed)) continue;
    if (parsed.isCompilation) continue;
    if (parsed.duration != null &&
        parsed.duration! > const Duration(minutes: 12)) {
      continue;
    }
    final text = '${parsed.title} ${parsed.artist} ${parsed.description ?? ''}'
        .toLowerCase();
    if (longMix.hasMatch(text)) continue;
    if (RegExp(r'\brepost\b').hasMatch(text)) continue;
    if (!seenIds.add(parsed.id)) continue;
    final profile = parsed.artist.trim().toLowerCase();
    final count = profileCounts[profile] ?? 0;
    if (profile.isNotEmpty && count >= 4) continue;
    profileCounts[profile] = count + 1;
    tracks.add(parsed);
  }
  return tracks;
}

/// Top-level isolate parser for a `collection` array of SoundCloud tracks.
///
/// Deduplicates ids and caps one uploader profile to three hits per page, so
/// a spam profile cannot flood the candidates with its uploads.
List<SourceTrack> parseSoundCloudSearchInIsolate(List collection) {
  final seenIds = <String>{};
  final profileCounts = <String, int>{};
  final tracks = <SourceTrack>[];
  for (final raw in collection) {
    if (raw is! Map) continue;
    final track = SoundCloudTrack.tryParse(raw.cast<String, dynamic>());
    if (track == null) continue;
    final parsed = track.toSourceTrack();
    if (isNonMusicTrack(parsed)) continue;
    if (!seenIds.add(parsed.id)) continue;
    final profile = parsed.artist.trim().toLowerCase();
    final count = profileCounts[profile] ?? 0;
    if (profile.isNotEmpty && count >= 3) continue;
    profileCounts[profile] = count + 1;
    tracks.add(parsed);
  }
  return tracks;
}
