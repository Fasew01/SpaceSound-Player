import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

SourceTrack _track({
  String id = '1',
  String title = 'Some Song',
  String artist = 'Some Artist',
  int seconds = 200,
  bool preview = false,
}) => SourceTrack(
  source: 'soundcloud',
  id: id,
  title: title,
  artist: artist,
  duration: Duration(seconds: seconds),
  isPreview: preview,
);

void main() {
  group('normalizeText and trackKey', () {
    test('drops brackets, suffixes and punctuation', () {
      expect(normalizeText('Song (Remix) - Topic'), 'song');
      expect(normalizeText('  A  B '), 'a b');
    });

    test('same track from two uploads has one key', () {
      final first = _track(title: 'Get Lucky (Radio Edit)', artist: 'Daft');
      final second = _track(id: '9', title: 'get lucky', artist: 'daft');
      expect(trackKey(first), trackKey(second));
    });
  });

  group('isRecommendable', () {
    test('drops previews and short tracks', () {
      expect(isRecommendable(_track(preview: true), Mood.calm), isFalse);
      expect(isRecommendable(_track(seconds: 30), Mood.calm), isFalse);
      expect(isRecommendable(_track(seconds: 24 * 60), Mood.calm), isFalse);
    });

    test('keeps full tracks', () {
      expect(isRecommendable(_track(), Mood.calm), isTrue);
    });
  });

  group('matchScore', () {
    test('liked artist scores above an unknown one', () {
      final liked = matchScore(
        track: _track(artist: 'Daft Punk'),
        likedArtists: {'daft punk'},
        historyArtists: {'daft punk'},
        likedTitles: {'get lucky'},
        mood: Mood.energy,
      );
      final unknown = matchScore(
        track: _track(artist: 'Nobody'),
        likedArtists: {'daft punk'},
        historyArtists: {'daft punk'},
        likedTitles: {'get lucky'},
        mood: Mood.energy,
      );
      expect(liked, greaterThan(unknown));
    });

    test('mood words raise the score, wrong words lower it', () {
      final calm = matchScore(
        track: _track(title: 'Calm Piano', artist: 'Soft'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
      );
      final loud = matchScore(
        track: _track(title: 'Metal Hardcore', artist: 'Loud'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
      );
      expect(calm, greaterThan(loud));
    });

    test('title words from likes add points', () {
      final shared = matchScore(
        track: _track(title: 'Lucky Strike'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: {'get lucky'},
        mood: Mood.focus,
      );
      final other = matchScore(
        track: _track(title: 'Silence'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: {'get lucky'},
        mood: Mood.focus,
      );
      expect(shared, greaterThan(other));
    });
  });
}
