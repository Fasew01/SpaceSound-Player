import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/artist/presentation/artist_providers.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

void main() {
  group('Artist credit matching', () {
    test('accepts exact names and joined credits, rejects namesakes', () {
      expect(artistCreditMatches('Aarne', 'Aarne'), isTrue);
      expect(artistCreditMatches('AARNE', 'Aarne'), isTrue);
      expect(artistCreditMatches('Aarne, Big Baby Tape', 'Aarne'), isTrue);
      expect(artistCreditMatches('Aarne feat. Big Baby Tape', 'Aarne'), isTrue);
      expect(artistCreditMatches('Aarne & Big Baby Tape', 'Aarne'), isTrue);
      expect(artistCreditMatches('Aarne Pelkonen', 'Aarne'), isFalse);
      expect(artistCreditMatches('Aarne Pelkonen, Someone', 'Aarne'), isFalse);
      expect(artistCreditMatches('Big Baby Tape', 'Aarne'), isFalse);
    });

    test('filters namesake releases on the artist page', () {
      const releases = <ArtistRelease>[
        ArtistRelease(
          title: 'Rakas joulu',
          artist: 'Aarne Pelkonen',
          source: 'itunes',
        ),
        ArtistRelease(title: 'Aarne Album', artist: 'Aarne', source: 'itunes'),
        ArtistRelease(
          title: 'Joint Tape',
          artist: 'Aarne, Big Baby Tape',
          source: 'deezer',
        ),
      ];
      final filtered = filterArtistReleases(releases, 'Aarne');
      expect(filtered.map((release) => release.title), [
        'Aarne Album',
        'Joint Tape',
      ]);
    });

    test('album display artist comes from the loaded tracks', () {
      final tracks = [
        const SourceTrack(
          source: 'youtube',
          id: 't1',
          title: 'Song',
          artist: 'Real Album Artist',
          album: 'Album',
        ),
        const SourceTrack(
          source: 'youtube',
          id: 't2',
          title: 'Song 2',
          artist: 'Real Album Artist',
          album: 'Album',
        ),
      ];
      expect(albumDisplayArtist('Page Artist', tracks), 'Real Album Artist');
      expect(albumDisplayArtist('Page Artist', const []), 'Page Artist');
    });

    test('YouTube Music album card parser reads releases', () {
      final json = {
        'contents': [
          {
            'musicTwoRowItemRenderer': {
              'title': {
                'runs': [
                  {'text': 'Rakas joulu'},
                ],
              },
              'subtitle': {
                'runs': [
                  {'text': 'Album • 2024'},
                ],
              },
              'navigationEndpoint': {
                'browseEndpoint': {'browseId': 'MPREb_123'},
              },
              'thumbnailRenderer': {
                'musicThumbnailRenderer': {
                  'thumbnail': {
                    'thumbnails': [
                      {'url': 'https://img.example/cover.jpg'},
                    ],
                  },
                },
              },
            },
          },
        ],
      };
      final releases = YouTubeMusicSource.parseArtistAlbumReleases(
        json,
        artist: 'Aarne',
      );
      expect(releases.single.title, 'Rakas joulu');
      expect(releases.single.artist, 'Aarne');
      expect(releases.single.id, 'MPREb_123');
      expect(releases.single.artworkUrl, 'https://img.example/cover.jpg');
    });
  });
}
