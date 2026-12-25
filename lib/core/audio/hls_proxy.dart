import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/hls_playlist.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/host_cooldown.dart';

/// Local bridge for HLS streams (spec 4.5).
///
/// Two ways to play a SoundCloud HLS track:
///
/// * [bridge] rewrites the playlist, so the player streams segments itself.
///   Android and iOS (`just_audio`) use this.
/// * [prepareProgressive] returns a local streaming address at once. The
///   bridge fetches the playlist and joins the init plus media segments into
///   one fragmented MP4 on the fly, so libmpv starts as soon as the first
///   bytes arrive instead of waiting for the whole track. The merged file is
///   cached for later plays and served with HTTP Range support.
final class HlsProxy {
  HlsProxy._(
    this._server,
    this._dio,
    this._log,
    this._cacheDirectory,
    this._cooldowns,
  );

  final HttpServer _server;
  final Dio _dio;
  final void Function(String message)? _log;
  final Directory _cacheDirectory;
  final HostCooldownRegistry _cooldowns;

  /// Progressive downloads in flight, keyed by stream cache key.
  final Map<String, _ProgressiveStream> _streams =
      <String, _ProgressiveStream>{};

  /// Binds a loopback server on a free port and prepares the stream cache.
  static Future<HlsProxy> start({
    required Dio dio,
    void Function(String message)? log,
    Directory? cacheDirectory,
    HostCooldownRegistry? cooldowns,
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
    final proxy = HlsProxy._(
      server,
      dio,
      log,
      cache,
      cooldowns ?? soundCloudHostCooldown,
    );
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

  /// Local progressive MP4 address for [playlist].
  ///
  /// Returns immediately. A cached merged file is served directly; otherwise
  /// the download starts in the background and new bytes are streamed to the
  /// player as they arrive. [cacheHit] tells whether a complete local file
  /// was already available.
  Future<({Uri uri, bool cacheHit})> prepareProgressive(Uri playlist) async {
    final key = _cacheKey(playlist);
    final target = File('${_cacheDirectory.path}/$key.mp4');
    final uri = progressiveUri(playlist);
    if (await _isReady(target)) {
      _log?.call('hls stream: cacheHit=true key=$key');
      return (uri: uri, cacheHit: true);
    }
    _ensureStream(key, playlist, target);
    _log?.call('hls stream: cacheHit=false key=$key');
    return (uri: uri, cacheHit: false);
  }

  /// Loopback streaming address for [playlist].
  Uri progressiveUri(Uri playlist) => baseUri
      .resolve('progressive.mp4')
      .replace(queryParameters: {'u': _encode(playlist)});

  /// Stops serving and cancels all in-flight progressive downloads.
  Future<void> close() async {
    final streams = _streams.values.toList(growable: false);
    _streams.clear();
    for (final stream in streams) {
      stream.cancel();
    }
    await _server.close(force: true);
    // Give cancelled streams a moment to close their file handles and delete
    // their .part files, then sweep any leftovers.
    await Future.wait(
      streams.map(
        (stream) =>
            stream.done.timeout(const Duration(seconds: 2), onTimeout: () {}),
      ),
    );
    await _cleanupParts();
  }

  Future<void> _cleanupParts() async {
    try {
      await for (final entity in _cacheDirectory.list()) {
        if (entity is File && entity.path.endsWith('.part')) {
          try {
            await entity.delete();
          } catch (_) {
            // A still-open handle is removed by the stream's catch block.
          }
        }
      }
    } catch (_) {
      // The cache directory may already be gone.
    }
  }

  static String _encode(Uri uri) => base64Url.encode(utf8.encode('$uri'));

  static Uri _decode(String value) =>
      Uri.parse(utf8.decode(base64Url.decode(value)));

  _ProgressiveStream _ensureStream(String key, Uri playlist, File target) {
    final existing = _streams[key];
    if (existing != null) return existing;
    final stream = _ProgressiveStream(
      key: key,
      playlist: playlist,
      target: target,
      dio: _dio,
      log: _log,
      trimCache: _trimCache,
      cooldowns: _cooldowns,
    );
    _streams[key] = stream;
    unawaited(
      stream.start().whenComplete(() {
        if (identical(_streams[key], stream)) _streams.remove(key);
      }),
    );
    return stream;
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path == '/progressive.mp4') {
        final target = request.uri.queryParameters['u'];
        if (target == null) {
          request.response.statusCode = HttpStatus.badRequest;
          await request.response.close();
          return;
        }
        await _serveProgressive(request, _decode(target));
        return;
      }
      final target = request.uri.queryParameters['u'];
      if (target == null) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
      final remote = _decode(target);
      if (path.endsWith('.m3u8')) {
        await _servePlaylist(request, remote);
      } else {
        await _serveSegment(request, remote);
      }
    } catch (error) {
      _log?.call('hls bridge: $error');
      try {
        request.response.statusCode = HttpStatus.badGateway;
      } catch (_) {
        // Headers were already committed to a streaming response.
      }
      try {
        await request.response.close();
      } catch (_) {
        // The client may have disconnected.
      }
    }
  }

