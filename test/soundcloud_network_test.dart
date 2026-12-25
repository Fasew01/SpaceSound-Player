import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_match_source.dart';

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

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

final class _ScriptedSource implements MusicSource {
  _ScriptedSource(this.handler);

  final Future<List<SourceTrack>> Function(String query) handler;
  final List<String> queries = <String>[];
  int active = 0;
  int maxActive = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    active++;
    if (active > maxActive) maxActive = active;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return await handler(query);
    } finally {
      active--;
    }
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('https://cdn.example/${ref.sourceId}.mp3');
}

final class _DelayedSource implements MusicSource {
  _DelayedSource(this.tracks, {required this.failingIds});

  final List<SourceTrack> tracks;
  final Set<String> failingIds;
  final List<String> resolved = <String>[];
  int active = 0;
  int maxActive = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => tracks;

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    resolved.add(ref.sourceId);
    active++;
    if (active > maxActive) maxActive = active;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (failingIds.contains(ref.sourceId)) {
        throw StateError('No playable stream for ${ref.sourceId}');
      }
      return Uri.parse('https://cf-media.sndcdn.com/${ref.sourceId}.mp3');
    } finally {
      active--;
    }
  }
}

final class _FailFirstSource implements MusicSource {
  _FailFirstSource(this.failingIds);

  final Set<String> failingIds;
  final List<String> resolved = <String>[];

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const [
    SourceTrack(
      source: 'soundcloud',
      id: 'go-plus-top',
      title: 'One More Time',
      artist: 'Daft Punk',
      duration: Duration(seconds: 320),
    ),
    SourceTrack(
      source: 'soundcloud',
      id: 'go-plus-second',
      title: 'One More Time',
      artist: 'Daft Punk',
      duration: Duration(seconds: 320),
    ),
    SourceTrack(
      source: 'soundcloud',
      id: 'plain-third',
      title: 'One More Time',
      artist: 'Daft Punk',
      duration: Duration(seconds: 320),
    ),
  ];

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    resolved.add(ref.sourceId);
    if (failingIds.contains(ref.sourceId)) {
      throw StateError('No playable stream for ${ref.sourceId}');
    }
    return Uri.parse('https://cdn.example/${ref.sourceId}.mp3');
  }
}

