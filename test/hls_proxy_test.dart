import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';

const _playlist = '''
#EXTM3U
#EXT-X-VERSION:7
#EXT-X-TARGETDURATION:10
#EXT-X-MAP:URI="init.mp4"
#EXTINF:10.0,
seg1.m4s
#EXTINF:10.0,
seg2.m4s
#EXT-X-ENDLIST
''';

final class _HlsAdapter implements HttpClientAdapter {
  _HlsAdapter(
    this.segments, {
    this.gates = const {},
    this.playlist = _playlist,
  });

  final Map<String, List<int>> segments;
  final Map<String, Completer<void>> gates;
  final String playlist;
  final List<String> requested = <String>[];
  final List<String> rangeHeaders = <String>[];
  final List<RequestOptions> receivedOptions = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requested.add(options.uri.toString());
    receivedOptions.add(options);
    final path = options.uri.path;
    if (path.endsWith('.m3u8')) {
      return ResponseBody.fromString(
        playlist,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/vnd.apple.mpegurl'],
        },
      );
    }
    final name = options.uri.pathSegments.isEmpty
        ? ''
        : options.uri.pathSegments.last;
    final gate = gates[name];
    if (gate != null) await gate.future;
    final bytes = segments[name];
    if (bytes == null) return ResponseBody.fromString('missing', 404);
    return ResponseBody.fromBytes(
      bytes,
      200,
      headers: {
        Headers.contentTypeHeader: ['audio/mp4'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final class _StreamingAdapter implements HttpClientAdapter {
  _StreamingAdapter(this.body);

  final Stream<Uint8List> body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path.endsWith('.m3u8')) {
      return ResponseBody.fromString(
        _playlist,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/vnd.apple.mpegurl'],
        },
      );
    }
    return ResponseBody(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['audio/mp4'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<List<int>> _collect(HttpClientResponse response) async {
  final out = <int>[];
  await for (final chunk in response) {
    out.addAll(chunk);
  }
  return out;
}

void main() {
  test(
    'progressive stream starts before the last segment and caches the file',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'spacesound_hls_proxy_test',
      );
      final secondSegment = Completer<void>();
      final adapter = _HlsAdapter(
        {
          'init.mp4': [1, 2],
          'seg1.m4s': [3, 4],
          'seg2.m4s': [5, 6],
        },
        gates: {'seg2.m4s': secondSegment},
      );
      final proxy = await HlsProxy.start(
        dio: Dio()..httpClientAdapter = adapter,
        cacheDirectory: directory,
      );
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await proxy.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      });

      final playlist = Uri.parse(
        'https://cdn.example/tracks/master.m3u8?token=secret',
      );
      final prepared = await proxy.prepareProgressive(playlist);
      expect(prepared.cacheHit, isFalse);

      final request = await client.getUrl(prepared.uri);
      final response = await request.close().timeout(
        const Duration(seconds: 3),
      );
      expect(response.statusCode, HttpStatus.ok);

      final iterator = StreamIterator<List<int>>(response);
      final received = <int>[];
      expect(
        await iterator.moveNext().timeout(const Duration(seconds: 3)),
        isTrue,
      );
      received.addAll(iterator.current);
      // The initial bytes are served while the last segment is still blocked.
      expect(secondSegment.isCompleted, isFalse);
      expect(received, isNotEmpty);
      expect(received, isNot(contains(5)));

      secondSegment.complete();
      while (await iterator.moveNext().timeout(const Duration(seconds: 3))) {
        received.addAll(iterator.current);
      }
      expect(received, [1, 2, 3, 4, 5, 6]);
      await iterator.cancel();

      final cached = await directory
          .list()
          .where((entity) => entity is File && entity.path.endsWith('.mp4'))
          .toList();
      expect(cached, hasLength(1));
      expect(cached.single.path, isNot(contains('secret')));

      final again = await proxy.prepareProgressive(playlist);
      expect(again.cacheHit, isTrue);

      final rangeRequest = await client.getUrl(again.uri);
      rangeRequest.headers.set(HttpHeaders.rangeHeader, 'bytes=1-3');
      final rangeResponse = await rangeRequest.close();
      expect(rangeResponse.statusCode, HttpStatus.partialContent);
      expect(
        rangeResponse.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 1-3/6',
      );
      expect(await _collect(rangeResponse), [2, 3, 4]);
    },
  );

  test(
    'bridge serves HLS playlist content-type and proxies Range segments',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'spacesound_hls_bridge_test',
      );
      final adapter = _HlsAdapter({
        'init.mp4': [0, 1],
        'seg1.m4s': [1, 2, 3, 4],
        'seg2.m4s': [5, 6],
      });
      final proxy = await HlsProxy.start(
        dio: Dio()..httpClientAdapter = adapter,
        cacheDirectory: directory,
      );
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await proxy.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      });

      final bridge = proxy.bridge(
        Uri.parse('https://sndcdn.com/tracks/master.m3u8'),
      );
      expect(bridge.host, '127.0.0.1');
      expect(bridge.scheme, 'http');

      final playlistRequest = await client.getUrl(bridge);
      final playlistResponse = await playlistRequest.close();
      expect(playlistResponse.statusCode, HttpStatus.ok);
      expect(
        playlistResponse.headers.value(HttpHeaders.contentTypeHeader),
        'application/vnd.apple.mpegurl',
      );
      final rewritten = await playlistResponse.transform(utf8.decoder).join();
      final segmentLine = rewritten
          .split('\n')
          .map((line) => line.trim())
          .firstWhere(
            (line) => !line.startsWith('#') && line.contains('/segment?u='),
          );
      final segmentUri = Uri.parse(segmentLine);
      expect(segmentUri.host, '127.0.0.1');

      final segmentRequest = await client.getUrl(segmentUri);
      segmentRequest.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      final segmentResponse = await segmentRequest.close();
      expect(segmentResponse.statusCode, HttpStatus.ok);
      expect(await _collect(segmentResponse), [1, 2, 3, 4]);

      final segmentOptions = adapter.receivedOptions.last;
      expect(segmentOptions.uri.toString(), contains('seg1.m4s'));
      expect(segmentOptions.headers[HttpHeaders.rangeHeader], 'bytes=0-1');
      expect(segmentOptions.receiveTimeout, const Duration(seconds: 4));
      expect(segmentOptions.connectTimeout, const Duration(seconds: 4));
      expect(segmentOptions.sendTimeout, const Duration(seconds: 4));
    },
  );

  test(
    'bridge streams segment chunks before the upstream body closes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'spacesound_hls_bridge_stream_test',
      );
      final chunks = StreamController<Uint8List>();
      final proxy = await HlsProxy.start(
        dio: Dio()..httpClientAdapter = _StreamingAdapter(chunks.stream),
        cacheDirectory: directory,
      );
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await proxy.close();
        if (!chunks.isClosed) await chunks.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      });

      final bridge = proxy.bridge(
        Uri.parse('https://cdn.example/tracks/master.m3u8'),
      );
      final playlistRequest = await client.getUrl(bridge);
      final playlistResponse = await playlistRequest.close();
      final rewritten = await playlistResponse.transform(utf8.decoder).join();
      final segmentLine = rewritten
          .split('\n')
          .map((line) => line.trim())
          .firstWhere(
            (line) => !line.startsWith('#') && line.contains('/segment?u='),
          );
      final segmentRequest = await client.getUrl(Uri.parse(segmentLine));
      final responseFuture = segmentRequest.close();
      chunks.add(Uint8List.fromList([1, 2]));
      final segmentResponse = await responseFuture.timeout(
        const Duration(seconds: 2),
      );
      expect(segmentResponse.statusCode, HttpStatus.ok);

      final iterator = StreamIterator<List<int>>(segmentResponse);
      expect(
        await iterator.moveNext().timeout(const Duration(seconds: 2)),
        isTrue,
      );
      expect(iterator.current, [1, 2]);
      // The upstream stream is still open: the first chunk was delivered.
      expect(chunks.isClosed, isFalse);

      chunks.add(Uint8List.fromList([3, 4]));
      expect(
        await iterator.moveNext().timeout(const Duration(seconds: 2)),
        isTrue,
      );
      expect(iterator.current, [3, 4]);
      await chunks.close();
      while (await iterator.moveNext().timeout(const Duration(seconds: 2))) {}
      await iterator.cancel();
    },
  );

  test('playlist failure returns a clean 502 before streaming', () async {
    final directory = await Directory.systemTemp.createTemp(
      'spacesound_hls_proxy_fail',
    );
    final proxy = await HlsProxy.start(
      dio: Dio()
        ..httpClientAdapter = _HlsAdapter(
          const {},
          playlist: '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\n',
        ),
      cacheDirectory: directory,
    );
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await proxy.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    });

    final prepared = await proxy.prepareProgressive(
      Uri.parse('https://cdn.example/tracks/bad.m3u8'),
    );
    final request = await client.getUrl(prepared.uri);
    final response = await request.close().timeout(const Duration(seconds: 3));
    expect(response.statusCode, HttpStatus.badGateway);
    await response.drain<void>();
  });
}
