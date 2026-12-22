import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/youtube/piped_source.dart';
import 'package:spacesound/features/sources/youtube/invidious_source.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  body is String ? body : _encode(body),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

ResponseBody _audio() => ResponseBody.fromString(
  '',
  206,
  headers: {
    Headers.contentTypeHeader: ['audio/mp4'],
  },
);

String _encode(Object body) {
  // Minimal JSON encoding for maps/lists.
  if (body is Map) {
    final entries = body.entries
        .map((e) => '"${e.key}":${_encode(e.value)}')
        .join(',');
    return '{$entries}';
  }
  if (body is List) {
    return '[${body.map((e) => _encode(e)).join(',')}]';
  }
  if (body is String) return '"$body"';
  if (body is num || body is bool) return '$body';
  return 'null';
}

Dio _dioWith(_FakeAdapter adapter) {
  final dio = Dio();
  dio.httpClientAdapter = adapter;
  return dio;
}

void main() {
  test('PipedSource parses search results', () async {
    final dio = _dioWith(
      _FakeAdapter((options) async {
        return _json({
          'items': [
            {
              'type': 'stream',
              'title': 'Hello',
              'url': '/watch?v=abc123',
              'uploaderName': 'Artist',
              'duration': 120,
              'thumbnail': 'https://img/thumb.jpg',
            },
          ],
        });
      }),
    );
    final source = PipedSource(
      dio: dio,
      baseUri: Uri.parse('https://piped.example'),
    );
    final tracks = await source.searchTracks('hello', limit: 5);
    expect(tracks, hasLength(1));
    expect(tracks.first.source, 'youtube');
    expect(tracks.first.id, 'abc123');
    expect(tracks.first.title, 'Hello');
    expect(tracks.first.artist, 'Artist');
    expect(tracks.first.duration, const Duration(seconds: 120));
    expect(tracks.first.isPreview, isFalse);
  });

  test('PipedSource resolves best audio stream', () async {
    final dio = _dioWith(
      _FakeAdapter((options) async {
        if (options.uri.host == 'cdn') return _audio();
        return _json({
          'audioStreams': [
            {
              'url': 'https://cdn/low.m4a',
              'mimeType': 'audio/mp4',
              'bitrate': 64,
            },
            {
              'url': 'https://cdn/high.opus',
              'mimeType': 'audio/opus',
              'bitrate': 128,
            },
          ],
        });
      }),
    );
    final source = PipedSource(
      dio: dio,
      baseUri: Uri.parse('https://piped.example'),
    );
    final uri = await source.resolveStream(
      const TrackRef(source: 'youtube', sourceId: 'abc123'),
    );
    // m4a preferred over opus even at lower bitrate.
    expect(uri.toString(), 'https://cdn/low.m4a');
  });

  test('InvidiousSource parses search results', () async {
    final dio = _dioWith(
      _FakeAdapter((options) async {
        return _json([
          {
            'type': 'video',
            'videoId': 'xyz789',
            'title': 'World',
            'author': 'Singer',
            'lengthSeconds': 200,
            'videoThumbnails': [
              {'quality': 'medium', 'url': 'https://img/v.jpg'},
            ],
          },
        ]);
      }),
    );
    final source = InvidiousSource(
      dio: dio,
      baseUri: Uri.parse('https://inv.example'),
    );
    final tracks = await source.searchTracks('world', limit: 5);
    expect(tracks, hasLength(1));
    expect(tracks.first.id, 'xyz789');
    expect(tracks.first.artist, 'Singer');
    expect(tracks.first.duration, const Duration(seconds: 200));
  });

  test('InvidiousSource resolves best audio format', () async {
    final dio = _dioWith(
      _FakeAdapter((options) async {
        if (options.uri.host == 'cdn') return _audio();
        return _json({
          'adaptiveFormats': [
            {
              'url': 'https://cdn/audio.webm',
              'type': 'audio/webm',
              'bitrate': 128000,
            },
            {
              'url': 'https://cdn/audio.m4a',
              'type': 'audio/mp4',
              'bitrate': 64000,
            },
          ],
        });
      }),
    );
    final source = InvidiousSource(
      dio: dio,
      baseUri: Uri.parse('https://inv.example'),
    );
    final uri = await source.resolveStream(
      const TrackRef(source: 'youtube', sourceId: 'xyz789'),
    );
    // m4a preferred over webm even at lower bitrate.
    expect(uri.toString(), 'https://cdn/audio.m4a');
  });

  test(
    'PipedSource chains relatedStreams across seeds with dedupe and filters',
    () async {
      final paths = <String>[];
      Map<String, Object?> item(
        String id,
        String title, {
        int duration = 200,
      }) => {
        'type': 'stream',
        'title': title,
        'url': 'https://www.youtube.com/watch?v=$id',
        'uploaderName': 'Artist $id',
        'duration': duration,
        'thumbnail': 'https://img/$id.jpg',
      };
      final dio = _dioWith(
        _FakeAdapter((options) async {
          paths.add(options.uri.path);
          if (options.uri.path.endsWith('/streams/seed1')) {
            return _json({
              'relatedStreams': [
                item('aaa', 'Normal One'),
                item('pod', 'Podcast Episode'),
                item('long', 'Long Mix', duration: 800),
                item('album', 'Full Album'),
              ],
            });
          }
          return _json({
            'relatedStreams': [
              item('aaa', 'Normal One'),
              item('bbb', 'Normal Two'),
            ],
          });
        }),
      );
      final source = PipedSource(
        dio: dio,
        baseUri: Uri.parse('https://piped.example'),
      );

      final tracks = await source.fetchRelatedChain([
        'seed1',
        'seed2',
      ], limit: 10);

      expect(paths, containsAll(['/streams/seed1', '/streams/seed2']));
      expect(tracks.map((track) => track.id), ['aaa', 'bbb']);
      expect(tracks.every((track) => track.source == 'youtube'), isTrue);
    },
  );
}
