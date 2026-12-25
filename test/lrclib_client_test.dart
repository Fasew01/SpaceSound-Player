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
  String? albumName,
}) => {
  'trackName': title,
  'artistName': artist,
  'duration': duration,
  'syncedLyrics': '[00:01.00]$line',
  'albumName': ?albumName,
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

    test('strips plain, feature, explicit and remix tags', () async {
      for (final title in const [
        'Song Lyrics',
        'Song [HD]',
        'Song - Official Audio',
        'Song (Official Video)',
        'Song (Audio)',
        'Song (feat. Guest)',
        'Song feat. Guest',
        'Song [Explicit]',
        'Song (Remix)',
        'Song - Remix',
        'Song Remix',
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

    test('requires a strict normalized artist match', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/get')) {
          return _synced('Song', 200, 'Wrong artist', artist: 'Another Band');
        }
        if (options.path.endsWith('/search')) {
          return [
            _synced('Song', 200, 'Wrong artist', artist: 'Another Band'),
            _synced('Song', 200, 'Right artist', artist: 'ARTIST'),
          ];
        }
        return <dynamic>[];
      });
      final client = _client(adapter);

      final lyrics = await client.fetchSmart(
        title: 'Song',
        artist: 'Artist',
        duration: const Duration(seconds: 200),
      );

      expect(lyrics?.isSynced, isTrue);
      expect(lyrics?.lines.single.text, 'Right artist');
    });

    test('rejects a same-named song by another artist', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/get')) {
          return _synced('Song', 200, 'Wrong', artist: 'Another Band');
        }
        if (options.path.endsWith('/search')) {
          return [_synced('Song', 200, 'Wrong', artist: 'Another Band')];
        }
        return <dynamic>[];
      });
      final client = _client(adapter);

      final lyrics = await client.fetch(
        title: 'Song',
        artist: 'Artist',
        duration: const Duration(seconds: 200),
      );

      expect(lyrics, isNull);
    });

    test('allows 15s synced drift and rejects 16s drift', () async {
      for (final (duration, accepted) in const [(215, true), (216, false)]) {
        final adapter = _LrcAdapter((options) {
          if (options.path.endsWith('/get')) {
            return _synced('Song', duration, 'Synced');
          }
          return <dynamic>[];
        });
        final client = _client(adapter);
        final lyrics = await client.fetch(
          title: 'Song',
          artist: 'Artist',
          duration: const Duration(seconds: 200),
        );
        expect(
          lyrics?.isSynced ?? false,
          accepted,
          reason: 'duration $duration vs track 200',
        );
      }
    });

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

    test('album match beats a duplicate albumName record', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/search')) {
          return [
            _synced('ONE CALL', 123, 'Junk', albumName: 'ONE CALL'),
            _synced('ONE CALL', 123, 'Real', albumName: 'AUTUMN BLUES'),
          ];
        }
        return <dynamic>[];
      });
      final client = _client(adapter);

      final lyrics = await client.fetch(
        title: 'ONE CALL',
        artist: 'Artist',
        album: 'AUTUMN BLUES',
        duration: const Duration(seconds: 123),
      );

      expect(lyrics?.lines.single.text, 'Real');
    });

    test('junk album loses to a real album of the same length', () async {
      for (final junk in const [
        'ONE CALL',
        'unnamed',
        '2:03',
        'track.kz',
        'lmusic.ru',
        '',
      ]) {
        final adapter = _LrcAdapter((options) {
          if (options.path.endsWith('/search')) {
            return [
              _synced('ONE CALL', 123, 'Junk', albumName: junk),
              _synced('ONE CALL', 123, 'Real', albumName: 'AUTUMN BLUES'),
            ];
          }
          return <dynamic>[];
        });
        final client = _client(adapter);

        final lyrics = await client.fetch(
          title: 'ONE CALL',
          artist: 'Artist',
          duration: const Duration(seconds: 123),
        );

        expect(
          lyrics?.lines.single.text,
          'Real',
          reason: 'album "$junk" must not beat a real album',
        );
      }
    });

    test('keeps the standard order when every album is junk', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/search')) {
          return [
            _synced('ONE CALL', 123, 'First', albumName: 'ONE CALL'),
            _synced('ONE CALL', 123, 'Second', albumName: 'unnamed'),
          ];
        }
        return <dynamic>[];
      });
      final client = _client(adapter);

      final lyrics = await client.fetch(
        title: 'ONE CALL',
        artist: 'Artist',
        duration: const Duration(seconds: 123),
      );

      expect(lyrics?.lines.single.text, 'First');
    });

    test('returns every usable variant, best first', () async {
      final adapter = _LrcAdapter((options) {
        if (options.path.endsWith('/search')) {
          return [
            _synced('ONE CALL', 123, 'Junk', albumName: 'ONE CALL'),
            _synced('ONE CALL', 123, 'Real', albumName: 'AUTUMN BLUES'),
          ];
        }
        return <dynamic>[];
      });
      final client = _client(adapter);

      final variants = await client.fetchVariants(
        title: 'ONE CALL',
        artist: 'Artist',
        album: 'AUTUMN BLUES',
        duration: const Duration(seconds: 123),
      );

      expect(variants, hasLength(2));
      expect(variants.first.lines.single.text, 'Real');
      expect(variants.last.lines.single.text, 'Junk');
    });

    test('One Call: both records are variants, real album first', () async {
      // The track title is also the name of a junk album, so the client has
      // no album hint and must rely on the junk-album demotion.
      for (final album in const <String?>[null, 'ONE CALL']) {
        final adapter = _LrcAdapter((options) {
          if (options.path.endsWith('/search')) {
            return [
              _synced(
                'One Call',
                123,
                'Junk',
                artist: 'Pepel Nahudi',
                albumName: 'ONE CALL',
              ),
              _synced(
                'One Call',
                123,
                'Real',
                artist: 'Pepel Nahudi',
                albumName: 'AUTUMN BLUES',
              ),
            ];
          }
          return <dynamic>[];
        });
        final client = _client(adapter);

        final variants = await client.fetchVariants(
          title: 'One Call',
          artist: 'Pepel Nahudi',
          album: album,
          duration: const Duration(seconds: 123),
        );

        expect(variants, hasLength(2), reason: 'album "$album"');
        expect(variants.first.lines.single.text, 'Real');
        expect(variants.last.lines.single.text, 'Junk');
      }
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
