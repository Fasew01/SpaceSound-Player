import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

Map<String, Object?> _playlistPanel(String id, String title) => {
  'playlistPanelVideoRenderer': {
    'videoId': id,
    'title': {
      'runs': [
        {'text': title},
      ],
    },
    'longBylineText': {
      'runs': [
        {'text': 'Artist - Album'},
      ],
    },
    'lengthText': {'simpleText': '3:10'},
  },
};

Map<String, Object?> _responsive(String id, String title) => {
  'musicResponsiveListItemRenderer': {
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {'text': title},
            ],
          },
        },
      },
      {
        'musicResponsiveListItemFlexColumnRenderer': {
          'text': {
            'runs': [
              {'text': 'Artist • Album'},
            ],
          },
        },
      },
    ],
    'navigationEndpoint': {
      'watchEndpoint': {'videoId': id},
    },
    'musicVideoType': 'MUSIC_VIDEO_TYPE_ATV',
  },
};

void main() {
  test('YouTube Music related follows browseId targets from next', () async {
    final adapter = _Adapter((options) {
      if (options.uri.path.endsWith('/next')) {
        return _json({
          'playlistPanel': [
            _playlistPanel('next1', 'Next Track'),
            _playlistPanel('next2', 'Second Next'),
          ],
          'contents': [
            {
              'musicShelfRenderer': {
                'moreContentButton': {
                  'buttonRenderer': {
                    'navigationEndpoint': {
                      'browseEndpoint': {'browseId': 'MPTR_related'},
                    },
                  },
                },
              },
            },
          ],
        });
      }
      if (options.uri.path.endsWith('/browse')) {
        return _json({
          'contents': [
            _responsive('rel1', 'Related Track'),
            _responsive('rel2', 'Related Track 2'),
          ],
        });
      }
      return _json({});
    });
    final source = YouTubeMusicSource(
      dio: Dio()..httpClientAdapter = adapter,
      region: 'US',
    );

    final tracks = await source.fetchRelated('seedVideo');

    expect(tracks.map((track) => track.id), ['next1', 'next2', 'rel1', 'rel2']);
    final next = adapter.requests.firstWhere(
      (request) => request.uri.path.endsWith('/next'),
    );
    final nextBody = next.data as Map<String, dynamic>;
    expect(nextBody['videoId'], 'seedVideo');
    expect(nextBody['playlistId'], 'RDAMVMseedVideo');
    final browse = adapter.requests.firstWhere(
      (request) => request.uri.path.endsWith('/browse'),
    );
    final browseBody = browse.data as Map<String, dynamic>;
    expect(browseBody['browseId'], 'MPTR_related');
  });
}
