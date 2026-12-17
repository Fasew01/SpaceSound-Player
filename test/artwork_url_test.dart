import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/sources/models/artwork_url.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

void main() {
  group('SoundCloud artwork upgrade', () {
    test('replaces preview suffixes with t500x500 and keeps extension', () {
      expect(
        upgradeSoundCloudArtwork(
          'https://i1.sndcdn.com/artworks-abc-large.jpg',
        ),
        'https://i1.sndcdn.com/artworks-abc-t500x500.jpg',
      );
      expect(
        upgradeSoundCloudArtwork(
          'https://i1.sndcdn.com/artworks-abc-t200x200.png?x=1',
        ),
        'https://i1.sndcdn.com/artworks-abc-t500x500.png?x=1',
      );
      expect(
        upgradeSoundCloudArtwork(
          'https://i1.sndcdn.com/artworks-abc-badge.webp',
        ),
        'https://i1.sndcdn.com/artworks-abc-t500x500.jpg',
      );
    });

    test('keeps an already high-resolution or foreign URL', () {
      const hd = 'https://i1.sndcdn.com/artworks-abc-t500x500.jpg';
      expect(upgradeSoundCloudArtwork(hd), hd);
      const foreign = 'https://example.com/cover.jpg';
      expect(upgradeSoundCloudArtwork(foreign), foreign);
      expect(upgradeSoundCloudArtwork(''), '');
    });
  });

  group('YouTube artwork upgrade', () {
    test('upgrades ytimg previews to maxres and builds from video id', () {
      expect(
        upgradeYouTubeThumbnail(
          'https://i.ytimg.com/vi/abc123/hqdefault.jpg?sqp=1',
        ),
        'https://i.ytimg.com/vi/abc123/maxresdefault.jpg?sqp=1',
      );
      expect(
        upgradeYouTubeThumbnail(
          'https://i.ytimg.com/vi/old/hqdefault.jpg',
          videoId: 'newid',
        ),
        'https://i.ytimg.com/vi/newid/maxresdefault.jpg',
      );
      expect(
        upgradeYouTubeThumbnail(null, videoId: 'vid'),
        'https://i.ytimg.com/vi/vid/maxresdefault.jpg',
      );
      expect(upgradeYouTubeThumbnail(null), isNull);
    });

    test('upgrades googleusercontent size parameters', () {
      expect(
        upgradeYouTubeThumbnail(
          'https://lh3.googleusercontent.com/abc=w60-h60-l90-rj',
        ),
        'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
      );
      expect(
        upgradeYouTubeThumbnail('https://lh3.googleusercontent.com/abc'),
        'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
      );
      const foreign = 'https://example.com/cover.jpg';
      expect(upgradeYouTubeThumbnail(foreign), foreign);
    });
  });

  group('artwork fallbacks and classification', () {
    test('falls back to smaller versions on 404', () {
      expect(
        fallbackArtworkUrl('https://i1.sndcdn.com/artworks-abc-t500x500.png'),
        'https://i1.sndcdn.com/artworks-abc-large.png',
      );
      expect(
        fallbackArtworkUrl('https://i.ytimg.com/vi/abc/maxresdefault.jpg'),
        'https://i.ytimg.com/vi/abc/hqdefault.jpg',
      );
      expect(
        fallbackArtworkUrl(
          'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
        ),
        'https://lh3.googleusercontent.com/abc=w200-h200-l90-rj',
      );
      expect(fallbackArtworkUrl('https://example.com/a.jpg'), isNull);
      expect(fallbackArtworkUrl(null), isNull);
    });

    test('recognises HD and low-resolution URLs', () {
      expect(isHdArtworkUrl('https://img/600x600bb.jpg'), isTrue);
      expect(isHdArtworkUrl('https://img/t500x500.jpg'), isTrue);
      expect(isHdArtworkUrl('https://img/maxresdefault.jpg'), isTrue);
      expect(isHdArtworkUrl('https://img/100x100bb.jpg'), isFalse);
      expect(isLowResArtworkUrl('https://img/100x100bb.jpg'), isTrue);
      expect(isLowResArtworkUrl('https://img/-large.jpg'), isTrue);
      expect(isLowResArtworkUrl('https://img/600x600bb.jpg'), isFalse);
      expect(isLowResArtworkUrl(null), isTrue);
    });
  });

  group('fresh release window', () {
    final now = DateTime.utc(2026, 12, 17);

    ReleaseMatch release(DateTime? date) => ReleaseMatch(
      source: 'itunes',
      title: 'Song',
      artist: 'Artist',
      releaseDate: date,
    );

    test('accepts recent and slightly future releases only', () {
      expect(
        release(DateTime.utc(2026, 6, 1)).isFreshRelease(now: now),
        isTrue,
      );
      expect(
        release(DateTime.utc(2020, 1, 1)).isFreshRelease(now: now),
        isFalse,
      );
      expect(
        release(DateTime.utc(2027, 1, 1)).isFreshRelease(now: now),
        isTrue,
      );
      expect(
        release(DateTime.utc(2028, 1, 1)).isFreshRelease(now: now),
        isFalse,
      );
      expect(release(null).isFreshRelease(now: now), isFalse);
    });
  });

  group('cached official artwork upgrade', () {
    test('upgrades a low-res track from cached metadata', () async {
      final adapter = _StaticAdapter();
      final client = ReleaseMetadataClient(
        dio: Dio()..httpClientAdapter = adapter,
      );
      const lowRes = SourceTrack(
        source: 'soundcloud',
        id: 'sc1',
        title: 'Невеста',
        artist: 'Егор Крид',
        duration: Duration(seconds: 185),
        artworkUrl: 'https://i1.sndcdn.com/artworks-abc-large.jpg',
      );

      // Nothing cached yet: no network wait, the track stays unchanged.
      expect(client.upgradeArtwork(lowRes).artworkUrl, lowRes.artworkUrl);

      final match = await client.lookup(lowRes);
      expect(match, isNotNull);
      expect(match!.artworkUrl, contains('600x600'));
      expect(client.cachedArtworkFor(lowRes), contains('600x600'));

      final upgraded = client.upgradeArtwork(lowRes);
      expect(upgraded.artworkUrl, contains('600x600'));

      // A track that already has HD artwork is not downgraded or replaced.
      final hd = lowRes.copyWith(
        artworkUrl: 'https://i1.sndcdn.com/artworks-abc-t500x500.jpg',
      );
      expect(client.upgradeArtwork(hd).artworkUrl, hd.artworkUrl);
    });
  });
}

final class _StaticAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    '{"results":[{"trackName":"Невеста","artistName":"Егор Крид",'
    '"collectionName":"Невеста","trackTimeMillis":185000,"trackId":42,'
    '"releaseDate":"2026-11-01T07:00:00Z",'
    '"artworkUrl100":"https://img.example/100x100bb.jpg"}]}',
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}
