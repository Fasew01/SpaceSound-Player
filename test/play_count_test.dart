import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/sources/models/play_count.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

SourceTrack _track({
  String id = '1',
  String title = 'Song',
  String artist = 'Artist',
  int seconds = 200,
  int? playCount,
  bool official = false,
}) => SourceTrack(
  source: 'youtube',
  id: id,
  title: title,
  artist: artist,
  duration: Duration(seconds: seconds),
  playCount: playCount,
  isOfficial: official,
);

void main() {
  group('parsePlayCount', () {
    test('parses English suffixes', () {
      expect(parsePlayCount('1.2K views'), 1200);
      expect(parsePlayCount('3M plays'), 3000000);
      expect(parsePlayCount('2B views'), 2000000000);
      expect(parsePlayCount('1,234,567 views'), 1234567);
    });

    test('parses Russian suffixes', () {
      expect(parsePlayCount('12 тыс. прослушиваний'), 12000);
      expect(parsePlayCount('1,5 млн прослушиваний'), 1500000);
      expect(parsePlayCount('2 млрд просмотров'), 2000000000);
      expect(parsePlayCount('1 234 567 прослушиваний'), 1234567);
    });

    test('parses plain numbers and ignores missing counts', () {
      expect(parsePlayCount('98765'), 98765);
      expect(parsePlayCount('Artist • Album'), isNull);
      expect(parsePlayCount(''), isNull);
      expect(parsePlayCount(null), isNull);
    });

    test('does not read a year as a play count', () {
      expect(parsePlayCount('Artist • 2020 • 1.2M views'), 1200000);
    });
  });

  group('popularity filter', () {
    test('drops known counts below 1000 and keeps unknown or high', () {
      expect(passesPopularity(_track(playCount: 999)), isFalse);
      expect(passesPopularity(_track(playCount: 1000)), isTrue);
      expect(passesPopularity(_track(playCount: null)), isTrue);
    });

    test('wave filters apply the 1000 plays gate', () {
      expect(
        passesWaveFilters(
          _track(playCount: 500),
          mood: Mood.calm,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isFalse,
      );
      expect(
        passesWaveFilters(
          _track(playCount: 5000),
          mood: Mood.calm,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isTrue,
      );
    });

    test('drops 10-hour loops and clips under 45 seconds', () {
      expect(
        passesWaveFilters(
          _track(title: 'Calm Piano 10 Hours', playCount: 9000),
          mood: Mood.calm,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isFalse,
      );
      expect(
        passesWaveFilters(
          _track(seconds: 40, playCount: 9000),
          mood: Mood.calm,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isFalse,
      );
    });

    test('official studio tracks and popular tracks score higher', () {
      int score({bool official = false, int? plays}) => matchScore(
        track: _track(official: official, playCount: plays),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
      );
      expect(score(official: true), greaterThan(score()));
      expect(score(plays: 2000000), greaterThan(score()));
    });

    test('same artist twice in a row loses points', () {
      final repeated = matchScore(
        track: _track(artist: 'Daft Punk'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
        previousArtist: 'daft punk',
      );
      final fresh = matchScore(
        track: _track(artist: 'Daft Punk'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
      );
      expect(fresh, greaterThan(repeated));
    });
  });
}
