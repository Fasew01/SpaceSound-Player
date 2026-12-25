import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/fallback_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_match_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

final class _FailingSource implements MusicSource {
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    throw StateError('YouTube unavailable');
  }
}

final class _RecordingSource implements MusicSource {
  _RecordingSource({required this.tracks});

  final List<SourceTrack> tracks;
  final List<String> queries = <String>[];
  final List<TrackRef> resolved = <TrackRef>[];

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    return tracks.skip(offset).take(limit).toList();
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    resolved.add(ref);
    return Uri.parse('https://sc.example/${ref.sourceId}');
  }
}

final class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  group('SoundCloud cross-match fallback', () {
    test('plays the same track from SoundCloud when YouTube fails', () async {
      final soundCloud = _RecordingSource(
        tracks: const [
          SourceTrack(
            source: 'soundcloud',
            id: 'preview',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            isPreview: true,
          ),
          SourceTrack(
            source: 'soundcloud',
            id: 'sc1',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        ],
      );

      final chain = FallbackMusicSource([
        _FailingSource(),
        SoundCloudMatchSource(soundCloud: soundCloud),
      ]);
      final ref = const TrackRef(
        source: 'youtube',
        sourceId: 'yt123',
        title: 'Get Lucky',
        artist: 'Daft Punk',
        duration: Duration(seconds: 248),
      );

      final uri = await chain.resolveStream(ref);

      expect(uri.toString(), 'https://sc.example/sc1');
      expect(soundCloud.queries.first, 'Daft Punk - Get Lucky');
      expect(soundCloud.resolved.single.sourceId, 'sc1');
      expect(soundCloud.resolved.single.title, 'Get Lucky');
    });

    test('title that repeats the artist still finds SoundCloud', () async {
      final queries = buildSoundCloudQueries(
        title: 'Ласковый Май - Седая ночь',
        artist: 'Ласковый Май',
      );
      expect(queries.first, 'Ласковый Май - Седая ночь');
      expect(
        queries.any((query) => query.contains('Ласковый Май Седая ночь')),
        isTrue,
      );

      final soundCloud = _RecordingSource(
        tracks: const [
          SourceTrack(
            source: 'soundcloud',
            id: 'sc2',
            title: 'Ласковый Май - Седая Ночь',
            artist: 'domka52',
            duration: Duration(seconds: 418),
          ),
        ],
      );
      final source = SoundCloudMatchSource(soundCloud: soundCloud);
      final uri = await source.resolveStream(
        const TrackRef(
          source: 'youtube',
          sourceId: 'UF7YyN81EUI',
          title: 'Ласковый Май - Седая ночь',
          artist: 'Ласковый Май',
          duration: Duration(seconds: 250),
        ),
      );
      expect(uri.toString(), 'https://sc.example/sc2');
    });

    test(
      'does not search again for a track that already came from SoundCloud',
      () async {
        final soundCloud = _RecordingSource(tracks: const []);
        final matcher = SoundCloudMatchSource(soundCloud: soundCloud);
        await expectLater(
          matcher.resolveStream(
            const TrackRef(
              source: 'soundcloud',
              sourceId: '1648337517',
              title: 'Song',
              artist: 'Artist',
            ),
          ),
          throwsA(isA<StateError>()),
        );
        expect(soundCloud.queries, isEmpty);
        expect(soundCloud.resolved, isEmpty);
      },
    );

    test('self-titled match rejects another song by the same artist', () {
      final pick = pickSoundCloudMatch(
        const [
          SourceTrack(
            source: 'soundcloud',
            id: 'batteries',
            title: 'Нервы - Батареи',
            artist: 'Нервы',
            duration: Duration(seconds: 190),
          ),
          SourceTrack(
            source: 'soundcloud',
            id: 'self',
            title: 'Нервы',
            artist: 'Нервы',
            duration: Duration(seconds: 190),
          ),
        ],
        title: 'Нервы',
        artist: 'Нервы',
        duration: const Duration(seconds: 190),
      );
      expect(pick?.id, 'self');
      expect(
        pickSoundCloudMatch(
          const [
            SourceTrack(
              source: 'soundcloud',
              id: 'batteries',
              title: 'Нервы - Батареи',
              artist: 'Нервы',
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

    test('a studio original beats a concert reupload', () {
      final pick = pickSoundCloudMatch(
        const [
          SourceTrack(
            source: 'soundcloud',
            id: 'concert',
            title: 'Батареи (выступление на концерте)',
            artist: 'Нервы',
            duration: Duration(seconds: 250),
          ),
          SourceTrack(
            source: 'soundcloud',
            id: 'studio',
            title: 'Батареи',
            artist: 'Нервы',
            duration: Duration(seconds: 250),
          ),
        ],
        title: 'Батареи',
        artist: 'Нервы',
        duration: const Duration(seconds: 250),
      );
      expect(pick?.id, 'studio');
    });

    test('throws only when SoundCloud has no matching track', () async {
      final soundCloud = _RecordingSource(tracks: const []);
      final source = SoundCloudMatchSource(soundCloud: soundCloud);
      await expectLater(
        source.resolveStream(
          const TrackRef(
            source: 'youtube',
            sourceId: 'yt123',
            title: 'Missing Song',
            artist: 'Nobody',
          ),
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('pickSoundCloudMatch rejects spam and picks the exact duration', () {
      final pick = pickSoundCloudMatch(
        const [
          SourceTrack(
            source: 'soundcloud',
            id: 'spam',
            title: 'Get Lucky Type Beat 2026',
            artist: 'Beat Maker',
            duration: Duration(seconds: 248),
          ),
          SourceTrack(
            source: 'soundcloud',
            id: 'other-cut',
            title: 'Get Lucky (Extended Edit)',
            artist: 'Daft Punk',
            duration: Duration(seconds: 420),
          ),
          SourceTrack(
            source: 'soundcloud',
            id: 'original',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        ],
        title: 'Get Lucky',
        artist: 'Daft Punk',
        duration: const Duration(seconds: 248),
      );
      expect(pick?.id, 'original');
    });

    test('pickSoundCloudMatch skips previews and picks the closest hit', () {
      final pick = pickSoundCloudMatch(
        const [
          SourceTrack(
            source: 'soundcloud',
            id: 'clip',
            title: 'Get Lucky (Preview)',
            artist: 'Daft Punk',
            duration: Duration(seconds: 30),
            isPreview: true,
          ),
          SourceTrack(
            source: 'soundcloud',
            id: 'remix',
            title: 'Get Lucky (Remix)',
            artist: 'Someone',
            duration: Duration(seconds: 200),
          ),
          SourceTrack(
            source: 'soundcloud',
            id: 'original',
            title: 'Get Lucky',
            artist: 'Daft Punk',
            duration: Duration(seconds: 248),
          ),
        ],
        title: 'Get Lucky',
        artist: 'Daft Punk',
        duration: const Duration(seconds: 248),
      );
      expect(pick?.id, 'original');
    });
  });

  group('direct YouTube InnerTube resolve', () {
    test('parseAudioStreamUris prefers m4a then highest bitrate', () {
      final future = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      final uris = YouTubeMusicSource.parseAudioStreamUris({
        'streamingData': {
          'adaptiveFormats': [
            {
              'url': 'https://rr1.googlevideo.com/webm?expire=$future',
              'mimeType': 'audio/webm; codecs="opus"',
              'bitrate': 160000,
            },
            {
              'url': 'https://rr1.googlevideo.com/m4a-low?expire=$future',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 64000,
            },
            {
              'url': 'https://rr1.googlevideo.com/m4a-high?expire=$future',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 128000,
            },
          ],
        },
      });
      expect(uris.map((uri) => uri.host).toSet(), {'rr1.googlevideo.com'});
      expect(uris[0].path, '/m4a-high');
      expect(uris[1].path, '/m4a-low');
      expect(uris[2].path, '/webm');
    });

    test('resolves through the InnerTube player API', () async {
      final requests = <RequestOptions>[];
      final adapter = _FakeAdapter((options) async {
        requests.add(options);
        if (options.uri.path.contains('/youtubei/v1/player')) {
          return ResponseBody.fromString(
            '{"playabilityStatus":{"status":"OK"},'
            '"streamingData":{"adaptiveFormats":['
            '{"url":"https://cdn.example/audio.m4a",'
            '"mimeType":"audio/mp4; codecs=\\"mp4a.40.2\\"","bitrate":128000}]}}',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '',
          206,
          headers: {
            Headers.contentTypeHeader: ['audio/mp4'],
          },
        );
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final source = YouTubeMusicSource(dio: dio);

      final uri = await source.resolveStream(
        const TrackRef(source: 'youtube', sourceId: 'abc123'),
      );

      expect(uri.toString(), 'https://cdn.example/audio.m4a');
      final playerRequest = requests.firstWhere(
        (request) => request.uri.path.contains('/youtubei/v1/player'),
      );
      expect(playerRequest.headers['X-YouTube-Client-Name'], '28');
      expect(playerRequest.headers['X-YouTube-Client-Version'], isNotEmpty);
    });
  });
}
