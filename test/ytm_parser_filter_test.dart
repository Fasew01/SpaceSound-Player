import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

Map<String, dynamic> _responsive({
  required String id,
  required String title,
  required String subtitle,
  String? videoType,
}) => {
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
              {'text': subtitle},
            ],
          },
        },
      },
    ],
    'navigationEndpoint': {
      'watchEndpoint': {'videoId': id},
    },
    'musicVideoType': ?videoType,
  },
};

Map<String, dynamic> _playlistPanel({
  required String id,
  required String title,
  required String byline,
}) => {
  'playlistPanelVideoRenderer': {
    'videoId': id,
    'title': {
      'runs': [
        {'text': title},
      ],
    },
    'longBylineText': {
      'runs': [
        {'text': byline},
      ],
    },
    'lengthText': {'simpleText': '3:10'},
  },
};

void main() {
  test('marks ATV and Songs results as official', () {
    final tracks = YtMusicParser.parseTracks({
      'contents': [
        _responsive(
          id: 'atv1',
          title: 'Седая ночь',
          subtitle: 'Ласковый Май • Седая ночь',
          videoType: 'MUSIC_VIDEO_TYPE_ATV',
        ),
        _responsive(id: 'song1', title: 'Риски', subtitle: 'Дора • Song'),
      ],
    });
    expect(tracks.map((track) => track.id), ['atv1', 'song1']);
    expect(tracks.every((track) => track.isOfficial), isTrue);
  });

  test('drops podcast episodes and non-music clips', () {
    final tracks = YtMusicParser.parseTracks({
      'contents': [
        _responsive(
          id: 'pod1',
          title: 'Some talk',
          subtitle: 'Episode',
          videoType: 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
        ),
        _responsive(
          id: 'ep1',
          title: 'The most toxic episode: why RZT is wrong',
          subtitle: 'Episode',
        ),
        _responsive(
          id: 'rap1',
          title: "Егор Крид - ЧЁТКИЙ ЗАКАЗ В МАКДАКЕ | McDonald's Rap",
          subtitle: 'Егор Крид',
        ),
        _responsive(
          id: 'ok1',
          title: 'Риски',
          subtitle: 'Дора • Song',
          videoType: 'MUSIC_VIDEO_TYPE_ATV',
        ),
        _playlistPanel(
          id: 'pod2',
          title: 'Интервью с артистом',
          byline: 'Some Show',
        ),
        _playlistPanel(id: 'ok2', title: 'Седая ночь', byline: 'Ласковый Май'),
      ],
    });
    expect(tracks.map((track) => track.id), ['ok1', 'ok2']);
  });
}
