import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

SourceTrack _track({
  String id = '1',
  String title = 'Song',
  String artist = 'Artist',
  int seconds = 200,
  int? plays = 1000000,
  bool official = false,
  bool topic = false,
  bool verified = false,
}) => SourceTrack(
  source: 'youtube',
  id: id,
  title: title,
  artist: artist,
  duration: Duration(seconds: seconds),
  playCount: plays,
  isOfficial: official,
  isTopic: topic,
  isVerified: verified,
);

void main() {
  group('normalizeForMatch', () {
    test('strips junk tags, brackets, feat tails and punctuation', () {
      expect(normalizeForMatch('Song (Official Audio) [Lyrics] HD'), 'song');
      expect(
        normalizeForMatch('Песня (премьера клипа) [Slowed + Reverb]'),
        'песня',
      );
      expect(normalizeForMatch('Song feat. Guest ft. Other'), 'song');
      expect(normalizeForMatch('Artist - Topic'), 'artist');
      expect(normalizeForMatch('Track Remix'), 'track');
      expect(normalizeForMatch('  A   B!! '), 'a b');
    });

    test('same recording has the same fingerprint', () {
      final official = _track(
        title: 'Невеста',
        artist: 'Егор Крид',
        official: true,
      );
      final reupload = _track(
        id: '2',
        title: 'Егор Крид - Невеста (Slowed + Reverb)',
        artist: 'Random Channel',
      );
      expect(trackFingerprint(official), 'егор крид|невеста');
      expect(trackFingerprints(reupload), contains(trackFingerprint(official)));
      expect(areLikelySameTrack(official, reupload), isTrue);
    });
  });

  group('reupload detection', () {
    test('finds fan and pirate markers in title and channel', () {
      expect(
        hasReuploadMarkers(
          _track(title: 'Song (Slowed + Reverb)', artist: 'Fan'),
        ),
        isTrue,
      );
      expect(
        hasReuploadMarkers(_track(title: 'Song', artist: 'Nightcore Channel')),
        isTrue,
      );
      expect(
        hasReuploadMarkers(_track(title: 'Song (Karaoke)', artist: 'Channel')),
        isTrue,
      );
      expect(
        hasReuploadMarkers(
          _track(title: 'Song (Remix)', artist: 'Artist'),
          allowRemixes: true,
        ),
        isFalse,
      );
      expect(
        hasReuploadMarkers(_track(title: 'Live Forever', artist: 'Artist')),
        isFalse,
      );
    });

    test('official release markers beat random uploaders', () {
      expect(isOfficialRelease(_track(official: true)), isTrue);
      expect(isOfficialRelease(_track(artist: 'Artist - Topic')), isTrue);
      expect(isOfficialRelease(_track(verified: true)), isTrue);
      expect(isOfficialRelease(_track(artist: 'Random Channel')), isFalse);
      expect(
        isThirdPartyUploader(
          _track(title: 'Real Artist - Song Title', artist: 'Random Channel'),
        ),
        isTrue,
      );
      expect(
        isThirdPartyUploader(
          _track(title: 'Song Title', artist: 'Real Artist'),
        ),
        isFalse,
      );
    });

    test('different numbered tracks are not duplicates', () {
      final first = _track(id: '1', title: 'Track 1', artist: 'Artist 1');
      final second = _track(id: '2', title: 'Track 2', artist: 'Artist 2');
      expect(areLikelySameTrack(first, second), isFalse);
    });

    test('duration gate rejects a different recording with similar title', () {
      final short = _track(
        id: '1',
        title: 'Невеста',
        artist: 'Егор Крид',
        seconds: 185,
        official: true,
      );
      final long = _track(
        id: '2',
        title: 'Невеста',
        artist: 'Егор Крид',
        seconds: 240,
      );
      expect(areLikelySameTrack(short, long), isFalse);
    });
  });

  group('official release scoring', () {
    int score(SourceTrack track, {bool metadata = false, int? delta}) =>
        matchScore(
          track: track,
          likedArtists: const <String>{},
          historyArtists: const <String>{},
          likedTitles: const <String>{},
          mood: Mood.any,
          verifiedRelease: metadata,
          releaseDurationDeltaSeconds: delta,
        );

    test('official and Topic releases outrank reuploads', () {
      final official = _track(title: 'Song', artist: 'Artist', official: true);
      final topic = _track(id: '2', title: 'Song', artist: 'Artist - Topic');
      final reupload = _track(
        id: '3',
        title: 'Song (Slowed + Reverb)',
        artist: 'Fan Channel',
      );
      expect(score(official), greaterThan(score(reupload)));
      expect(score(topic), greaterThan(score(reupload)));
      expect(score(official), greaterThan(score(reupload) + 10));
    });

    test('verified metadata and duration deviation affect the score', () {
      final clean = _track(title: 'Song', artist: 'Artist');
      final reupload = _track(title: 'Song Live', artist: 'Fan Channel');
      expect(score(clean, metadata: true), greaterThan(score(clean)));
      expect(score(clean, delta: 20), lessThan(score(clean)));
      expect(score(clean), greaterThan(score(reupload)));
    });

    test('remix wave allows remix markers', () {
      final remix = _track(title: 'Song (Slowed + Reverb)', artist: 'Artist');
      final asAny = matchScore(
        track: remix,
        likedArtists: const <String>{},
        historyArtists: const <String>{},
        likedTitles: const <String>{},
        mood: Mood.any,
      );
      final asRemix = matchScore(
        track: remix,
        likedArtists: const <String>{},
        historyArtists: const <String>{},
        likedTitles: const <String>{},
        mood: Mood.any,
        vocal: VocalFilter.remix,
      );
      expect(asRemix, greaterThan(asAny));
    });
  });

  group('release metadata matching', () {
    test('picks the official catalogue entry and reports duration delta', () {
      final track = _track(
        id: '1',
        title: 'Song (Official Audio)',
        artist: 'Artist',
        seconds: 200,
      );
      final match = pickReleaseMatch(const [
        ReleaseMatch(
          source: 'itunes',
          title: 'Other Song',
          artist: 'Artist',
          duration: Duration(seconds: 200),
        ),
        ReleaseMatch(
          source: 'itunes',
          title: 'Song',
          artist: 'Artist',
          album: 'Album',
          duration: Duration(seconds: 204),
          artworkUrl: 'https://example/cover.jpg',
          isrc: 'US1234567890',
        ),
      ], track);
      expect(match, isNotNull);
      expect(match!.title, 'Song');
      expect(match.durationDeltaSeconds(track), 4);
      expect(match.matchesTrack(track), isTrue);
    });
  });
}
