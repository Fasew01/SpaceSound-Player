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

void main() {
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
}
