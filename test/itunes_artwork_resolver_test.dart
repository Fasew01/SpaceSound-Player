import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/sources/artwork/itunes_artwork_resolver.dart';

final class _ItunesAdapter implements HttpClientAdapter {
  _ItunesAdapter(this.handle);

  final Future<ResponseBody> Function(RequestOptions options) handle;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => handle(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object data, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

void main() {
  test(
    'lookup upgrades artworkUrl100 to 600x600bb and caches per track',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio()
        ..httpClientAdapter = _ItunesAdapter((options) async {
          requests.add(options);
          return _json({
            'results': [
              {
                'artworkUrl100': 'https://is1-ssl.mzstatic.com/image/thumb/Music/abc/100x100bb.jpg',
              },
            ],
          });
        });
      final resolver = ItunesArtworkResolver(dio: dio);

      final url = await resolver.lookup('Artist A', 'Song A');
      expect(
        url,
        'https://is1-ssl.mzstatic.com/image/thumb/Music/abc/600x600bb.jpg',
      );
      expect(requests, hasLength(1));
      final options = requests.single;
      expect(options.uri.host, 'itunes.apple.com');
      expect(options.uri.path, '/search');
      expect(options.uri.queryParameters['term'], 'Artist A Song A');
      expect(options.uri.queryParameters['media'], 'music');
      expect(options.uri.queryParameters['limit'], '1');
      expect(options.receiveTimeout, const Duration(seconds: 3));

      final again = await resolver.lookup('artist a', 'song a');
      expect(again, url);
      expect(requests, hasLength(1));
      expect(resolver.cached('Artist A', 'Song A').url, url);
    },
  );

  test('empty result is cached and does not repeat the request', () async {
    var calls = 0;
    final dio = Dio()
      ..httpClientAdapter = _ItunesAdapter((options) async {
        calls++;
        return _json({'results': <Object>[]});
      });
    final resolver = ItunesArtworkResolver(dio: dio);
    expect(await resolver.lookup('Nobody', 'Nothing'), isNull);
    expect(await resolver.lookup('Nobody', 'Nothing'), isNull);
    expect(calls, 1);
  });

  test(
    'hanging iTunes request is bounded by the 3 second style timeout',
    () async {
      final gate = Completer<void>();
      final dio = Dio()
        ..httpClientAdapter = _ItunesAdapter((options) async {
          await gate.future;
          return _json({'results': <Object>[]});
        });
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        await Future<void>.delayed(Duration.zero);
      });
      final resolver = ItunesArtworkResolver(
        dio: dio,
        timeout: const Duration(milliseconds: 40),
      );
      final stopwatch = Stopwatch()..start();
      final url = await resolver.lookup('Slow', 'Song');
      stopwatch.stop();
      expect(url, isNull);
      expect(stopwatch.elapsedMilliseconds, lessThan(1000));
    },
  );

  test('non-mzstatic URLs are rejected', () async {
    final dio = Dio()
      ..httpClientAdapter = _ItunesAdapter((options) async {
        return _json({
          'results': [
            {'artworkUrl100': 'https://example.com/100x100bb.jpg'},
          ],
        });
      });
    final resolver = ItunesArtworkResolver(dio: dio);
    expect(await resolver.lookup('Artist', 'Song'), isNull);
  });

  test('missing title never makes a request', () async {
    var calls = 0;
    final dio = Dio()
      ..httpClientAdapter = _ItunesAdapter((options) async {
        calls++;
        return _json({'results': <Object>[]});
      });
    final resolver = ItunesArtworkResolver(dio: dio);
    expect(await resolver.lookup('Artist', '   '), isNull);
    expect(calls, 0);
  });
}
