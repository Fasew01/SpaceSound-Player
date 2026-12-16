import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/hls_playlist.dart';
import 'package:spacesound/core/config/network_limits.dart';

/// Local bridge for HLS streams (spec 4.5).
///
/// Two ways to play a SoundCloud HLS track:
///
/// * [bridge] rewrites the playlist, so the player streams segments itself.
///   Android and iOS (`just_audio`) use this.
/// * [prepareProgressive] downloads the init segment and all media segments,
///   joins them into one fragmented MP4 file and returns a local address.
///   Windows uses this: libmpv sends every `.m3u8` URL to its plain m3u
///   parser, so HLS tags are ignored and playback never starts.
final class HlsProxy {
  HlsProxy._(this._server, this._dio, this._log, this._cacheDirectory);

  final HttpServer _server;
  final Dio _dio;
  final void Function(String message)? _log;
  final Directory _cacheDirectory;

  /// Downloads in flight, so one track is fetched once.
  final Map<String, Future<Uri?>> _downloads = <String, Future<Uri?>>{};

  /// Binds a loopback server on a free port and prepares the stream cache.
  static Future<HlsProxy> start({
    required Dio dio,
    void Function(String message)? log,
    Directory? cacheDirectory,
  }) async {
    final cache =
        cacheDirectory ??
        Directory('${Directory.systemTemp.path}/spacesound_streams');
    try {
      await cache.create(recursive: true);
    } catch (_) {
      // A missing cache only costs a fresh download.
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = HlsProxy._(server, dio, log, cache);
    server.listen(proxy._handle);
    unawaited(proxy._trimCache());
    log?.call('hls bridge on 127.0.0.1:${server.port}');
    return proxy;
  }

  /// Loopback address of the bridge.
  Uri get baseUri => Uri.parse('http://127.0.0.1:${_server.port}/');

  /// Address to give the player for the remote [playlist].
  Uri bridge(Uri playlist) => baseUri
      .resolve('master.m3u8')
      .replace(queryParameters: {'u': _encode(playlist)});

  /// Local MP4 address for [playlist], downloaded and joined on first use.
  ///
  /// The result plays in libmpv as a normal file: seeking, duration and pause
  /// all work. `null` means the track has no usable segments.
  Future<Uri?> prepareProgressive(Uri playlist) async {
    final key = _cacheKey(playlist);
    final cached = File('${_cacheDirectory.path}/$key.mp4');
    if (await _isReady(cached)) return cached.uri;
    final running = _downloads[key];
    if (running != null) return running;
    final task = _download(key, playlist, cached);
    _downloads[key] = task;
    try {
      return await task;
    } finally {
      unawaited(_downloads.remove(key));
    }
  }

  /// Stops serving.
  Future<void> close() async {
    await _server.close(force: true);
  }

  static String _encode(Uri uri) => base64Url.encode(utf8.encode('$uri'));

  static Uri _decode(String value) =>
      Uri.parse(utf8.decode(base64Url.decode(value)));

  Future<void> _handle(HttpRequest request) async {
    final target = request.uri.queryParameters['u'];
    if (target == null) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final remote = _decode(target);
    try {
      if (request.uri.path.endsWith('.m3u8')) {
        await _servePlaylist(request, remote);
      } else {
        await _serveSegment(request, remote);
      }
    } catch (error) {
      _log?.call('hls bridge: $error');
      try {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      } catch (_) {
        // The response may already be committed.
      }
    }
  }

  /// Headers that SoundCloud expects on playlist and segment requests.
  static const Map<String, String> _upstreamHeaders = {
    'User-Agent': NetworkLimits.browserUserAgent,
    'Referer': 'https://soundcloud.com/',
    'Accept': '*/*',
  };

  Future<void> _servePlaylist(HttpRequest request, Uri remote) async {
    final body = await _fetchPlaylist(remote);
    final rewritten = rewritePlaylist(
      playlist: body.text,
      base: body.base,
      map: (segment) => baseUri
          .resolve('segment')
          .replace(queryParameters: {'u': _encode(segment)})
          .toString(),
    );
    final bytes = utf8.encode(rewritten);
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.set(
        HttpHeaders.contentTypeHeader,
        'application/vnd.apple.mpegurl',
      )
      ..headers.contentLength = bytes.length
      ..add(bytes);
    await request.response.close();
    _log?.call('hls bridge: playlist ${remote.host}');
  }

  Future<void> _serveSegment(HttpRequest request, Uri remote) async {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final response = await _dio.get<ResponseBody>(
      remote.toString(),
      options: Options(
        responseType: ResponseType.stream,
        validateStatus: (status) => status != null,
        headers: {..._upstreamHeaders, HttpHeaders.rangeHeader: ?range},
      ),
    );
    request.response.statusCode = response.statusCode ?? 200;
    for (final header in const [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentLengthHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
    ]) {
      final value = response.headers.value(header);
      if (value != null) request.response.headers.set(header, value);
    }
    await request.response.addStream(response.data!.stream);
    await request.response.close();
  }

  Future<({String text, Uri base})> _fetchPlaylist(Uri remote) async {
    final body = await _dio.get<String>(
      remote.toString(),
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          ..._upstreamHeaders,
          'Accept': 'application/vnd.apple.mpegurl,application/x-mpegURL,*/*',
        },
      ),
    );
    return (text: body.data ?? '', base: _finalUri(body, remote));
  }

  /// Downloads the whole track and joins it into one MP4 file.
  Future<Uri?> _download(String key, Uri playlist, File target) async {
    final stopwatch = Stopwatch()..start();
    final body = await _fetchPlaylist(playlist);
    if (body.text.trim().isEmpty) {
      throw StateError('SoundCloud returned an empty HLS playlist');
    }
    if (playlistIsEncrypted(body.text)) {
      // Encrypted HLS needs AES keys; the queue skips such tracks.
      throw StateError('Encrypted HLS stream is not supported');
    }
    final segments = playlistSegments(body.text, base: body.base);
    if (segments.isEmpty) return null;
    final init = playlistInitSegment(body.text, base: body.base);
    final playlistMs = stopwatch.elapsedMilliseconds;
    final part = File('${target.path}.part');
    final sink = part.openWrite();
    try {
      if (init != null) {
        sink.add(await _fetchBytes(init));
      }
      var written = 0;
      var submitted = 0;
      final pending = <int, Future<List<int>>>{};
      // A wider window keeps more segment downloads in flight; local 40-150 KB
      // segments arrive faster and the merge time drops.
      const window = 12;
      while (written < segments.length) {
        while (submitted < segments.length && pending.length < window) {
          pending[submitted] = _fetchBytes(segments[submitted]);
          submitted++;
        }
        sink.add(await pending.remove(written)!);
        written++;
      }
      await sink.flush();
      await sink.close();
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      _log?.call(
        'hls bridge: playlist ready in $playlistMs ms (${segments.length} '
        'segments), merged (${await target.length()} bytes) in '
        '${stopwatch.elapsedMilliseconds} ms total',
      );
      await _trimCache(keep: target);
      return target.uri;
    } catch (error) {
      try {
        await sink.close();
      } catch (_) {
        // The sink may already be closed.
      }
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {
        // A locked file is removed on the next start.
      }
      _log?.call('hls bridge: merge failed for $key: $error');
      rethrow;
    }
  }

  /// Fetches one segment, with one retry for a flaky connection.
  Future<List<int>> _fetchBytes(Uri uri) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await _dio.get<List<int>>(
          uri.toString(),
          options: Options(
            responseType: ResponseType.bytes,
            headers: _upstreamHeaders,
          ),
        );
        final bytes = response.data;
        if (response.statusCode == 200 && bytes != null && bytes.isNotEmpty) {
          return bytes;
        }
        lastError = StateError('segment HTTP ${response.statusCode}');
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? StateError('segment unavailable');
  }

  static Future<bool> _isReady(File file) async {
    try {
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  /// Stable file name for a playlist: host, path and preset, no tokens.
  static String _cacheKey(Uri playlist) {
    var hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode('${playlist.host}${playlist.path}')) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  /// Keeps the newest 16 tracks and removes stale partial files.
  Future<void> _trimCache({File? keep}) async {
    try {
      final files = <File>[];
      await for (final entity in _cacheDirectory.list()) {
        if (entity is! File) continue;
        final name = entity.path;
        if (name.endsWith('.part') && entity != keep) {
          final age = DateTime.now().difference(await entity.lastModified());
          if (age > const Duration(hours: 1)) {
            await entity.delete();
          }
          continue;
        }
        if (name.endsWith('.mp4')) files.add(entity);
      }
      if (files.length <= 16) return;
      files.sort(
        (a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()),
      );
      for (final file in files.take(files.length - 16)) {
        if (file.path == keep?.path) continue;
        await file.delete();
      }
    } catch (error) {
      _log?.call('hls bridge: cache trim: $error');
    }
  }

  /// Address after redirects, so relative segment links resolve correctly.
  static Uri _finalUri(Response<dynamic> response, Uri fallback) {
    var uri = fallback;
    for (final redirect in response.redirects) {
      uri = uri.resolveUri(redirect.location);
    }
    return uri;
  }
}
