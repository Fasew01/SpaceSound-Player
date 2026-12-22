import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/settings/diagnostics/diagnostics_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

final class _StreamingSource implements MusicSource {
  _StreamingSource(this.url);

  final Uri url;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const [
    SourceTrack(
      source: 'soundcloud',
      id: 'track-1',
      title: 'Kevin MacLeod Song',
      artist: 'Kevin MacLeod',
      duration: Duration(minutes: 2),
    ),
  ];

  @override
  Future<Uri> resolveStream(TrackRef ref) async => url;
}

final class _DiagAdapter implements HttpClientAdapter {
  _DiagAdapter({this.segmentStatus = 200, this.segmentBytes = 20000});

  final int segmentStatus;
  final int segmentBytes;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.uri.path;
    if (path.endsWith('master.m3u8')) {
      return ResponseBody.fromString(
        '#EXTM3U\n#EXTINF:10,\nsegment-1.mp3\n',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/vnd.apple.mpegurl'],
        },
      );
    }
    if (path.endsWith('segment-1.mp3') || path.endsWith('track.mp3')) {
      if (segmentStatus != 200) {
        return ResponseBody.fromString('error', segmentStatus);
      }
      return ResponseBody.fromBytes(
        List<int>.filled(segmentBytes, 7),
        200,
        headers: {
          Headers.contentTypeHeader: ['audio/mpeg'],
        },
      );
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

Future<CheckSnapshot> _runCheck({
  required Uri url,
  required _DiagAdapter adapter,
}) async {
  final dio = Dio()..httpClientAdapter = adapter;
  final container = ProviderContainer(
    overrides: [
      dioProvider.overrideWithValue(dio),
      soundCloudSourceProvider.overrideWith(
        (ref) async => _StreamingSource(url),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container
      .read(diagnosticsProvider.notifier)
      .run(DiagCheck.soundCloudAudio);
  return container.read(diagnosticsProvider)[DiagCheck.soundCloudAudio]!;
}

void main() {
  test('RusMp3 check downloads real MP3 bytes with mirror headers', () async {
    final adapter = _DiagAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final url = Uri.parse('https://dl3s5.muzofond.fm/track.mp3');
    final container = ProviderContainer(
      overrides: [
        dioProvider.overrideWithValue(dio),
        rusMp3SourceProvider.overrideWith((ref) async => _StreamingSource(url)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(diagnosticsProvider.notifier).run(DiagCheck.rusMp3);
    final snapshot = container.read(diagnosticsProvider)[DiagCheck.rusMp3]!;
    expect(snapshot.status, CheckStatus.ok);
    expect(snapshot.message, contains('HTTP 200'));
    expect(snapshot.message, contains('audio/mpeg'));
    expect(snapshot.message, contains('20000 B'));
    final request = adapter.requests.last;
    expect(request.headers['Range'], 'bytes=0-32767');
    expect(request.headers['Referer'], 'https://muzofond.fm/');
  });

  test(
    'SoundCloud stream check follows the bridge playlist and reads audio',
    () async {
      final adapter = _DiagAdapter();
      final snapshot = await _runCheck(
        url: Uri.parse('http://127.0.0.1:4567/master.m3u8?u=playlist'),
        adapter: adapter,
      );

      expect(snapshot.status, CheckStatus.ok);
      expect(snapshot.message, contains('HLS bridge'));
      expect(snapshot.message, contains('20000 B'));

      final segment = adapter.requests.last;
      expect(segment.uri.path, endsWith('segment-1.mp3'));
      expect(segment.headers['Range'], 'bytes=0-32767');
      expect(segment.uri.host, '127.0.0.1');
    },
  );

  test(
    'SoundCloud stream check fails when the playlist works but audio does not',
    () async {
      final adapter = _DiagAdapter(segmentStatus: 500);
      final snapshot = await _runCheck(
        url: Uri.parse('https://sndcdn.com/tracks/master.m3u8'),
        adapter: adapter,
      );

      // The old check only looked at the playlist HTTP 200 and wrongly passed.
      expect(snapshot.status, CheckStatus.fail);
      expect(snapshot.message, contains('HTTP 500'));
      expect(
        adapter.requests.any((r) => r.uri.path.endsWith('segment-1.mp3')),
        isTrue,
      );
    },
  );

  test(
    'SoundCloud stream check fails when the real audio is too short',
    () async {
      final adapter = _DiagAdapter(segmentBytes: 4096);
      final snapshot = await _runCheck(
        url: Uri.parse('https://cdn.example/track.mp3'),
        adapter: adapter,
      );

      expect(snapshot.status, CheckStatus.fail);
      expect(snapshot.message, contains('4096 B'));
    },
  );

  test('SoundCloud stream check accepts a direct progressive stream', () async {
    final adapter = _DiagAdapter();
    final snapshot = await _runCheck(
      url: Uri.parse('https://cdn.example/track.mp3'),
      adapter: adapter,
    );

    expect(snapshot.status, CheckStatus.ok);
    expect(snapshot.message, contains('direct'));
    expect(snapshot.message, contains('20000 B'));
    expect(adapter.requests.single.headers['Range'], 'bytes=0-32767');
  });
}
