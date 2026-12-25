import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/library/domain/playlist_import.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/client_id_store.dart';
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

final class _HeaderAdapter implements HttpClientAdapter {
  _HeaderAdapter(this.handle);

  final ({int status, String body, Map<String, List<String>>? headers})
  Function(RequestOptions options)
  handle;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final response = handle(options);
    return ResponseBody.fromString(
      response.body,
      response.status,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        ...?response.headers,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final class _FailingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionTimeout,
    );
  }

  @override
  void close({bool force = false}) {}
}

final class _RouteAdapter implements HttpClientAdapter {
  _RouteAdapter(this.handle);

  final ({int status, String body}) Function(RequestOptions options) handle;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final response = handle(options);
    final json = response.status == 200;
    return ResponseBody.fromString(
      response.body,
      response.status,
      headers: {
        Headers.contentTypeHeader: [
          json
              ? 'application/json; charset=utf-8'
              : 'text/plain; charset=utf-8',
        ],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _scTrack(int id, String title, String artist) => {
  'id': id,
  'title': title,
  'duration': 180000,
  'streamable': true,
  'user': {'username': artist},
  'media': {'transcodings': []},
};

Future<SoundCloudClient> _apiSoundCloud(Dio dio) async {
  final dir = await Directory.systemTemp.createTemp('spacesound-sc-id-');
  addTearDown(() => dir.delete(recursive: true));
  final store = ClientIdStore(directory: () async => dir);
  await store.write('a' * 32);
  return SoundCloudClient(dio: dio, store: store);
}

final class _ListSource implements MusicSource {
  _ListSource(this.hits);

  final List<SourceTrack> hits;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => hits;

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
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
        expect(options.uri.host, 'www.youtube.com');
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
        expect(options.uri.path, contains('playlist/abc123'));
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
    // The page carries ids only; the titles come from the JSON API.
    final preload = {
      'uid': 42,
      'kind': 1004,
      'playlistUuid': '0f4c1a2b-1111-2222-3333-444455556666',
      'title': 'Моя подборка',
      'trackCount': 1,
      'tracks': [
        {'originalIndex': 0, 'id': 1},
      ],
    };
    final escaped = jsonEncode(
      jsonEncode({'preloadedPlaylistByUuid': preload}),
    );
    final html =
        '<html><script>self.__next_f.push([1,$escaped])</script></html>';
    final apiUrls = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _RouteAdapter((options) {
        final uri = options.uri;
        if (uri.host == 'api.music.yandex.ru') {
          apiUrls.add(uri.toString());
          if (uri.path.startsWith('/users/')) {
            return (status: 404, body: '');
          }
          return (
            status: 200,
            body: jsonEncode({
              'title': 'Моя подборка',
              'tracks': [
                {
                  'track': {
                    'title': 'Song C',
                    'durationMs': 190000,
                    'artists': [
                      {'name': 'Artist C'},
                    ],
                  },
                },
              ],
            }),
          );
        }
        return (status: 200, body: html);
      });
    final service = _service(dio, {'Artist C Song C': _trackC});
    final imported = await service.importUrl(
      'https://music.yandex.ru/users/someone/playlists/42',
    );
    expect(imported.name, 'Yandex Music - Моя подборка');
    expect(imported.tracks.single.id, 'c');
    expect(
      apiUrls.last,
      'https://api.music.yandex.ru/playlist/'
      '0f4c1a2b-1111-2222-3333-444455556666?richTracks=true',
    );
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

  test(
    'imports a SoundCloud profile via API v2 with a query/utm link',
    () async {
      final calls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _RouteAdapter((options) {
          final uri = options.uri;
          calls.add(uri.toString());
          if (uri.host == 'api-v2.soundcloud.com') {
            if (uri.path == '/resolve') {
              final target = uri.queryParameters['url'] ?? '';
              if (target.contains('?')) {
                return (status: 400, body: '');
              }
              return (
                status: 200,
                body: jsonEncode({
                  'kind': 'user',
                  'id': 4242,
                  'username': 'DJ Test',
                }),
              );
            }
            if (uri.path == '/users/4242/tracks') {
              return (
                status: 200,
                body: jsonEncode({
                  'collection': [
                    _scTrack(1001, 'One', 'DJ Test'),
                    _scTrack(1002, 'Two', 'DJ Test'),
                  ],
                }),
              );
            }
          }
          if (uri.host == 'soundcloud.com') {
            return (status: 200, body: '<html></html>');
          }
          return (status: 404, body: '');
        });
      final client = await _apiSoundCloud(dio);
      final service = _service(dio, const {}, soundCloud: client);
      final imported = await service.importUrl(
        'https://soundcloud.com/dj-test?utm_source=share&si=abc',
      );
      expect(imported.name, 'SoundCloud - DJ Test');
      expect(imported.tracks.map((t) => t.id), ['1001', '1002']);
      expect(calls.any((call) => call.contains('/users/4242/tracks')), isTrue);
    },
  );

  test('SoundCloud set hydrates numeric track stubs in one batch', () async {
    final calls = <Uri>[];
    final dio = Dio()
      ..httpClientAdapter = _RouteAdapter((options) {
        final uri = options.uri;
        calls.add(uri);
        if (uri.host == 'api-v2.soundcloud.com' && uri.path == '/resolve') {
          return (status: 404, body: '');
        }
        if (uri.host == 'api-v2.soundcloud.com' && uri.path == '/tracks') {
          return (
            status: 200,
            body: jsonEncode([
              _scTrack(201, 'First', 'Artist A'),
              _scTrack(202, 'Second', 'Artist B'),
            ]),
          );
        }
        if (uri.host == 'soundcloud.com') {
          final hydration = [
            {
              'hydratable': 'playlist',
              'data': {
                'title': 'Night Set',
                'tracks': [201, 202],
              },
            },
          ];
          return (
            status: 200,
            body:
                '<html><script>window.__sc_hydration = '
                '${jsonEncode(hydration)};</script></html>',
          );
        }
        return (status: 404, body: '');
      });
    final client = await _apiSoundCloud(dio);
    final service = _service(dio, const {}, soundCloud: client);
    final imported = await service.importUrl(
      'https://soundcloud.com/artist/sets/night-set',
    );
    expect(imported.name, 'SoundCloud - Night Set');
    expect(imported.tracks.map((t) => t.id), ['201', '202']);
    final batch = calls.where((uri) => uri.path == '/tracks').toList();
    expect(batch, hasLength(1));
    expect(batch.single.queryParameters['ids'], '201,202');
    expect(batch.single.queryParameters['client_id'], isNotEmpty);
  });

  test(
    'SoundCloud profile without tracks fails instead of empty list',
    () async {
      final dio = Dio()
        ..httpClientAdapter = _RouteAdapter((options) {
          final uri = options.uri;
          if (uri.host == 'api-v2.soundcloud.com' && uri.path == '/resolve') {
            return (
              status: 200,
              body: jsonEncode({'kind': 'user', 'id': 77, 'username': 'Empty'}),
            );
          }
          if (uri.host == 'api-v2.soundcloud.com' &&
              uri.path == '/users/77/tracks') {
            return (status: 200, body: jsonEncode({'collection': []}));
          }
          return (status: 404, body: '');
        });
      final client = await _apiSoundCloud(dio);
      final service = _service(dio, const {}, soundCloud: client);
      await expectLater(
        service.importUrl('https://soundcloud.com/empty'),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('parses the new Yandex playlists/lk.<uuid> link via the API', () async {
    final apiUrls = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _RouteAdapter((options) {
        final uri = options.uri;
        if (uri.host == 'api.music.yandex.ru') {
          apiUrls.add(uri.toString());
          return (
            status: 200,
            body: jsonEncode({
              'title': 'Ночной поток',
              'trackCount': 1,
              'tracks': [
                {
                  'track': {
                    'title': 'Song C',
                    'durationMs': 190000,
                    'artists': [
                      {'name': 'Artist C'},
                    ],
                  },
                },
              ],
            }),
          );
        }
        return (status: 404, body: '');
      });
    final service = _service(dio, {'Artist C Song C': _trackC});
    final imported = await service.importUrl(
      'https://music.yandex.ru/playlists/'
      'lk.0f4c1a2b-1111-2222-3333-444455556666',
    );
    expect(imported.name, 'Yandex Music - Ночной поток');
    expect(imported.tracks.single.id, 'c');
    // The `lk.` prefix is part of the uuid and must reach the API.
    expect(
      apiUrls.single,
      'https://api.music.yandex.ru/playlist/'
      'lk.0f4c1a2b-1111-2222-3333-444455556666?richTracks=true',
    );
  });

  test('YouTube watch?v&list falls back to Music with consent headers and cleans tags', () async {
    final seenHosts = <String>[];
    final seenCookies = <String?>[];
    final initialData = {
      'metadata': {
        'playlistMetadataRenderer': {'title': 'Night Drive - YouTube Music'},
      },
      'contents': [
        {
          'playlistVideoRenderer': {
            'title': {
              'runs': [
                {'text': 'Song C (Official Video)'},
              ],
            },
            'longBylineText': {
              'runs': [
                {'text': 'Artist C - Topic'},
              ],
            },
          },
        },
      ],
    };
    final html =
        '<html><script>var ytInitialData = ${jsonEncode(initialData)};'
        '</script></html>';
    final dio = Dio()
      ..httpClientAdapter = _PageAdapter((options) {
        // The inner API answers with an HTML error here, so the importer
        // falls back to the playlist pages.
        if (options.method != 'GET') {
          return '<html><body>error</body></html>';
        }
        seenHosts.add(options.uri.host);
        seenCookies.add(options.headers['Cookie']?.toString());
        // The primary www host returns a consent interstitial without
        // playlist data; the importer falls back to music.youtube.com.
        return options.uri.host == 'www.youtube.com'
            ? '<html><body>Before you continue</body></html>'
            : html;
      });
    final service = _service(dio, {'Artist C Song C': _trackC});
    final imported = await service.importUrl(
      'https://www.youtube.com/watch?v=abc&list=PL123&index=2',
    );

    expect(seenHosts, ['www.youtube.com', 'music.youtube.com']);
    expect(
      seenCookies.every((cookie) => cookie?.contains('CONSENT=') == true),
      isTrue,
    );
    expect(imported.name, 'YouTube Music - Night Drive');
    expect(imported.tracks.single.id, 'c');
  });

  test('Yandex captcha produces a typed safe error, not a bypass', () async {
    final dio = Dio()
      ..httpClientAdapter = _RouteAdapter((options) {
        final uri = options.uri;
        if (uri.host == 'api.music.yandex.ru') {
          return (status: 403, body: jsonEncode({'error': 'captcha'}));
        }
        if (uri.host == 'music.yandex.ru') {
          return (status: 200, body: '<html>showcaptcha</html>');
        }
        return (status: 404, body: '');
      });
    final service = _service(dio, const {});
    await expectLater(
      service.importUrl(
        'https://music.yandex.ru/playlists/'
        '0f4c1a2b-1111-2222-3333-444455556666',
      ),
      throwsA(isA<YandexCaptchaException>()),
    );
  });

  test('text import ranks exact artist and cover above lookalikes', () async {
    const hits = [
      SourceTrack(
        source: 'youtube',
        id: 'wrong_artist',
        title: 'Song A',
        artist: 'Cover Band',
        artworkUrl: 'https://img.test/wrong.jpg',
        playCount: 9000000,
      ),
      SourceTrack(
        source: 'youtube',
        id: 'no_cover',
        title: 'Song A',
        artist: 'Artist A',
        playCount: 10,
      ),
      SourceTrack(
        source: 'youtube',
        id: 'with_cover',
        title: 'Song A',
        artist: 'Artist A',
        artworkUrl: 'https://img.test/cover.jpg',
        playCount: 10,
      ),
    ];
    final dio = Dio()..httpClientAdapter = _PageAdapter((_) => '');
    final service = PlaylistImportService(
      dio: dio,
      soundCloud: SoundCloudClient(dio: dio),
      sources: [_ListSource(hits)],
    );
    final imported = await service.importText(
      'Artist A - Song A',
      fallbackName: 'List',
    );
    expect(imported.tracks.single.id, 'with_cover');
  });

  test(
    'text import pushes reuploads down unless the line asks for an edit',
    () async {
      const official = SourceTrack(
        source: 'youtube',
        id: 'official',
        title: 'Song A',
        artist: 'Artist A',
        isOfficial: true,
      );
      const reupload = SourceTrack(
        source: 'youtube',
        id: 'reupload',
        title: 'Song A (Slowed + Reverb)',
        artist: 'Artist A',
        artworkUrl: 'https://img.test/cover.jpg',
        playCount: 1000000,
      );
      final dio = Dio()..httpClientAdapter = _PageAdapter((_) => '');
      final service = PlaylistImportService(
        dio: dio,
        soundCloud: SoundCloudClient(dio: dio),
        sources: [
          _ListSource(const [reupload, official]),
        ],
      );

      final normal = await service.importText(
        'Artist A - Song A',
        fallbackName: 'List',
      );
      expect(normal.tracks.single.id, 'official');

      final edited = await service.importText(
        'Artist A - Song A (Slowed + Reverb)',
        fallbackName: 'List',
      );
      expect(edited.tracks.single.id, 'reupload');
    },
  );

  test('writes every import step to the diagnostics log', () async {
    final lines = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _RouteAdapter(
        (options) => (status: 200, body: '<html></html>'),
      );
    final service = PlaylistImportService(
      dio: dio,
      soundCloud: SoundCloudClient(dio: dio),
      sources: const [],
      log: lines.add,
      proxyEnabled: true,
    );

    await expectLater(
      service.importUrl('https://open.spotify.com/playlist/abc123'),
      throwsA(isA<StateError>()),
    );

    expect(lines.first, contains('kind=spotify'));
    expect(lines.first, contains('proxy=true'));
    expect(lines.first, contains('spotify.com/playlist/abc123'));
    expect(
      lines.any((line) => line.contains('spotify page')),
      isTrue,
      reason: lines.join('\n'),
    );
    expect(
      lines.any((line) => line.contains('no __NEXT_DATA__')),
      isTrue,
      reason: lines.join('\n'),
    );
    expect(
      lines.any((line) => line.contains('failed kind=spotify')),
      isTrue,
      reason: lines.join('\n'),
    );
  });

  group('playlist links', () {
    test('reads the YouTube list id from every link format', () {
      const urls = [
        'https://www.youtube.com/watch?v=abc&list=PL123&index=2',
        'https://music.youtube.com/playlist?list=PL123',
        'https://youtube.com/playlist?list=PL123',
        'https://youtu.be/abc?list=PL123',
        'youtube.com/watch?v=abc&list=PL123',
      ];
      for (final url in urls) {
        final uri = Uri.parse(url.startsWith('http') ? url : 'https://$url');
        expect(PlaylistImportService.youtubeListId(uri), 'PL123', reason: url);
      }
      expect(
        PlaylistImportService.youtubeListId(
          Uri.parse('https://www.youtube.com/watch?v=abc'),
        ),
        isNull,
      );
    });

    test('reads a VK playlist reference from a link', () {
      expect(
        PlaylistImportService.vkPlaylistRef(
          Uri.parse('https://vk.com/music/playlist/-123_45_abcDEF'),
        ),
        '-123_45_abcDEF',
      );
      expect(
        PlaylistImportService.vkPlaylistRef(
          Uri.parse('https://vk.ru/music/playlist/-123_45'),
        ),
        '-123_45',
      );
      expect(
        PlaylistImportService.vkPlaylistRef(
          Uri.parse('https://vk.com/audio?act=audio_playlist-7_8_hash'),
        ),
        '-7_8_hash',
      );
    });

    test('YouTube inner API answer wins over the page HTML', () async {
      RequestOptions? apiRequest;
      final dio = Dio()
        ..httpClientAdapter = _RouteAdapter((options) {
          if (options.uri.path.startsWith('/youtubei/v1/browse')) {
            apiRequest = options;
            return (
              status: 200,
              body: jsonEncode({
                'metadata': {
                  'playlistMetadataRenderer': {'title': 'Night Mix'},
                },
                'contents': {
                  'playlistVideoRenderer': {
                    'title': {
                      'runs': [
                        {'text': 'Song C (Official Video)'},
                      ],
                    },
                    'shortBylineText': {
                      'runs': [
                        {'text': 'Artist C - Topic'},
                      ],
                    },
                    'lengthText': {'simpleText': '3:10'},
                  },
                },
              }),
            );
          }
          return (status: 404, body: '');
        });
      final service = _service(dio, {'Artist C Song C': _trackC});

      final imported = await service.importUrl(
        'https://music.youtube.com/playlist?list=PL123',
      );

      expect(apiRequest, isNotNull);
      expect(apiRequest!.method, 'POST');
      final body = apiRequest!.data.toString();
      expect(body, contains('"browseId":"VLPL123"'));
      expect(body, contains('"clientName":"WEB"'));
      expect(body, contains('"clientVersion":"2.20241201.01.00"'));
      final headers = apiRequest!.headers;
      expect(headers['Cookie'].toString(), contains('CONSENT=YES+cb'));
      expect(headers['User-Agent'].toString(), contains('Mozilla'));
      expect(imported.name, 'YouTube Music - Night Mix');
      expect(imported.tracks.single.id, 'c');
    });

    test('YouTube inner API reads the current lockupViewModel rows', () async {
      final dio = Dio()
        ..httpClientAdapter = _RouteAdapter((options) {
          if (options.uri.path.startsWith('/youtubei/v1/browse')) {
            return (
              status: 200,
              body: jsonEncode({
                'metadata': {
                  'playlistMetadataRenderer': {'title': 'Popular Music Videos'},
                },
                'contents': [
                  {
                    'lockupViewModel': {
                      'contentId': 'fOT0BUpITw8',
                      'contentImage': {
                        'thumbnailViewModel': {
                          'overlays': [
                            {
                              'thumbnailBottomOverlayViewModel': {
                                'badges': [
                                  {
                                    'thumbnailBadgeViewModel': {'text': '3:10'},
                                  },
                                ],
                              },
                            },
                          ],
                        },
                      },
                      'metadata': {
                        'lockupMetadataViewModel': {
                          'title': {
                            'content': 'Song C (Official Video) - Artist C',
                          },
                          'metadata': {
                            'contentMetadataViewModel': {
                              'metadataRows': [
                                {
                                  'metadataParts': [
                                    {
                                      'text': {'content': 'Artist C'},
                                    },
                                  ],
                                },
                              ],
                            },
                          },
                        },
                      },
                    },
                  },
                ],
              }),
            );
          }
          return (status: 404, body: '');
        });
      final service = _service(dio, {'Artist C Song C': _trackC});

      final imported = await service.importUrl(
        'https://www.youtube.com/playlist?list=PL123',
      );

      expect(imported.name, 'YouTube Music - Popular Music Videos');
      expect(imported.tracks.single.id, 'c');
    });

    test('Yandex warms the session up and sends its cookies', () async {
      final handlerCookies = <String?>[];
      final dio = Dio()
        ..httpClientAdapter = _HeaderAdapter((options) {
          final uri = options.uri;
          if (uri.host == 'yandex.ru' &&
              (uri.path.isEmpty || uri.path == '/')) {
            return (
              status: 200,
              body: '<html>main page</html>',
              headers: {
                'set-cookie': [
                  'Session_id=abc123; Path=/; Domain=.yandex.ru',
                  '_yasc=xyz; Path=/',
                ],
              },
            );
          }
          if (uri.host == 'api.music.yandex.ru') {
            handlerCookies.add(options.headers['Cookie']?.toString());
            return (
              status: 200,
              body: jsonEncode({
                'uid': 42,
                'kind': 42,
                'playlistUuid': 'b938363e-0000-4000-8000-000000000000',
                'title': 'Утро',
                'trackCount': 1,
                'tracks': [
                  {
                    'track': {
                      'id': '1',
                      'title': 'Song C',
                      'durationMs': 190000,
                      'artists': [
                        {'name': 'Artist C'},
                      ],
                    },
                  },
                ],
              }),
              headers: null,
            );
          }
          return (status: 200, body: '<html></html>', headers: null);
        });
      final service = _service(dio, {'Artist C Song C': _trackC});

      final imported = await service.importUrl(
        'https://music.yandex.ru/users/someone/playlists/42',
      );

      expect(imported.name, 'Yandex Music - Утро');
      expect(handlerCookies, isNotEmpty);
      expect(handlerCookies.first, contains('Session_id=abc123'));
    });

    test('Yandex HTML instead of JSON becomes a captcha error', () async {
      final urls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _RouteAdapter((options) {
          urls.add(options.uri.toString());
          if (options.uri.host == 'api.music.yandex.ru') {
            return (
              status: 200,
              body: '<html>showcaptcha passport.yandex.ru</html>',
            );
          }
          return (status: 200, body: '<html></html>');
        });
      final service = _service(dio, const {});

      await expectLater(
        service.importUrl('https://music.yandex.ru/users/someone/playlists/42'),
        throwsA(isA<YandexCaptchaException>()),
      );
      expect(
        urls,
        contains(
          'https://api.music.yandex.ru/users/someone/playlists/42'
          '?richTracks=true',
        ),
      );
    });

    test('Yandex reads rich tracks of the current JSON API', () async {
      final urls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _RouteAdapter((options) {
          urls.add(options.uri.toString());
          if (options.uri.host == 'api.music.yandex.ru') {
            return (
              status: 200,
              body: jsonEncode({
                'owner': {'uid': 414787002, 'login': 'yamusic-top'},
                'uid': 414787002,
                'kind': 1076,
                'playlistUuid': 'ch.448df3eb-daee-408a-a60a-252259db2f3b',
                'title': 'Чарт',
                'trackCount': 1,
                'tracks': [
                  {
                    'originalIndex': 0,
                    'id': 159811486,
                    'track': {
                      'id': '159811486',
                      'title': 'Song C',
                      'durationMs': 190000,
                      'artists': [
                        {'id': 3892062, 'name': 'Artist C'},
                      ],
                      'albums': [
                        {'id': 39688866, 'title': 'Some Album'},
                      ],
                    },
                  },
                ],
              }),
            );
          }
          return (status: 200, body: '<html></html>');
        });
      final service = _service(dio, {'Artist C Song C': _trackC});

      final imported = await service.importUrl(
        'https://music.yandex.ru/playlists/'
        'ch.448df3eb-daee-408a-a60a-252259db2f3b',
      );

      expect(imported.name, 'Yandex Music - Чарт');
      expect(imported.tracks.single.id, 'c');
      // The uuid keeps the `ch.` prefix, the album is not taken as a track.
      expect(
        urls,
        contains(
          'https://api.music.yandex.ru/playlist/'
          'ch.448df3eb-daee-408a-a60a-252259db2f3b?richTracks=true',
        ),
      );
    });

    test('Yandex gets owner and kind from the page preload', () async {
      final preload = {
        'owner': {'uid': 42, 'login': 'someone'},
        'uid': 42,
        'kind': 1004,
        'playlistUuid': 'b938363e-0000-4000-8000-000000000000',
        'title': 'Утро',
        'trackCount': 1,
        'tracks': [
          {'originalIndex': 0, 'id': 159811486},
        ],
      };
      final payload = jsonEncode({
        'playlistUuid': 'b938363e-0000-4000-8000-000000000000',
        'preloadedPlaylistByUuid': preload,
      });
      final escaped = jsonEncode(payload);
      final html =
          '<html><body><script>self.__next_f.push([1,$escaped])'
          '</script></body></html>';
      final urls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _RouteAdapter((options) {
          urls.add(options.uri.toString());
          if (options.uri.host == 'api.music.yandex.ru') {
            if (options.uri.path.startsWith('/playlist/')) {
              // A shared link has no owner, so the uuid call comes first.
              return (
                status: 200,
                body: jsonEncode({
                  'uid': 42,
                  'kind': 1004,
                  'title': 'Утро',
                  'tracks': [
                    {
                      'track': {
                        'title': 'Song C',
                        'durationMs': 190000,
                        'artists': [
                          {'name': 'Artist C'},
                        ],
                      },
                    },
                  ],
                }),
              );
            }
            return (status: 200, body: jsonEncode(preload));
          }
          return (status: 200, body: html);
        });
      final service = _service(dio, {'Artist C Song C': _trackC});

      final imported = await service.importUrl(
        'https://music.yandex.ru/users/someone/playlists/1004',
      );

      expect(imported.name, 'Yandex Music - Утро');
      expect(imported.tracks.single.id, 'c');
    });

    test('Spotify reads the defaultData entity shape', () async {
      final nextData = {
        'props': {
          'pageProps': {
            'state': {
              'data': {
                'defaultData': {
                  'entity': {
                    'name': 'Night Drive',
                    'trackList': [
                      {
                        'title': 'Song C',
                        'subtitle': 'Artist C',
                        'duration': 190000,
                      },
                    ],
                  },
                },
              },
            },
          },
        },
      };
      final html =
          '<script id="__NEXT_DATA__" type="application/json">'
          '${jsonEncode(nextData)}</script>';
      final paths = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _PageAdapter((options) {
          paths.add(options.uri.path);
          return html;
        });
      final service = _service(dio, {'Artist C Song C': _trackC});

      final imported = await service.importUrl(
        'https://open.spotify.com/playlist/abc123',
      );

      expect(imported.name, 'Spotify - Night Drive');
      expect(imported.tracks.single.id, 'c');
      // The v1.7.0 embed page answers first, the normal page is a fallback.
      expect(paths.first, '/embed/playlist/abc123');
    });

    test('Spotify network failure asks for a proxy', () async {
      final dio = Dio()..httpClientAdapter = _FailingAdapter();
      final service = _service(dio, const {});

      await expectLater(
        service.importUrl('https://open.spotify.com/playlist/abc123'),
        throwsA(isA<SpotifyProxyException>()),
      );
    });

    test('parses VK audio rows from the mobile page', () async {
      final audio = jsonEncode(<Object>[101, -7, 'Artist C', 'Song C', 190]);
      final escaped = audio.replaceAll('"', '&quot;');
      final html =
          '<html><head><meta property="og:title" content="My Mix"></head>'
          '<body>'
          '<div class="audio_row" data-audio="$escaped"></div>'
          '</body></html>';
      final urls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _PageAdapter((options) {
          urls.add(options.uri.toString());
          return html;
        });
      final service = _service(dio, {'Artist C Song C': _trackC});

      final imported = await service.importUrl(
        'https://vk.ru/music/playlist/-7_8_abc',
      );

      expect(imported.name, 'VK - My Mix');
      expect(imported.tracks.single.id, 'c');
      expect(urls.first, contains('audio_playlist-7_8_abc'));
    });

    test('VK login page becomes a safe private-playlist error', () async {
      final dio = Dio()
        ..httpClientAdapter = _PageAdapter(
          (_) => '<html><body>Войти ВКонтакте</body></html>',
        );
      final service = _service(dio, const {});

      await expectLater(
        service.importUrl('https://vk.com/music/playlist/-7_8_abc'),
        throwsA(isA<VkPrivatePlaylistException>()),
      );
    });
  });
}
