import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/library/domain/playlist_import.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';

final class _PageAdapter implements HttpClientAdapter {
  _PageAdapter(this.body);

  final String Function(RequestOptions options) body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      body(options),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final class _SearchSource implements MusicSource {
  _SearchSource(this.byQuery);

  final Map<String, SourceTrack> byQuery;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final hit = byQuery[query];
    return hit == null ? const <SourceTrack>[] : [hit];
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
}

const _trackA = SourceTrack(
  source: 'youtube',
  id: 'a',
  title: 'Song A',
  artist: 'Artist A',
  duration: Duration(seconds: 200),
);

const _trackB = SourceTrack(
  source: 'youtube',
  id: 'b',
  title: 'Song B',
  artist: 'Artist B',
  duration: Duration(seconds: 210),
);

const _trackC = SourceTrack(
  source: 'soundcloud',
  id: 'c',
  title: 'Song C',
  artist: 'Artist C',
  duration: Duration(seconds: 190),
);

PlaylistImportService _service(
  Dio dio,
  Map<String, SourceTrack> queries, {
  SoundCloudClient? soundCloud,
}) {
  return PlaylistImportService(
    dio: dio,
    soundCloud: soundCloud ?? SoundCloudClient(dio: dio),
    sources: [_SearchSource(queries)],
  );
}

void main() {
  test('imports a pasted Artist - Title list with progress', () async {
    final dio = Dio()..httpClientAdapter = _PageAdapter((_) => '');
    final service = _service(dio, {
      'Artist A Song A': _trackA,
      'Artist B Song B': _trackB,
    });
    final progress = <String>[];
    final imported = await service.importText(
      'Artist A - Song A\nArtist B - Song B\n',
      fallbackName: 'My list',
      onProgress: (done, total) => progress.add('$done/$total'),
    );
    expect(imported.name, 'My list');
    expect(imported.tracks.map((t) => t.id), ['a', 'b']);
    expect(progress, ['0/2', '1/2', '2/2']);
  });

  test('parses a YouTube Music playlist and resolves tracks', () async {
    final initialData = {
      'metadata': {
        'playlistMetadataRenderer': {'title': 'Новогодний вайб'},
      },
      'contents': {
        'twoColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'musicPlaylistShelfRenderer': {
                          'contents': [
                            {
                              'playlistVideoRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Song A'},
                                  ],
                                },
                                'longBylineText': {
                                  'runs': [
                                    {'text': 'Artist A'},
                                  ],
                                },
                              },
                            },
                            {
                              'playlistVideoRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Song B'},
                                  ],
                                },
                                'shortBylineText': {
                                  'runs': [
                                    {'text': 'Artist B'},
                                  ],
                                },
                              },
                            },
                          ],
                        },
                      },
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    };
    final html =
        '<script>var ytInitialData = ${jsonEncode(initialData)};</script>';
    final dio = Dio()
      ..httpClientAdapter = _PageAdapter((options) {
        expect(options.uri.host, 'music.youtube.com');
        expect(options.uri.queryParameters['list'], 'PL123');
        return html;
      });
    final service = _service(dio, {
      'Artist A Song A': _trackA,
      'Artist B Song B': _trackB,
    });
    final imported = await service.importUrl(
      'https://music.youtube.com/playlist?list=PL123',
    );
    expect(imported.name, 'YouTube Music - Новогодний вайб');
    expect(imported.tracks.map((t) => t.id), ['a', 'b']);
  });

  test('parses a Spotify embed playlist and resolves tracks', () async {
    final nextData = {
      'props': {
        'pageProps': {
          'state': {
            'data': {
              'entity': {
                'name': 'Night Drive',
                'trackList': [
                  {'title': 'Song C', 'subtitle': 'Artist C'},
                ],
              },
            },
          },
        },
      },
    };
    final html =
        '<script id="__NEXT_DATA__" type="application/json">'
        '${jsonEncode(nextData)}</script>';
    final dio = Dio()
      ..httpClientAdapter = _PageAdapter((options) {
        expect(options.uri.path, contains('/embed/playlist/abc123'));
        return html;
      });
    final service = _service(dio, {'Artist C Song C': _trackC});
    final imported = await service.importUrl(
      'https://open.spotify.com/playlist/abc123',
    );
    expect(imported.name, 'Spotify - Night Drive');
    expect(imported.tracks.single.id, 'c');
  });

  test('parses a Yandex Music playlist and resolves tracks', () async {
    final state = {
      'playlist': {
        'title': 'Моя подборка',
        'kind': 'playlist',
        'tracks': [
          {
            'id': 1,
            'title': 'Song C',
            'artists': [
              {'name': 'Artist C'},
            ],
          },
        ],
      },
    };
    final html =
        '<html><script>window.__INITIAL_STATE__ = ${jsonEncode(state)};'
        '</script></html>';
    final dio = Dio()
      ..httpClientAdapter = _PageAdapter((options) {
        expect(options.uri.host, 'music.yandex.ru');
        return html;
      });
    final service = _service(dio, {'Artist C Song C': _trackC});
    final imported = await service.importUrl(
      'https://music.yandex.ru/users/someone/playlists/42',
    );
    expect(imported.name, 'Yandex Music - Моя подборка');
    expect(imported.tracks.single.id, 'c');
  });

  test('resolves a SoundCloud playlist via hydration fallback', () async {
    const hydration = [
      {
        'hydratable': 'playlist',
        'data': {
          'title': 'Выходной плейлист',
          'tracks': [
            {
              'id': 777,
              'title': 'Тёплый вечер',
              'duration': 180000,
              'artwork_url': 'https://img.example/a.jpg',
              'user': {'username': 'Исполнитель'},
            },
          ],
        },
      },
    ];
    final html =
        '<html><script>window.__sc_hydration = ${jsonEncode(hydration)};'
        '</script></html>';
    final dio = Dio()..httpClientAdapter = _PageAdapter((_) => html);
    final soundCloud = SoundCloudClient(dio: dio);
    final service = _service(dio, const {}, soundCloud: soundCloud);
    final imported = await service.importUrl(
      'https://soundcloud.com/artist/sets/foo',
    );
    expect(imported.name, 'SoundCloud - Выходной плейлист');
    expect(imported.tracks.single.id, '777');
    expect(imported.tracks.single.artist, 'Исполнитель');
  });
}
