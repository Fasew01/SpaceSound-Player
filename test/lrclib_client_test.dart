import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/lyrics/lrclib_client.dart';

final class _LrcAdapter implements HttpClientAdapter {
  _LrcAdapter(this.handler);

  final Object? Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(handler(options)),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

LrcLibClient _client(_LrcAdapter adapter) =>
    LrcLibClient(Dio()..httpClientAdapter = adapter);

Map<String, dynamic> _synced(
  String title,
  int duration,
  String line, {
  String artist = 'Artist',
}) => {
  'trackName': title,
  'artistName': artist,
  'duration': duration,
  'syncedLyrics': '[00:01.00]$line',
};

void main() {
  group('LrcLibClient matching', () {
    test('strips upload tags before the exact lookup', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/get')) {
          return _synced('Song', 200, 'Hello');
        }
        return <dynamic>[];
      });
      final client = _client(adapter);

      final lyrics = await client.fetchSmart(
        title: 'Song (Official Audio) [HD]',
        artist: 'Artist',
        duration: const Duration(seconds: 200),
      );

      expect(lyrics?.isSynced, isTrue);
      expect(lyrics?.lines.single.text, 'Hello');
      final getRequest = adapter.requests.firstWhere(
        (request) => request.path.endsWith('/get'),
      );
      expect(getRequest.queryParameters['track_name'], 'Song');
      expect(getRequest.queryParameters['duration'], '200');
    });

    test('strips plain and dashed video tags', () async {
      for (final title in const [
        'Song Lyrics',
        'Song [HD]',
        'Song - Official Audio',
        'Song (Official Video)',
      ]) {
        final adapter = _LrcAdapter((options) {
          if (options.path.endsWith('/get')) {
            return _synced('Song', 200, 'Hello');
          }
          return <dynamic>[];
        });
        final client = _client(adapter);
        await client.fetchSmart(
          title: title,
          artist: 'Artist',
          duration: const Duration(seconds: 200),
        );
        final getRequest = adapter.requests.firstWhere(
          (request) => request.path.endsWith('/get'),
        );
        expect(
          getRequest.queryParameters['track_name'],
          'Song',
          reason: 'title "$title" should be cleaned',
        );
      }
    });

    test(
      'rejects a remix with a different duration and picks the match',
      () async {
        final adapter = _LrcAdapter((options) {
          if (options.path.endsWith('/get')) {
            return _synced('Song', 170, 'Wrong');
          }
          return [_synced('Song', 171, 'Wrong'), _synced('Song', 202, 'Right')];
        });
        final client = _client(adapter);

        final lyrics = await client.fetchSmart(
          title: 'Song',
          artist: 'Artist',
          duration: const Duration(seconds: 200),
        );

        expect(lyrics?.isSynced, isTrue);
        expect(lyrics?.lines.single.text, 'Right');
      },
    );

    test('prefers synced lyrics over a closer plain result', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/get')) {
          return {
            'trackName': 'Song',
            'artistName': 'Artist',
            'duration': 200,
            'plainLyrics': 'plain exact',
          };
        }
        return [_synced('Song', 203, 'Synced')];
      });
      final client = _client(adapter);

      final lyrics = await client.fetchSmart(
        title: 'Song',
        artist: 'Artist',
        duration: const Duration(seconds: 200),
      );

      expect(lyrics?.isSynced, isTrue);
      expect(lyrics?.lines.single.text, 'Synced');
    });

    test('keeps plain lyrics when no synced match exists', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/get')) {
          return {
            'trackName': 'Song',
            'artistName': 'Artist',
            'duration': 200,
            'plainLyrics': 'plain text',
          };
        }
        return <dynamic>[];
      });
      final client = _client(adapter);

      final lyrics = await client.fetchSmart(
        title: 'Song',
        artist: 'Artist',
        duration: const Duration(seconds: 200),
      );

      expect(lyrics?.isSynced, isFalse);
      expect(lyrics?.plain, 'plain text');
    });
  });
}
