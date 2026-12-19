import 'dart:async';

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

    test('pickMatch respects ±6 second duration tolerance', () {
      const tracks = [
        RusMp3Track(
          title: 'Группа крови',
          artist: 'Кино',
          streamUrl: 'https://cdn.example/wrong.mp3',
          duration: Duration(minutes: 5, seconds: 30),
        ),
        RusMp3Track(
          title: 'Группа крови',
          artist: 'Кино',
          streamUrl: 'https://cdn.example/right.mp3',
          duration: Duration(seconds: 283),
        ),
      ];
      final match = RusMp3Parser.pickMatch(
        tracks,
        title: 'Группа крови',
        artist: 'Кино',
        duration: const Duration(minutes: 4, seconds: 45),
      );
      expect(match?.streamUrl, 'https://cdn.example/right.mp3');
      expect(
        RusMp3Parser.pickMatch(
          tracks,
          title: 'Группа крови',
          artist: 'Кино',
          duration: const Duration(minutes: 7),
        ),
        isNull,
      );
    });
  });

  group('RusMp3Source isolation', () {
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
}