  /// Serves a merged stream: live while downloading, Range-aware when cached.
  Future<void> _serveProgressive(HttpRequest request, Uri playlist) async {
    final key = _cacheKey(playlist);
    final target = File('${_cacheDirectory.path}/$key.mp4');
    final range = _parseRange(request.headers.value(HttpHeaders.rangeHeader));

    if (await _isReady(target)) {
      await _serveFileRange(request, target, range);
      return;
    }

    final stream = _ensureStream(key, playlist, target);

    // A non-zero range seek needs the complete file. Waiting here is fine:
    // the track is already playing from the initial live response.
    if (range != null && range.start > 0) {
      await stream.done;
      if (await _isReady(target)) {
        await _serveFileRange(request, target, range);
        return;
      }
      throw stream.error ?? StateError('HLS stream is unavailable');
    }

    // Wait for the first bytes before committing the status code, so an early
    // playlist failure returns a clean 502 instead of an empty 200.
    await stream.waitForAvailable(0);
    if (stream.dataLength == 0) {
      throw stream.error ?? StateError('HLS stream produced no audio');
    }

    request.response
      ..statusCode = HttpStatus.ok
      ..headers.set(HttpHeaders.contentTypeHeader, 'audio/mp4')
      ..headers.set(HttpHeaders.acceptRangesHeader, 'none')
      ..bufferOutput = false;

    var sent = 0;
    while (true) {
      final available = stream.dataLength;
      if (available > sent) {
        request.response.add(stream.slice(sent, available));
        await request.response.flush();
        sent = available;
      }
      if (stream.isComplete && sent >= stream.dataLength) break;
      if (stream.error != null) {
        if (sent == 0) throw stream.error!;
        // Headers are already sent: closing ends the truncated read cleanly.
        break;
      }
      await stream.waitForAvailable(sent);
    }
    await request.response.close();
  }