void main() {
  test(
    'resolvePlayable prefers progressive over HLS on every platform',
    () async {
      final dir = await Directory.systemTemp.createTemp('spacesound_sc_test');
      addTearDown(() => dir.delete(recursive: true));
      final store = ClientIdStore(directory: () async => dir);
      await store.write('d' * 32);

      final requested = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _Adapter((options) async {
          requested.add(options.uri.toString());
          if (options.uri.path == '/tracks/123') {
            return ResponseBody.fromString(
              jsonEncode({
                'id': 123,
                'title': 'One More Time',
                'duration': 320000,
                'policy': 'ALLOW',
                'streamable': true,
                'user': {'username': 'Daft Punk'},
                'media': {
                  'transcodings': [
                    {
                      'format': {'protocol': 'hls', 'mime_type': 'audio/mpeg'},
                      'preset': 'aac_160k',
                      'url': 'https://api-v2.soundcloud.com/media/hls-160k',
                    },
                    {
                      'format': {
                        'protocol': 'progressive',
                        'mime_type': 'audio/mpeg',
                      },
                      'preset': 'mp3_1_0',
                      'url': 'https://api-v2.soundcloud.com/media/progressive',
                    },
                  ],
                },
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (options.uri.path == '/media/progressive') {
            return ResponseBody.fromString(
              jsonEncode({'url': 'https://cdn.example/progressive.mp3'}),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          if (options.uri.path == '/media/hls-160k') {
            return ResponseBody.fromString(
              jsonEncode({'url': 'https://cdn.example/stream.m3u8'}),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });
      final client = SoundCloudClient(dio: dio, store: store);

      final uri = await client.resolvePlayable(
        const TrackRef(source: 'soundcloud', sourceId: '123'),
      );

      expect(uri.toString(), 'https://cdn.example/progressive.mp3');
      final mediaRequests = requested
          .where((url) => url.contains('/media/'))
          .toList();
      expect(mediaRequests, hasLength(1));
      expect(mediaRequests.single, contains('/media/progressive'));
    },
  );

  test(
    'SoundCloud match tries the next candidates when a stream fails',
    () async {
      final source = _FailFirstSource({'go-plus-top', 'go-plus-second'});
      final matcher = SoundCloudMatchSource(soundCloud: source);
      final uri = await matcher.resolveStream(
        const TrackRef(
          source: 'youtube',
          sourceId: 'yt-1',
          title: 'One More Time',
          artist: 'Daft Punk',
          duration: Duration(seconds: 320),
        ),
      );
      expect(uri.toString(), 'https://cdn.example/plain-third.mp3');
      expect(source.resolved, ['go-plus-top', 'go-plus-second', 'plain-third']);
    },
  );

  test('SoundCloud match resolves top 3 candidates in parallel', () async {
    final source = _DelayedSource(
      const [
        SourceTrack(
          source: 'soundcloud',
          id: 'dead-hls-1',
          title: 'One More Time',
          artist: 'Daft Punk',
          duration: Duration(seconds: 320),
        ),
        SourceTrack(
          source: 'soundcloud',
          id: 'dead-hls-2',
          title: 'One More Time',
          artist: 'Daft Punk',
          duration: Duration(seconds: 320),
        ),
        SourceTrack(
          source: 'soundcloud',
          id: 'good-progressive',
          title: 'One More Time',
          artist: 'Daft Punk',
          duration: Duration(seconds: 320),
        ),
      ],
      failingIds: {'dead-hls-1', 'dead-hls-2'},
    );
    final matcher = SoundCloudMatchSource(soundCloud: source);
    final stopwatch = Stopwatch()..start();
    final uri = await matcher.resolveStream(
      const TrackRef(
        source: 'youtube',
        sourceId: 'yt-1',
        title: 'One More Time',
        artist: 'Daft Punk',
        duration: Duration(seconds: 320),
      ),
    );
    stopwatch.stop();

    expect(uri.toString(), 'https://cf-media.sndcdn.com/good-progressive.mp3');
    expect(source.maxActive, 3);
    expect(stopwatch.elapsedMilliseconds, lessThan(220));
  });

  test(
    'SoundCloud falls back to a proxy mirror on a connection timeout',
    () async {
      final dir = await Directory.systemTemp.createTemp('spacesound_sc_test');
      addTearDown(() => dir.delete(recursive: true));
      final store = ClientIdStore(directory: () async => dir);
      await store.write('a' * 32);

      final requested = <RequestOptions>[];
      final dio = Dio()
        ..httpClientAdapter = _Adapter((options) async {
          requested.add(options);
          if (options.uri.host == 'api-v2.soundcloud.com') {
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.connectionTimeout,
            );
          }
          if (options.uri.host == 'proxy.example') {
            return ResponseBody.fromString(
              jsonEncode({
                'collection': [
                  {
                    'id': 7,
                    'title': 'One More Time',
                    'duration': 320000,
                    'policy': 'ALLOW',
                    'streamable': true,
                    'user': {'username': 'Daft Punk'},
                  },
                ],
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });
      final client = SoundCloudClient(
        dio: dio,
        store: store,
        loadMirrors: () async => [Uri.parse('https://proxy.example/?url=')],
      );

      final tracks = await client.searchTracks('daft punk', limit: 5);

      expect(tracks.map((track) => track.id), ['7']);
      expect(tracks.single.artist, 'Daft Punk');
      expect(requested, hasLength(2));
      final direct = requested.first;
      expect(direct.uri.host, 'api-v2.soundcloud.com');
      expect(direct.receiveTimeout, NetworkLimits.soundCloudReceiveTimeout);
      expect(direct.sendTimeout, NetworkLimits.soundCloudSendTimeout);
      final proxied = requested.last;
      expect(proxied.uri.host, 'proxy.example');
      expect(
        proxied.uri.query,
        contains(Uri.encodeComponent('https://api-v2.soundcloud.com/search')),
      );
      expect(proxied.headers['User-Agent'], NetworkLimits.browserUserAgent);
    },
  );

  test('SoundCloud mirror fallback tries the next mirror', () async {
    final dir = await Directory.systemTemp.createTemp('spacesound_sc_test');
    addTearDown(() => dir.delete(recursive: true));
    final store = ClientIdStore(directory: () async => dir);
    await store.write('b' * 32);

    final hosts = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _Adapter((options) async {
        hosts.add(options.uri.host);
        if (options.uri.host == 'api-v2.soundcloud.com' ||
            options.uri.host == 'dead-proxy.example') {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
          );
        }
        if (options.uri.host == 'good-proxy.example') {
          return ResponseBody.fromString(
            jsonEncode({'collection': <Object>[]}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString('', 404);
      });
    final client = SoundCloudClient(
      dio: dio,
      store: store,
      loadMirrors: () async => [
        Uri.parse('https://dead-proxy.example/?url='),
        Uri.parse('https://good-proxy.example/?url='),
      ],
    );

    final tracks = await client.searchTracks('daft punk', limit: 5);

    expect(tracks, isEmpty);
    expect(hosts, [
      'api-v2.soundcloud.com',
      'dead-proxy.example',
      'good-proxy.example',
    ]);
  });

  test('SoundCloud match tries at most two queries sequentially', () async {
    var calls = 0;
    final source = _ScriptedSource((query) async {
      calls++;
      if (calls == 1) return const <SourceTrack>[];
      return const [
        SourceTrack(
          source: 'soundcloud',
          id: 'sc-match',
          title: 'One More Time',
          artist: 'Daft Punk',
          duration: Duration(seconds: 320),
        ),
      ];
    });
    final matcher = SoundCloudMatchSource(soundCloud: source);
    final uri = await matcher.resolveStream(
      const TrackRef(
        source: 'youtube',
        sourceId: 'yt-1',
        title: 'One More Time',
        artist: 'Daft Punk',
        duration: Duration(seconds: 320),
      ),
    );

    expect(uri.toString(), 'https://cdn.example/sc-match.mp3');
    expect(source.queries, hasLength(2));
    expect(source.maxActive, 1);
  });

  test('SoundCloud match stops after the first successful query', () async {
    final source = _ScriptedSource((query) async {
      return const [
        SourceTrack(
          source: 'soundcloud',
          id: 'sc-first',
          title: 'One More Time',
          artist: 'Daft Punk',
          duration: Duration(seconds: 320),
        ),
      ];
    });
    final matcher = SoundCloudMatchSource(soundCloud: source);
    await matcher.resolveStream(
      const TrackRef(
        source: 'youtube',
        sourceId: 'yt-1',
        title: 'One More Time',
        artist: 'Daft Punk',
        duration: Duration(seconds: 320),
      ),
    );
    expect(source.queries, hasLength(1));
  });

  test('SoundCloud related and genre chart use native endpoints', () async {
    final dir = await Directory.systemTemp.createTemp('spacesound_sc_graph');
    addTearDown(() => dir.delete(recursive: true));
    final store = ClientIdStore(directory: () async => dir);
    await store.write('c' * 32);

    final requested = <Uri>[];
    Map<String, Object?> raw(int id, String title, {int duration = 205000}) => {
      'id': id,
      'title': title,
      'duration': duration,
      'policy': 'ALLOW',
      'streamable': true,
      'user': {'username': 'Artist $id'},
    };
    final dio = Dio()
      ..httpClientAdapter = _Adapter((options) async {
        requested.add(options.uri);
        if (options.uri.host != 'api-v2.soundcloud.com') {
          return ResponseBody.fromString('', 404);
        }
        if (options.uri.path == '/tracks/99/related') {
          return ResponseBody.fromString(
            jsonEncode({
              'collection': [
                raw(7, 'Related Track'),
                raw(8, 'Podcast Episode'),
                raw(9, 'Long Set', duration: 900000),
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (options.uri.path == '/charts') {
          return ResponseBody.fromString(
            jsonEncode({
              'collection': [
                {'track': raw(10, 'Chart Track')},
                {'track': raw(11, 'DJ Set', duration: 900000)},
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString('', 404);
      });
    final client = SoundCloudClient(dio: dio, store: store);

    final related = await client.fetchRelated('99', limit: 5);
    final chart = await client.fetchGenreChart('electronic', limit: 5);

    expect(related.map((track) => track.id), ['7']);
    expect(chart.map((track) => track.id), ['10']);
    final relatedUri = requested.firstWhere(
      (uri) => uri.path == '/tracks/99/related',
    );
    expect(relatedUri.queryParameters['limit'], '5');
    expect(relatedUri.queryParameters['client_id'], 'c' * 32);
    final chartUri = requested.firstWhere((uri) => uri.path == '/charts');
    expect(chartUri.queryParameters['kind'], 'trending');
    expect(chartUri.queryParameters['genre'], 'soundcloud:genres:electronic');
    expect(chartUri.queryParameters['limit'], '5');
  });
}
