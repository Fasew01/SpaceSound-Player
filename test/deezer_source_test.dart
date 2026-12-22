import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/sources/deezer/deezer_source.dart';

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<Uri> requested = <Uri>[];
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requested.add(options.uri);
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Map<String, Object?> _track(String id, String title, {String artist = 'A'}) => {
  'id': id,
  'title': title,
  'duration': 200,
  'rank': 500000,
  'artist': {'name': artist},
};

void main() {
  test('Deezer artist graph uses top, radio and related endpoints', () async {
    final adapter = _Adapter((options) {
      final path = options.uri.path;
      if (path == '/search/artist') {
        return _json({
          'data': [
            {'id': 27, 'name': 'Daft Punk'},
          ],
        });
      }
      if (path == '/artist/27/top') {
        return _json({
          'data': [_track('1', 'One More Time', artist: 'Daft Punk')],
        });
      }
      if (path == '/radio/27/tracks') {
        return _json({
          'data': [_track('2', 'Radio Track', artist: 'Daft Punk')],
        });
      }
      if (path == '/artist/27/radio') {
        return _json({
          'data': [_track('3', 'Artist Radio', artist: 'Daft Punk')],
        });
      }
      if (path == '/artist/27/related') {
        return _json({
          'data': [
            {'id': 55, 'name': 'Related Artist'},
          ],
        });
      }
      if (path == '/artist/55/top') {
        return _json({
          'data': [_track('4', 'Related Hit', artist: 'Related Artist')],
        });
      }
      return _json({'data': []});
    });
    final source = DeezerSource(dio: Dio()..httpClientAdapter = adapter);

    final tracks = await source.recommendForArtist('Daft Punk');

    expect(tracks.map((track) => track.id), containsAll(['1', '2', '3', '4']));
    final paths = adapter.requested.map((uri) => uri.path).toList();
    expect(paths, contains('/artist/27/top'));
    expect(paths, contains('/radio/27/tracks'));
    expect(paths, contains('/artist/27/radio'));
    expect(paths, contains('/artist/27/related'));
    expect(paths, contains('/artist/55/top'));
  });

  test('Deezer genre graph uses genre radio and genre artists', () async {
    final adapter = _Adapter((options) {
      final path = options.uri.path;
      if (path == '/genre') {
        return _json({
          'data': [
            {'id': 132, 'name': 'Pop'},
            {'id': 116, 'name': 'Rap / Hip Hop'},
          ],
        });
      }
      if (path == '/radio/132/tracks') {
        return _json({
          'data': [_track('10', 'Genre Radio Hit', artist: 'Pop Star')],
        });
      }
      if (path == '/genre/132/artists') {
        return _json({
          'data': [
            {'id': 77, 'name': 'Genre Artist'},
          ],
        });
      }
      if (path == '/artist/77/top') {
        return _json({
          'data': [_track('11', 'Artist Hit', artist: 'Genre Artist')],
        });
      }
      return _json({'data': []});
    });
    final source = DeezerSource(dio: Dio()..httpClientAdapter = adapter);

    final tracks = await source.recommendForGenre('pop');

    expect(tracks.map((track) => track.id), containsAll(['10', '11']));
    final paths = adapter.requested.map((uri) => uri.path).toList();
    expect(paths, contains('/genre'));
    expect(paths, contains('/radio/132/tracks'));
    expect(paths, contains('/genre/132/artists'));
    expect(paths, contains('/artist/77/top'));
  });

  test('Deezer requests allow a 3.5 s TLS handshake on mobile/VPN', () async {
    final adapter = _Adapter(
      (options) => _json({
        'data': [_track('1', 'One More Time', artist: 'Daft Punk')],
      }),
    );
    final source = DeezerSource(dio: Dio()..httpClientAdapter = adapter);
    await source.searchTracks('Daft Punk');
    expect(
      adapter.requests.first.connectTimeout,
      const Duration(milliseconds: 3500),
    );
    expect(
      adapter.requests.first.receiveTimeout,
      const Duration(milliseconds: 3500),
    );
  });
}
