import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show isNonMusicTrack;
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_models.dart';

/// Thin SoundCloud API client: `client_id` discovery, search, stream resolve.
final class SoundCloudClient {
  /// Creates the client. [dio] carries proxy and timeout settings.
  SoundCloudClient({required this.dio, this.store, this.log, this.loadMirrors});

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
    // Deduplicate ids and cap one uploader profile to three hits per page,
    // so a spam profile cannot flood the candidates with its uploads.
    final seenIds = <String>{};
    final profileCounts = <String, int>{};
    final tracks = <SourceTrack>[];
    for (final raw in collection) {
      if (raw is! Map<String, dynamic>) continue;
      final track = SoundCloudTrack.tryParse(raw);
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
    log?.call(
      'soundcloud: search "$query" ${tracks.length} hits in '
      '${stopwatch.elapsedMilliseconds} ms',
    );
    return tracks;
  }

  /// Resolves a public playlist or track URL into tracks.
  Future<List<SourceTrack>> resolvePlaylist(String url) async {
    final json = await _apiGet('/resolve', query: {'url': url});
    if (json['tracks'] is List) {
      final collection = json['tracks'] as List;
      return [
        for (final raw in collection)
          if (raw is Map<String, dynamic>)
            if (SoundCloudTrack.tryParse(raw) case final track?)
              track.toSourceTrack(),
      ];
    }
    final track = SoundCloudTrack.tryParse(json);
    if (track != null) return [track.toSourceTrack()];
    return const <SourceTrack>[];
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
    bool preferProgressive = false,
  }) async {
    final stopwatch = Stopwatch()..start();
    final track = await fetchTrack(ref.sourceId);
    var candidates = track.streams();
    if (preferProgressive) {
      // Windows: plain MP3 first, HLS only as the fallback.
      candidates = [
        ...candidates.where((t) => t.isProgressive),
        ...candidates.where((t) => t.isHls),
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
        log?.call(
          'soundcloud: playable ${ref.sourceId} '
          '${transcoding.protocol}/${transcoding.preset} in '
          '${stopwatch.elapsedMilliseconds} ms -> ${uri.host}',
        );
        return uri;
      } catch (error) {
        lastError = error;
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
    final data = _decodeJson(response.data);
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return data.cast<String, dynamic>();
    throw const FormatException('SoundCloud returned a non-object body');
  }

  Future<Response<dynamic>> _get(
    Uri uri, {
    required Map<String, String> query,
    CancelToken? cancelToken,
  }) {
    final target = uri.replace(
      queryParameters: {...uri.queryParameters, ...query},
    );
    return _request(target, cancelToken: cancelToken);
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

  static Object? _decodeJson(Object? data) {
    if (data is String) {
      try {
        return jsonDecode(data);
      } on FormatException {
        return data;
      }
    }
    return data;
  }
}
