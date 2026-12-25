import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/sources/ru_mp3/rus_mp3_source.dart';

final class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _html(String body) => ResponseBody.fromString(
  body,
  200,
  headers: {
    Headers.contentTypeHeader: ['text/html; charset=utf-8'],
  },
);

void main() {
  group('RusMp3Parser', () {
    test('parses valid search markup with artist, title, duration and URL', () {
      const html = '''
<html><body>
<a class="track" href="/track/123-kino-gruppa-krovi"
   data-mp3="https://hitmotop.com/get/123.mp3?token=abc"
   title="Кино - Группа крови">Кино - Группа крови 4:45</a>
<a class="track" data-mp3="/dl/456.mp3" data-artist="ДДТ" data-song="Что такое осень"
   data-duration="5:08">Что такое осень</a>
</body></html>
''';
      final tracks = RusMp3Parser.parse(html, 'https://hitmotop.com');
      expect(tracks, hasLength(2));
      expect(tracks.first.artist, 'Кино');
      expect(tracks.first.title, 'Группа крови');
      expect(tracks.first.duration, const Duration(minutes: 4, seconds: 45));
      expect(
        tracks.first.streamUrl,
        'https://hitmotop.com/get/123.mp3?token=abc',
      );
      expect(
        tracks.first.pageUrl,
        'https://hitmotop.com/track/123-kino-gruppa-krovi',
      );
      expect(tracks.last.artist, 'ДДТ');
      expect(tracks.last.title, 'Что такое осень');
      expect(tracks.last.streamUrl, 'https://hitmotop.com/dl/456.mp3');
      expect(tracks.last.duration, const Duration(minutes: 5, seconds: 8));
    });

    test('broken or changed markup returns an empty list without throwing', () {
      expect(RusMp3Parser.parse('', 'https://hitmotop.com'), isEmpty);
      expect(
        RusMp3Parser.parse(
          '<html><body><div class="new-layout">ничего похожего</div></body></html>',
          'https://hitmotop.com',
        ),
        isEmpty,
      );
      expect(
        RusMp3Parser.parse('<a href="/track/1" <<< broken', 'not a url'),
        isEmpty,
      );
      // A plain HTML link that is not media must not become a track.
      expect(
        RusMp3Parser.parse(
          '<a href="https://hitmotop.com/privacy">Политика</a>',
          'https://hitmotop.com',
        ),
        isEmpty,
      );
    });

    test(
      'pickMatch prefers an original within 12 seconds, then a clean original',
      () {
        const tracks = [
          RusMp3Track(
            title: 'Some Song',
            artist: 'Some Artist',
            streamUrl: 'https://cdn.example/wrong.mp3',
            duration: Duration(minutes: 5, seconds: 30),
          ),
          RusMp3Track(
            title: 'Some Song',
            artist: 'Some Artist',
            streamUrl: 'https://cdn.example/right.mp3',
            duration: Duration(seconds: 283),
          ),
        ];
        final match = RusMp3Parser.pickMatch(
          tracks,
          title: 'Some Song',
          artist: 'Some Artist',
          duration: const Duration(minutes: 4, seconds: 45),
        );
        expect(match?.streamUrl, 'https://cdn.example/right.mp3');

        // No exact-duration original: Level 2 still returns a clean original
        // instead of failing the search.
        final fallback = RusMp3Parser.pickMatch(
          tracks,
          title: 'Some Song',
          artist: 'Some Artist',
          duration: const Duration(minutes: 7),
        );
        expect(fallback?.streamUrl, 'https://cdn.example/wrong.mp3');
      },
    );

    test('pickMatch accepts exactly 12 seconds and prefers it over 13', () {
      const tracks = [
        RusMp3Track(
          title: 'Some Song',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/delta13.mp3',
          duration: Duration(seconds: 253),
        ),
        RusMp3Track(
          title: 'Some Song',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/delta12.mp3',
          duration: Duration(seconds: 252),
        ),
      ];
      final match = RusMp3Parser.pickMatch(
        tracks,
        title: 'Some Song',
        artist: 'Some Artist',
        duration: const Duration(minutes: 4),
      );
      expect(match?.streamUrl, 'https://cdn.example/delta12.mp3');
    });

    test('pickMatch uses a remix only when no clean original exists', () {
      const tracks = [
        RusMp3Track(
          title: 'Some Song (Remix)',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/remix.mp3',
          duration: Duration(minutes: 4),
        ),
        RusMp3Track(
          title: 'Some Song',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/original.mp3',
          duration: Duration(minutes: 6),
        ),
      ];
      final clean = RusMp3Parser.pickMatch(
        tracks,
        title: 'Some Song',
        artist: 'Some Artist',
        duration: const Duration(minutes: 4),
      );
      expect(clean?.streamUrl, 'https://cdn.example/original.mp3');

      // Level 3: variants are allowed when Levels 1 and 2 are empty.
      const variantsOnly = [
        RusMp3Track(
          title: 'Some Song (Remix)',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/remix.mp3',
          duration: Duration(minutes: 4),
        ),
        RusMp3Track(
          title: 'Some Song (Live)',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/live.mp3',
          duration: Duration(minutes: 4),
        ),
      ];
      final remix = RusMp3Parser.pickMatch(
        variantsOnly,
        title: 'Some Song',
        artist: 'Some Artist',
        duration: const Duration(minutes: 4),
      );
      expect(remix?.streamUrl, 'https://cdn.example/remix.mp3');
    });

    test('pickMatch treats a searched variant word as allowed', () {
      const tracks = [
        RusMp3Track(
          title: 'Some Song',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/original.mp3',
          duration: Duration(minutes: 4),
        ),
        RusMp3Track(
          title: 'Some Song Remix',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/remix.mp3',
          duration: Duration(minutes: 4),
        ),
      ];
      final remix = RusMp3Parser.pickMatch(
        tracks,
        title: 'Some Song Remix',
        artist: 'Some Artist',
        duration: const Duration(minutes: 4),
      );
      expect(remix?.streamUrl, 'https://cdn.example/remix.mp3');
    });

    test('pickMatch rejects another song for a self-titled track', () {
      const tracks = [
        RusMp3Track(
          title: 'Нервы - Батареи',
          artist: 'Нервы',
          streamUrl: 'https://cdn.example/batteries.mp3',
          duration: Duration(seconds: 190),
        ),
        RusMp3Track(
          title: 'Нервы',
          artist: 'Нервы',
          streamUrl: 'https://cdn.example/self.mp3',
          duration: Duration(seconds: 190),
        ),
      ];
      final match = RusMp3Parser.pickMatch(
        tracks,
        title: 'Нервы',
        artist: 'Нервы',
        duration: const Duration(seconds: 190),
      );
      expect(match?.streamUrl, 'https://cdn.example/self.mp3');
      expect(
        RusMp3Parser.pickMatch(
          const [
            RusMp3Track(
              title: 'Нервы - Батареи',
              artist: 'Нервы',
              streamUrl: 'https://cdn.example/batteries.mp3',
              duration: Duration(seconds: 190),
            ),
          ],
          title: 'Нервы',
          artist: 'Нервы',
          duration: const Duration(seconds: 190),
        ),
        isNull,
      );
    });

    test('pickMatch drops AI covers and parodies to Level 3', () {
      const tracks = [
        RusMp3Track(
          title: 'Наш город (Нейро-кавер)',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/neuro.mp3',
          duration: Duration(minutes: 4),
        ),
        RusMp3Track(
          title: 'Наш город (AI Cover)',
          artist: 'Some Artist',
          streamUrl: 'https://cdn.example/ai.mp3',
          duration: Duration(minutes: 4),
        ),
      ];
      // Both are parodies, so the first one stays as the last resort.
      final fallback = RusMp3Parser.pickBestMatch(
        tracks,
        title: 'Наш город',
        artist: 'Some Artist',
        duration: const Duration(minutes: 4),
      );
      expect(fallback?.level, 3);
      expect(fallback?.track.streamUrl, 'https://cdn.example/neuro.mp3');

      // A clean studio original always wins over AI reworks.
      final clean = RusMp3Parser.pickMatch(
        const [
          RusMp3Track(
            title: 'Наш город (Suno AI)',
            artist: 'Some Artist',
            streamUrl: 'https://cdn.example/suno.mp3',
            duration: Duration(minutes: 4),
          ),
          RusMp3Track(
            title: 'Наш город',
            artist: 'Some Artist',
            streamUrl: 'https://cdn.example/original.mp3',
            duration: Duration(minutes: 4),
          ),
        ],
        title: 'Наш город',
        artist: 'Some Artist',
        duration: const Duration(minutes: 4),
      );
      expect(clean?.streamUrl, 'https://cdn.example/original.mp3');
    });
  });
  group('RusMp3Source isolation', () {
    test('transliterates a Latin Russian title back to Cyrillic', () {
      expect(transliterateLatinToCyrillic("Znaesh' Li Ty"), 'Знаешь ли ты');
      expect(
        transliterateLatinToCyrillic('MakSim - Znaesh` Li Ty'),
        'Максим - Знаешь ли ты',
      );
      expect(transliterateLatinToCyrillic('Кино'), isNull);
    });

    test(
      'resolve falls back to a Cyrillic search for a Latin translit',
      () async {
        final queries = <String>[];
        final adapter = _FakeAdapter((options) async {
          if (options.uri.path.endsWith('.mp3')) {
            return ResponseBody.fromString(
              '',
              206,
              headers: {
                Headers.contentTypeHeader: ['audio/mpeg'],
              },
            );
          }
          final decoded = Uri.decodeFull(options.uri.toString());
          queries.add(decoded);
          if (decoded.contains('Максим')) {
            return _html('''
<a data-mp3="https://muzofond.fm/a.mp3" data-artist="Максим"
   data-song="Знаешь ли ты" data-duration="4:45"></a>
''');
          }
          return _html('');
        });
        final source = RusMp3Source(
          dio: Dio()..httpClientAdapter = adapter,
          mirrors: [Uri.parse('https://muzofond.fm')],
        );
        final uri = await source.resolveStream(
          const TrackRef(
            source: 'youtube',
            sourceId: 'yt-translit',
            title: 'Znaesh` Li Ty',
            artist: 'MakSim',
            duration: Duration(minutes: 4, seconds: 45),
          ),
        );
        expect(uri.toString(), 'https://muzofond.fm/a.mp3');
        expect(queries.length, greaterThanOrEqualTo(2));
        expect(queries.last, contains('Максим'));
        expect(queries.last, contains('Знаешь'));
      },
    );

    test('a mirror with 403 is skipped on later searches', () async {
      final hosts = <String>[];
      final adapter = _FakeAdapter((options) async {
        hosts.add(options.uri.host);
        if (options.uri.host == 'hitmotop.com') {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: options,
              statusCode: 403,
            ),
          );
        }
        return _html('''
<a data-mp3="https://muzofond.fm/a.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45"></a>
''');
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [
          Uri.parse('https://hitmotop.com'),
          Uri.parse('https://muzofond.fm'),
        ],
        timeout: const Duration(seconds: 2),
      );
      expect(await source.searchTracks('Кино'), hasLength(1));
      expect(await source.searchTracks('Кино'), hasLength(1));
      expect(hosts.where((host) => host == 'hitmotop.com').length, 1);
      expect(hosts.where((host) => host == 'muzofond.fm').length, 2);
    });
    test('stable mirrors go before muzofond', () {
      expect(RusMp3Source.defaultMirrors.first.host, 'hitmotop.com');
      expect(RusMp3Source.defaultMirrors[1].host, 'w1.muzika.fun');
      expect(RusMp3Source.defaultMirrors.last.host, 'muzofond.fm');
      expect(RusMp3Source(dio: Dio()).mirrors.first.host, 'hitmotop.com');
    });

    test('search request sends full browser navigation headers', () async {
      final adapter = _FakeAdapter(
        (options) async => _html('''
<a data-mp3="https://hitmotop.com/a.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45">Кино - Группа крови</a>
'''),
      );
      final source = RusMp3Source(dio: Dio()..httpClientAdapter = adapter);
      await source.searchTracks('Кино');
      final headers = adapter.requests.first.headers;
      expect(headers['User-Agent'], contains('Mozilla/5.0'));
      expect(headers['Sec-Fetch-Dest'], 'document');
      expect(headers['Sec-Fetch-Mode'], 'navigate');
      expect(headers['Sec-Fetch-Site'], 'none');
      expect(headers['Upgrade-Insecure-Requests'], '1');
      expect(headers['Accept'], contains('text/html'));
      expect(headers['Accept-Language'], contains('ru-RU'));
      expect(headers['Referer'], 'https://hitmotop.com/');
    });

    test('a 403 on the first mirrors falls back to muzika', () async {
      final requestedHosts = <String>[];
      final adapter = _FakeAdapter((options) async {
        requestedHosts.add(options.uri.host);
        if (options.uri.host.contains('muzika.fun')) {
          return _html('''
<li class="item " data-id="1" data-artist="Кино" data-title="Группа крови"
    data-duration="283">
  <div class="play" data-url="https://dl3s4.muzika.fun/aHR0cHM6Ly9leGFtcGxl"></div>
  <a href="/tracks/1-kino-gruppa-krovi" class="track">Группа крови</a>
  <a href="/artists/kino" class="artist">Кино</a>
  <div class="duration">04:43</div>
</li>
''');
        }
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.badResponse,
          response: Response<dynamic>(requestOptions: options, statusCode: 403),
        );
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        timeout: const Duration(seconds: 2),
      );
      final tracks = await source.searchTracks('Кино Группа крови');
      expect(requestedHosts, ['hitmotop.com', 'w1.muzika.fun']);
      expect(tracks, hasLength(1));
      expect(tracks.single.artist, 'Кино');
      expect(tracks.single.title, 'Группа крови');
      expect(tracks.single.id, 'https://dl3s4.muzika.fun/aHR0cHM6Ly9leGFtcGxl');
    });

    test('follows a 301 with unescaped Cyrillic Location by hand', () async {
      final requested = <String>[];
      final adapter = _FakeAdapter((options) async {
        requested.add(options.uri.toString());
        if (options.uri.path.startsWith('/poisk/')) {
          return ResponseBody.fromString(
            '',
            301,
            headers: {
              'location': ['/playlist/albums/Кино - Группа крови'],
            },
          );
        }
        return _html('''
<a data-mp3="https://dl3s4.muzika.fun/a.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45">Кино - Группа крови</a>
''');
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [Uri.parse('https://muzika.fun')],
      );
      final tracks = await source.searchTracks('Кино Группа крови');

      expect(tracks, hasLength(1));
      expect(tracks.single.id, 'https://dl3s4.muzika.fun/a.mp3');
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.every((r) => !r.followRedirects), isTrue);
      final redirected = Uri.parse(requested[1]);
      expect(redirected.host, 'muzika.fun');
      expect(redirected.pathSegments.first, 'playlist');
      expect(redirected.pathSegments.last, 'Кино - Группа крови');
    });

    test('both Russian mirrors encode Cyrillic query exactly once', () async {
      const query = 'Кристонко Дитинство';
      final requested = <String>[];
      final adapter = _FakeAdapter((options) async {
        requested.add(options.uri.toString());
        if (options.uri.host == 'muzofond.fm') {
          return _html('<html></html>');
        }
        return _html('''
<a data-mp3="https://muzofond.fm/a.mp3" data-artist="Кристонко"
   data-song="Дитинство" data-duration="3:20">Кристонко - Дитинство</a>
''');
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [
          Uri.parse('https://muzofond.fm'),
          Uri.parse('https://w1.muzika.fun'),
        ],
      );
      final tracks = await source.searchTracks(query);
      expect(tracks, hasLength(1));
      expect(requested, hasLength(2));
      final encoded = Uri.encodeComponent(query);
      expect(requested.first, endsWith('/music/$encoded'));
      expect(requested.last, endsWith('/poisk/$encoded'));
      expect(
        requested.last,
        contains('%D0%9A%D1%80%D0%B8%D1%81%D1%82%D0%BE%D0%BD%D0%BA%D0%BE'),
      );
      expect(requested.every((url) => !url.contains('%25')), isTrue);
      expect(requested.every((url) => !url.contains('%C3%90')), isTrue);
    });

    test('muzofond /music path is Cyrillic-encoded exactly once', () async {
      final requested = <String>[];
      final adapter = _FakeAdapter((options) async {
        requested.add(options.uri.toString());
        return _html('''
<a data-mp3="https://muzofond.fm/a.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45">Кино - Группа крови</a>
''');
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [Uri.parse('https://muzofond.fm')],
      );
      final tracks = await source.searchTracks('Кино - Группа крови');
      expect(tracks, hasLength(1));
      final encoded = Uri.encodeComponent('Кино - Группа крови');
      expect(requested.single, endsWith('/music/$encoded'));
      expect(requested.single, isNot(contains('%25')));
    });

    test('raw UTF-8 Location header is repaired and encoded once', () async {
      const target = '/music/Кристонко Дитинство';
      // Headers are Latin-1 strings; a server sending UTF-8 bytes arrives as
      // mojibake. The redirect handler must recover the Cyrillic text and let
      // Uri encode it once, never `%C3%90...`.
      final mojibake = latin1.decode(utf8.encode(target));
      final requested = <String>[];
      final adapter = _FakeAdapter((options) async {
        requested.add(options.uri.toString());
        if (requested.length == 1) {
          return ResponseBody.fromString(
            '',
            301,
            headers: {
              'location': [mojibake],
            },
          );
        }
        return _html('''
<a data-mp3="https://muzofond.fm/a.mp3" data-artist="Кристонко"
   data-song="Дитинство" data-duration="3:20">Кристонко - Дитинство</a>
''');
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [Uri.parse('https://muzofond.fm')],
      );

      final tracks = await source.searchTracks('Кристонко Дитинство');
      expect(tracks, hasLength(1));
      expect(requested, hasLength(2));
      final followUp = Uri.parse(requested.last);
      expect(Uri.decodeComponent(followUp.path), target);
      expect(
        followUp.toString(),
        endsWith('/music/${Uri.encodeComponent('Кристонко Дитинство')}'),
      );
      expect(requested.last, isNot(contains('%C3%90')));
      expect(requested.last, isNot(contains('%25')));
    });

    test('already-encoded redirect Location is not double-encoded', () async {
      final requested = <String>[];
      final adapter = _FakeAdapter((options) async {
        requested.add(options.uri.toString());
        if (requested.length == 1) {
          return ResponseBody.fromString(
            '',
            301,
            headers: {
              'location': ['/music/%D0%9A%D0%B8%D0%BD%D0%BE'],
            },
          );
        }
        return _html('''
<a data-mp3="https://muzofond.fm/a.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45">Кино - Группа крови</a>
''');
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [Uri.parse('https://muzofond.fm')],
      );
      final tracks = await source.searchTracks('Кино');
      expect(tracks, hasLength(1));
      expect(requested, hasLength(2));
      expect(requested.last, isNot(contains('%25')));
      expect(requested.last, endsWith('/music/%D0%9A%D0%B8%D0%BD%D0%BE'));
    });

    test('a stalled first mirror leaves time for the second mirror', () async {
      final stalled = Completer<ResponseBody>();
      final adapter = _FakeAdapter((options) {
        if (options.uri.host == 'muzofond.fm') return stalled.future;
        return Future.value(
          _html('''
<a data-mp3="https://hitmotop.com/a.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45">Кино - Группа крови</a>
'''),
        );
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [
          Uri.parse('https://muzofond.fm'),
          Uri.parse('https://hitmotop.com'),
        ],
        timeout: const Duration(milliseconds: 1000),
      );
      final stopwatch = Stopwatch()..start();
      final tracks = await source.searchTracks('Кино');
      stopwatch.stop();
      expect(tracks, hasLength(1));
      expect(tracks.single.id, 'https://hitmotop.com/a.mp3');
      expect(stopwatch.elapsedMilliseconds, lessThan(1500));
      if (!stalled.isCompleted) stalled.complete(_html('<html></html>'));
    });

    test('muzika markup parses artist, title, duration and stream URL', () {
      const html = '''
<li class="item " data-id="42" data-artist="Daft Punk"
    data-title="One More Time" data-duration="320">
  <div class="play" data-id="42"
       data-url="https://dl3s4.muzika.fun/Y2RuLmV4YW1wbGU="></div>
  <a href="/tracks/42-daft-punk-one-more-time" class="track">One More Time</a>
  <a href="/artists/daft-punk" class="artist">Daft Punk</a>
  <div class="duration">05:20</div>
</li>
''';
      final tracks = RusMp3Parser.parse(
        html,
        'https://muzika.fun/search?q=daft',
      );
      expect(tracks, hasLength(1));
      expect(tracks.single.artist, 'Daft Punk');
      expect(tracks.single.title, 'One More Time');
      expect(tracks.single.duration, const Duration(minutes: 5, seconds: 20));
      expect(
        tracks.single.streamUrl,
        'https://dl3s4.muzika.fun/Y2RuLmV4YW1wbGU=',
      );
    });

    test('search returns parsed tracks from the first mirror', () async {
      final adapter = _FakeAdapter(
        (options) async => _html('''
<a data-mp3="https://hitmotop.com/a.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45">Кино - Группа крови</a>
'''),
      );
      final source = RusMp3Source(dio: Dio()..httpClientAdapter = adapter);
      final tracks = await source.searchTracks('Кино Группа крови');
      expect(tracks, hasLength(1));
      expect(tracks.single.source, RusMp3Source.sourceName);
      expect(tracks.single.id, 'https://hitmotop.com/a.mp3');
      expect(adapter.requests.first.uri.host, 'hitmotop.com');
    });

    test('timeout returns an empty list and leaks no exception', () async {
      final gate = Completer<ResponseBody>();
      final adapter = _FakeAdapter((options) {
        // Mimic a real HttpClient adapter: a cancelled request returns a
        // cancelled DioException instead of delivering a late response.
        options.cancelToken?.whenCancel.then((_) {
          if (!gate.isCompleted) {
            gate.completeError(
              DioException(
                requestOptions: options,
                type: DioExceptionType.cancel,
              ),
            );
          }
        });
        return gate.future;
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        timeout: const Duration(milliseconds: 30),
      );
      final stopwatch = Stopwatch()..start();
      final tracks = await source.searchTracks('Кино');
      stopwatch.stop();
      expect(tracks, isEmpty);
      // Two mirrors, each bounded by the 30 ms timeout; generous bound for
      // slow CI machines under parallel load.
      expect(stopwatch.elapsedMilliseconds, lessThan(2500));
      if (!gate.isCompleted) gate.complete(_html('<html></html>'));
    });

    test('HTML error page on search returns empty without throwing', () async {
      final adapter = _FakeAdapter(
        (options) async => ResponseBody.fromString(
          '{"error":"blocked"}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        ),
      );
      final source = RusMp3Source(dio: Dio()..httpClientAdapter = adapter);
      expect(await source.searchTracks('Кино'), isEmpty);
    });

    test('resolveStream rejects a non-audio Content-Type', () async {
      final adapter = _FakeAdapter(
        (options) async => ResponseBody.fromString(
          '<html>error</html>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html'],
          },
        ),
      );
      final source = RusMp3Source(dio: Dio()..httpClientAdapter = adapter);
      await expectLater(
        source.resolveStream(
          const TrackRef(
            source: RusMp3Source.sourceName,
            sourceId: 'https://hitmotop.com/a.mp3',
          ),
        ),
        throwsA(isA<StateError>()),
      );
    });

    test(
      'resolveStream matches a foreign track by metadata and duration',
      () async {
        final adapter = _FakeAdapter((options) async {
          if (options.uri.path.startsWith('/search') ||
              options.uri.path.startsWith('/q')) {
            return _html('''
<a data-mp3="https://hitmotop.com/wrong.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="6:30"></a>
<a data-mp3="https://hitmotop.com/right.mp3" data-artist="Кино"
   data-song="Группа крови" data-duration="4:45"></a>
''');
          }
          return ResponseBody.fromString(
            '',
            206,
            headers: {
              Headers.contentTypeHeader: ['audio/mpeg'],
            },
          );
        });
        final source = RusMp3Source(dio: Dio()..httpClientAdapter = adapter);
        final uri = await source.resolveStream(
          const TrackRef(
            source: 'youtube',
            sourceId: 'yt1',
            title: 'Группа крови',
            artist: 'Кино',
            duration: Duration(minutes: 4, seconds: 45),
          ),
        );
        expect(uri.toString(), 'https://hitmotop.com/right.mp3');
      },
    );
  });

  group('RusMp3 muzofond', () {
    const muzofondHtml = '''
<ul class="mainSongs">
<li class="item" data-id="101" data-duration="245" data-img="/cover.jpg">
  <li class="play" data-url="https://dl3s4.muzofond.fm/ZXhhbXBsZQ=="></li>
  <span class="artist">Daft Punk</span>
  <span class="track">One More Time</span>
  <div class="duration">4:05</div>
  <a href="/track/101-daft-punk-one-more-time">One More Time</a>
</li>
<li class="item" data-id="102" data-duration="198">
  <li class="play" data-url="https://dl3s4.muzofond.fm/c2Vjb25k"></li>
  <span class="artist">Kino</span>
  <span class="track">Gruppa Krovi</span>
  <div class="duration">3:18</div>
</li>
</ul>
''';

    test('parses item blocks with artist, track, duration and stream URL', () {
      final tracks = RusMp3Parser.parse(
        muzofondHtml,
        'https://muzofond.fm/search/daft%20punk',
      );
      expect(tracks, hasLength(2));
      expect(tracks.first.artist, 'Daft Punk');
      expect(tracks.first.title, 'One More Time');
      expect(tracks.first.duration, const Duration(minutes: 4, seconds: 5));
      expect(tracks.first.streamUrl, 'https://dl3s4.muzofond.fm/ZXhhbXBsZQ==');
      expect(
        tracks.first.pageUrl,
        'https://muzofond.fm/track/101-daft-punk-one-more-time',
      );
      expect(tracks.last.artist, 'Kino');
      expect(tracks.last.title, 'Gruppa Krovi');
      expect(tracks.last.duration, const Duration(minutes: 3, seconds: 18));
    });

    test('genre, new and similar loaders use muzofond sections', () async {
      final requested = <String>[];
      final adapter = _FakeAdapter((options) async {
        requested.add(options.uri.toString());
        return _html(muzofondHtml);
      });
      final source = RusMp3Source(
        dio: Dio()..httpClientAdapter = adapter,
        mirrors: [Uri.parse('https://muzofond.fm')],
      );

      final genre = await source.fetchGenre('rock');
      expect(genre.map((track) => track.title), contains('One More Time'));
      final fresh = await source.fetchNew();
      expect(fresh, isNotEmpty);
      final similar = await source.fetchSimilar('Daft Punk');
      expect(similar, isNotEmpty);

      expect(
        requested.any((url) => url == 'https://muzofond.fm/popular/rock'),
        isTrue,
      );
      expect(
        requested.any((url) => url == 'https://muzofond.fm/collections/new'),
        isTrue,
      );
      expect(
        requested.any(
          (url) => url == 'https://muzofond.fm/collections/artists/Daft%20Punk',
        ),
        isTrue,
      );
    });
  });
}
