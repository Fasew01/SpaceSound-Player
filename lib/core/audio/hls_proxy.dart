import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/hls_playlist.dart';

/// Local bridge for HLS streams (spec 4.5).
///
/// The player only talks to `127.0.0.1`. The bridge fetches the playlist and
/// the segments through [dio], so proxy and headers live in Dart.
final class HlsProxy {
  HlsProxy._(this._server, this._dio, this._log);

  final HttpServer _server;
  final Dio _dio;
  final void Function(String message)? _log;

  /// Binds a loopback server on a free port.
  static Future<HlsProxy> start({
    required Dio dio,
    void Function(String message)? log,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = HlsProxy._(server, dio, log);
    server.listen(proxy._handle);
    log?.call('hls bridge on 127.0.0.1:${server.port}');
    return proxy;
  }

  /// Loopback address of the bridge.
  Uri get baseUri => Uri.parse('http://127.0.0.1:${_server.port}/');

  /// Address to give the player for the remote [playlist].
  Uri bridge(Uri playlist) => baseUri
      .resolve('master.m3u8')
      .replace(queryParameters: {'u': _encode(playlist)});

  /// Stops serving.
  Future<void> close() => _server.close(force: true);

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

  Future<void> _servePlaylist(HttpRequest request, Uri remote) async {
    final body = await _dio.get<String>(
      remote.toString(),
      options: Options(responseType: ResponseType.plain),
    );
    final rewritten = rewritePlaylist(
      playlist: body.data ?? '',
      base: remote,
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
        headers: {
          HttpHeaders.rangeHeader: ?range,
          'User-Agent': 'SpaceSound/0.0.1',
        },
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
}
