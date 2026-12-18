import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';

final class _CatalogueAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final host = options.uri.host;
    final path = options.uri.path;
    Object body;
    if (host == 'itunes.apple.com' && path.contains('/lookup')) {
      body = {
        'results': [
          {'wrapperType': 'collection', 'collectionName': 'Discovery'},
          {
            'wrapperType': 'track',
            'trackId': 102,
            'trackName': 'Digital Love',
            'artistName': 'Daft Punk',
            'collectionName': 'Discovery',
            'trackNumber': 2,
            'trackTimeMillis': 301000,
            'artworkUrl100': 'https://img.example/100x100bb.jpg',
          },
          {
            'wrapperType': 'track',
            'trackId': 101,
            'trackName': 'One More Time',
            'artistName': 'Daft Punk',
            'collectionName': 'Discovery',
            'trackNumber': 1,
            'trackTimeMillis': 320000,
          },
        ],
      };
    } else if (host == 'itunes.apple.com' && path.contains('/search')) {
      body = {
        'results': [
          {
            'collectionName': 'Discovery - Single',
            'artistName': 'Daft Punk',
            'collectionId': 42,
            'trackCount': 2,
            'releaseDate': '2001-03-12T08:00:00Z',
            'artworkUrl100': 'https://img.example/100x100bb.jpg',
          },
        ],
      };
    } else if (host == 'api.deezer.com' && path.contains('/search/album')) {
      body = {
        'data': [
          {
            'title': 'Discovery (Single)',
            'artist': {'name': 'Daft Punk'},
            'id': 99,
            'nb_tracks': 2,
            'record_type': 'single',
            'cover_xl': 'https://img.example/deezer.jpg',
          },
          {
            'title': 'Homework',
            'artist': {'name': 'Daft Punk'},
            'id': 98,
            'nb_tracks': 16,
            'record_type': 'album',
            'cover_xl': 'https://img.example/homework.jpg',
          },
        ],
      };
    } else if (host == 'api.deezer.com' && path == '/album/99') {
      body = {
        'title': 'Discovery',
        'artist': {'name': 'Daft Punk'},
        'cover_xl': 'https://img.example/album.jpg',
        'tracks': {
          'data': [
            {
              'id': 202,
              'title': 'Digital Love',
              'artist': {'name': 'Daft Punk'},
              'duration': 301,
              'track_position': 2,
            },
            {
              'id': 201,
              'title': 'One More Time',
              'artist': {'name': 'Daft Punk'},
              'duration': 320,
              'track_position': 1,
            },
          ],
        },
      };
    } else {
      body = {'results': <Object>[], 'data': <Object>[]};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('normalizeReleaseTitle', () {
    test('strips suffixes, extra brackets and case differences', () {
      expect(normalizeReleaseTitle('Discovery - Single'), 'discovery');
      expect(normalizeReleaseTitle('Discovery - EP'), 'discovery');
      expect(normalizeReleaseTitle('Discovery (Single)'), 'discovery');
      expect(normalizeReleaseTitle('Discovery (Deluxe Edition)'), 'discovery');
      expect(normalizeReleaseTitle('  DISCOVERY  '), 'discovery');
      expect(
        normalizeReleaseTitle('Random Access Memories - Album'),
        'random access memories',
      );
    });
  });

  group('ReleaseMetadataClient releases', () {
    test('merges normalized duplicates across iTunes and Deezer', () async {
      final client = ReleaseMetadataClient(
        dio: Dio()..httpClientAdapter = _CatalogueAdapter(),
      );
      final releases = await client.searchArtistReleases('Daft Punk');
      expect(releases.map((release) => release.title), [
        'Discovery - Single',
        'Homework',
      ]);
      final discovery = releases.firstWhere(
        (release) => release.title.startsWith('Discovery'),
      );
      expect(discovery.source, 'itunes');
      expect(discovery.id, '42');
      expect(discovery.kind, ArtistReleaseKind.single);
    });

    test(
      'loads official iTunes track list in track order with cover',
      () async {
        final client = ReleaseMetadataClient(
          dio: Dio()..httpClientAdapter = _CatalogueAdapter(),
        );
        final tracks = await client.fetchReleaseTracks(
          source: 'itunes',
          id: '42',
        );
        expect(tracks.map((track) => track.id), ['101', '102']);
        expect(tracks.first.title, 'One More Time');
        expect(tracks.first.duration, const Duration(seconds: 320));
        expect(tracks.first.artworkUrl, 'https://img.example/600x600bb.jpg');
        expect(tracks.first.album, 'Discovery');
      },
    );

    test('loads official Deezer album track list with album cover', () async {
      final client = ReleaseMetadataClient(
        dio: Dio()..httpClientAdapter = _CatalogueAdapter(),
      );
      final tracks = await client.fetchReleaseTracks(
        source: 'deezer',
        id: '99',
      );
      expect(tracks.map((track) => track.title), [
        'One More Time',
        'Digital Love',
      ]);
      expect(tracks.first.artist, 'Daft Punk');
      expect(tracks.first.duration, const Duration(seconds: 320));
      expect(tracks.first.artworkUrl, 'https://img.example/album.jpg');
      expect(tracks.first.album, 'Discovery');
    });
  });
}