  Future<void> _serveFileRange(
    HttpRequest request,
    File file,
    _ByteRange? range,
  ) async {
    final length = await file.length();
    if (length <= 0) {
      request.response.statusCode = HttpStatus.badGateway;
      await request.response.close();
      return;
    }
    var start = 0;
    var end = length - 1;
    var partial = false;
    if (range != null) {
      if (range.start >= length ||
          (range.end != null && range.end! < range.start)) {
        request.response
          ..statusCode = HttpStatus.requestedRangeNotSatisfiable
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        await request.response.close();
        return;
      }
      start = range.start;
      end = range.end == null || range.end! >= length ? length - 1 : range.end!;
      partial = true;
    }
    final count = end - start + 1;
    request.response
      ..statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok
      ..headers.set(HttpHeaders.contentTypeHeader, 'audio/mp4')
      ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..headers.set(HttpHeaders.contentLengthHeader, count);
    if (partial) {
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$length',
      );
    }
    final raf = await file.open(mode: FileMode.read);
    try {
      await raf.setPosition(start);
      var remaining = count;
      const chunkSize = 64 * 1024;
      while (remaining > 0) {
        final bytes = await raf.read(
          remaining < chunkSize ? remaining : chunkSize,
        );
        if (bytes.isEmpty) break;
        request.response.add(bytes);
        remaining -= bytes.length;
      }
      await request.response.close();
    } finally {
      await raf.close();
    }
  }

  static _ByteRange? _parseRange(String? header) {
    if (header == null) return null;
    final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(header.trim());
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!);
    if (start == null) return null;
    final endRaw = match.group(2)!;
    final end = endRaw.isEmpty ? null : int.tryParse(endRaw);
    return _ByteRange(start, end);
  }

  /// SoundCloud segment requests are bounded so a stuck CDN connection falls
  /// over to the next source instead of freezing playback.
  static const Duration _segmentTimeout = Duration(seconds: 4);

  /// Headers that SoundCloud expects on playlist and segment requests.
  static const Map<String, String> _upstreamHeaders = {
    'User-Agent': NetworkLimits.browserUserAgent,
    'Referer': 'https://soundcloud.com/',
    'Accept': '*/*',
  };

  Future<void> _servePlaylist(HttpRequest request, Uri remote) async {
    final body = await _fetchPlaylist(_dio, remote, cooldowns: _cooldowns);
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
    if (_cooldowns.isCoolingUri(remote)) {
      throw StateError('HLS host ${remote.host} is in cooldown');
    }
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final Response<ResponseBody> response;
    try {
      response = await _dio
          .get<ResponseBody>(
            remote.toString(),
            options: Options(
              responseType: ResponseType.stream,
              validateStatus: (status) => status != null,
              connectTimeout: _segmentTimeout,
              receiveTimeout: _segmentTimeout,
              sendTimeout: _segmentTimeout,
              headers: {..._upstreamHeaders, HttpHeaders.rangeHeader: ?range},
            ),
          )
          .timeout(_segmentTimeout);
    } catch (error) {
      _markTimeout(error, remote, _cooldowns, _log);
      rethrow;
    }
    final status = response.statusCode ?? 200;
    if (status >= 400) {
      try {
        await response.data?.stream.drain<void>();
      } catch (_) {
        // Closing the failed upstream body is best effort.
      }
      request.response.statusCode = HttpStatus.badGateway;
      await request.response.close();
      return;
    }
    request.response.statusCode = status;
    for (final header in const [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentLengthHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
    ]) {
      final value = response.headers.value(header);
      if (value != null) request.response.headers.set(header, value);
    }
    // Forward every chunk as soon as it arrives: waiting for the whole segment
    // (or for the upstream stream to close) makes the player stall until its
    // own timeout. `bufferOutput = false` flushes each chunk immediately.
    request.response.bufferOutput = false;
    await request.response.flush();
    final upstream = response.data?.stream;
    if (upstream != null) {
      try {
        await for (final chunk in upstream) {
          request.response.add(chunk);
          await request.response.flush();
        }
      } catch (error) {
        _markTimeout(error, remote, _cooldowns, _log);
        rethrow;
      }
    }
    await request.response.close();
  }

  static Future<({String text, Uri base})> _fetchPlaylist(
    Dio dio,
    Uri remote, {
    CancelToken? cancelToken,
    HostCooldownRegistry? cooldowns,
  }) async {
    if (cooldowns != null && cooldowns.isCoolingUri(remote)) {
      throw StateError('HLS host ${remote.host} is in cooldown');
    }
    try {
      final body = await dio
          .get<String>(
            remote.toString(),
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.plain,
              receiveTimeout: const Duration(seconds: 4),
              sendTimeout: const Duration(seconds: 4),
              headers: {
                ..._upstreamHeaders,
                'Accept':
                    'application/vnd.apple.mpegurl,application/x-mpegURL,*/*',
              },
            ),
          )
          .timeout(const Duration(seconds: 4));
      return (text: body.data ?? '', base: _finalUri(body, remote));
    } catch (error) {
      _markTimeout(error, remote, cooldowns, null);
      rethrow;
    }
  }

  /// Puts [uri]'s host in cooldown after a receive timeout.
  static void _markTimeout(
    Object error,
    Uri uri,
    HostCooldownRegistry? cooldowns,
    void Function(String message)? log,
  ) {
    if (cooldowns == null) return;
    final isTimeout =
        error is TimeoutException ||
        (error is DioException &&
            (error.type == DioExceptionType.receiveTimeout ||
                error.type == DioExceptionType.transformTimeout));
    if (!isTimeout) return;
    cooldowns.markUri(uri);
    log?.call(
      'hls bridge: ${uri.host} receiveTimeout, cooling '
      '${HostCooldownRegistry.defaultCooldown.inMinutes} min',
    );
  }

  /// Fetches one segment, with one retry for a flaky connection.
  static Future<List<int>> _fetchBytes(
    Dio dio,
    Uri uri, {
    CancelToken? cancelToken,
    HostCooldownRegistry? cooldowns,
  }) async {
    if (cooldowns != null && cooldowns.isCoolingUri(uri)) {
      throw StateError('HLS host ${uri.host} is in cooldown');
    }
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (cancelToken?.isCancelled ?? false) {
        throw StateError('HLS stream cancelled');
      }
      try {
        final response = await dio
            .get<List<int>>(
              uri.toString(),
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.bytes,
                receiveTimeout: const Duration(seconds: 4),
                sendTimeout: const Duration(seconds: 4),
                headers: _upstreamHeaders,
              ),
            )
            .timeout(const Duration(seconds: 5));
        final bytes = response.data;
        if (response.statusCode == 200 && bytes != null && bytes.isNotEmpty) {
          return bytes;
        }
        lastError = StateError('segment HTTP ${response.statusCode}');
      } catch (error) {
        lastError = error;
        _markTimeout(error, uri, cooldowns, null);
        if (cooldowns != null && cooldowns.isCoolingUri(uri)) rethrow;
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

/// One fragmented MP4 stream being downloaded and served progressively.
final class _ProgressiveStream {
  _ProgressiveStream({
    required this.key,
    required this.playlist,
    required this.target,
    required this.dio,
    required this.log,
    required this.trimCache,
    required this.cooldowns,
  }) : part = File('${target.path}.part');

  final String key;
  final Uri playlist;
  final File target;
  final File part;
  final Dio dio;
  final void Function(String message)? log;
  final Future<void> Function({File? keep}) trimCache;
  final HostCooldownRegistry cooldowns;

  final List<int> _data = <int>[];
  final List<Completer<void>> _waiters = <Completer<void>>[];
  final Completer<void> _done = Completer<void>();
  final CancelToken _cancelToken = CancelToken();
  bool _complete = false;
  bool _cancelled = false;
  Object? _error;

  bool get isComplete => _complete;

  Object? get error => _error;

  int get dataLength => _data.length;

  /// Completes when the download finishes (successfully or with an error).
  Future<void> get done => _done.future;

  /// Aborts the download and wakes every waiting HTTP response.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _error ??= StateError('HLS stream cancelled');
    _complete = true;
    _cancelToken.cancel('HLS proxy closed');
    _notify();
    _finish();
  }

  List<int> slice(int start, int end) =>
      List<int>.unmodifiable(_data.sublist(start, end));

  /// Waits until more than [offset] bytes are available, the stream ends or
  /// fails. Returns when there is progress.
  Future<void> waitForAvailable(int offset) async {
    while (true) {
      if (offset < _data.length) return;
      if (_error != null) {
        Error.throwWithStackTrace(_error!, StackTrace.current);
      }
      if (_complete) return;
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
  }

  void _notify() {
    if (_waiters.isEmpty) return;
    final waiters = List<Completer<void>>.of(_waiters);
    _waiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }

  void _finish() {
    if (!_done.isCompleted) _done.complete();
  }

  Future<void> start() async {
    final stopwatch = Stopwatch()..start();
    RandomAccessFile? raf;
    try {
      final body = await HlsProxy._fetchPlaylist(
        dio,
        playlist,
        cancelToken: _cancelToken,
        cooldowns: cooldowns,
      );
      if (_cancelled) throw StateError('HLS stream cancelled');
      if (body.text.trim().isEmpty) {
        throw StateError('SoundCloud returned an empty HLS playlist');
      }
      if (playlistIsEncrypted(body.text)) {
        throw StateError('Encrypted HLS stream is not supported');
      }
      final segments = playlistSegments(body.text, base: body.base);
      if (segments.isEmpty) {
        throw StateError('SoundCloud HLS playlist has no segments');
      }
      final init = playlistInitSegment(body.text, base: body.base);
      final playlistMs = stopwatch.elapsedMilliseconds;
      raf = await part.open(mode: FileMode.write);

      Future<void> append(List<int> bytes) async {
        if (_cancelled) throw StateError('HLS stream cancelled');
        if (bytes.isEmpty) return;
        _data.addAll(bytes);
        _notify();
        await raf!.writeFrom(bytes);
      }

      if (init != null) {
        await append(
          await HlsProxy._fetchBytes(
            dio,
            init,
            cancelToken: _cancelToken,
            cooldowns: cooldowns,
          ),
        );
      }
      final pending = <int, Future<List<int>>>{};
      var submitted = 0;
      var written = 0;
      const window = 12;
      while (written < segments.length) {
        if (_cancelled) throw StateError('HLS stream cancelled');
        while (submitted < segments.length && pending.length < window) {
          final future = HlsProxy._fetchBytes(
            dio,
            segments[submitted],
            cancelToken: _cancelToken,
            cooldowns: cooldowns,
          );
          pending[submitted] = future;
          // Observe errors immediately so a later failed segment is never an
          // unhandled async error while earlier segments are awaited.
          unawaited(future.then<void>((_) {}, onError: (Object _) {}));
          submitted++;
        }
        final bytes = await pending.remove(written)!;
        await append(bytes);
        written++;
      }
      if (_cancelled) throw StateError('HLS stream cancelled');
      await raf.flush();
      await raf.close();
      raf = null;
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      _complete = true;
      _notify();
      _finish();
      log?.call(
        'hls stream: playlist ready in $playlistMs ms '
        '(${segments.length} segments), merged (${_data.length} bytes) in '
        '${stopwatch.elapsedMilliseconds} ms total',
      );
      await trimCache(keep: target);
    } catch (error) {
      _error ??= error;
      _complete = true;
      _notify();
      _finish();
      try {
        await raf?.close();
      } catch (_) {
        // The file may already be closed.
      }
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {
        // A locked file is removed on the next start.
      }
      if (_cancelled) _data.clear();
      log?.call('hls stream: failed for $key: $error');
    }
  }
}

final class _ByteRange {
  const _ByteRange(this.start, this.end);

  final int start;
  final int? end;
}
