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
  test(
    'Deezer artist graph walks top and related hops without radio',
    () async {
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
        if (path == '/artist/27/related') {
          return _json({
            'data': [
              {'id': 55, 'name': 'Related Artist'},
              {'id': 56, 'name': 'Second Related'},
            ],
          });
        }
        if (path == '/artist/55/top') {
          return _json({
            'data': [_track('4', 'Related Hit', artist: 'Related Artist')],
          });
        }
        if (path == '/artist/56/top') {
          return _json({
            'data': [_track('5', 'Second Hit', artist: 'Second Related')],
          });
        }
        if (path == '/artist/55/related') {
          return _json({
            'data': [
              {'id': 77, 'name': 'Further Related'},
            ],
          });
        }
        if (path == '/artist/56/related') {
          return _json({
            'data': [
              {'id': 78, 'name': 'Another Further'},
            ],
          });
        }
        if (path == '/artist/77/top') {
          return _json({
            'data': [_track('6', 'Third Hop Hit', artist: 'Further Related')],
          });
        }
        if (path == '/artist/78/top') {
          return _json({
            'data': [
              _track('7', 'Another Third Hop', artist: 'Another Further'),
            ],
          });
        }
        return _json({'data': []});
      });
      final source = DeezerSource(dio: Dio()..httpClientAdapter = adapter);

      final tracks = await source.recommendForArtist('Daft Punk');

      final ids = tracks.map((track) => track.id).toList();
      expect(ids.first, '1');
      expect(ids, containsAll(['4', '5']));
      expect(ids, containsAll(['6', '7']));
      final paths = adapter.requested.map((uri) => uri.path).toList();
      expect(paths, contains('/artist/27/top'));
      expect(paths, contains('/artist/27/related'));
      expect(paths, contains('/artist/55/top'));
      expect(paths, contains('/artist/55/related'));
      expect(paths, contains('/artist/77/top'));
      // Strict graph only: no radio, genre or broad text search endpoints.
      expect(
        paths.where(
          (path) =>
              path.contains('/radio') ||
              path.contains('/genre') ||
              path == '/search',
        ),
        isEmpty,
      );
    },
  );

  test('Deezer second hop still works without hardcoded seeds', () async {
    final adapter = _Adapter((options) {
      final path = options.uri.path;
      if (path == '/search/artist') {
        return _json({
          'data': [
            {'id': 900, 'name': 'Some Local Artist'},
          ],
        });
      }
      if (path == '/artist/900/top') {
        return _json({
          'data': [_track('9001', 'Seed Top', artist: 'Some Local Artist')],
        });
      }
      if (path == '/artist/900/related') {
        return _json({
          'data': [
            {'id': 901, 'name': 'Similar One'},
          ],
        });
      }
      if (path == '/artist/901/top') {
        return _json({
          'data': [_track('9011', 'Similar Top', artist: 'Similar One')],
        });
      }
      if (path == '/artist/901/related') {
        return _json({
          'data': [
            {'id': 902, 'name': 'Similar Two'},
          ],
        });
      }
      if (path == '/artist/902/top') {
        return _json({
          'data': [_track('9021', 'Nested Top', artist: 'Similar Two')],
        });
      }
      return _json({'data': []});
    });
    final source = DeezerSource(dio: Dio()..httpClientAdapter = adapter);

    final tracks = await source.recommendForArtist('Some Local Artist');

    expect(
      tracks.map((track) => track.id),
      containsAll(['9001', '9011', '9021']),
    );
  });

  test('fetchArtistTopTracks loads /artist/{id}/top?limit=3', () async {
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
          'data': [
            _track('1', 'One More Time', artist: 'Daft Punk'),
            _track('2', 'Aerodynamic', artist: 'Daft Punk'),
            _track('3', 'Digital Love', artist: 'Daft Punk'),
          ],
        });
      }
      return _json({'data': []});
    });
    final source = DeezerSource(dio: Dio()..httpClientAdapter = adapter);

    final tracks = await source.fetchArtistTopTracks('Daft Punk', limit: 3);

    expect(tracks.map((track) => track.id), ['1', '2', '3']);
    final topRequest = adapter.requests.firstWhere(
      (request) => request.uri.path == '/artist/27/top',
    );
    expect(topRequest.uri.queryParameters['limit'], '3');
    final paths = adapter.requested.map((uri) => uri.path).toList();
    expect(paths, isNot(contains('/artist/27/related')));
    expect(paths, isNot(contains('/radio/27/tracks')));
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
