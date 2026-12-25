import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

SourceTrack _track({
  String id = '1',
  String title = 'Some Song',
  String artist = 'Some Artist',
  int seconds = 200,
  bool preview = false,
  String? genre,
  List<String> tags = const <String>[],
  bool isOfficial = false,
  bool isVerified = false,
  bool isTopic = false,
  int? playCount,
}) => SourceTrack(
  source: 'soundcloud',
  id: id,
  title: title,
  artist: artist,
  duration: Duration(seconds: seconds),
  isPreview: preview,
  genre: genre,
  tags: tags,
  isOfficial: isOfficial,
  isVerified: isVerified,
  isTopic: isTopic,
  playCount: playCount,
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

  group('non-music filter', () {
    test('drops podcasts, episodes and non-music clips', () {
      const episode = SourceTrack(
        source: 'youtube',
        id: 'e1',
        title: 'The most toxic episode: why RZT is wrong',
        artist: 'Episode',
        duration: Duration(seconds: 3600),
        playCount: 50000,
      );
      const mcdonalds = SourceTrack(
        source: 'youtube',
        id: 'e2',
        title: "Егор Крид - ЧЁТКИЙ ЗАКАЗ В МАКДАКЕ | McDonald's Rap",
        artist: 'Егор Крид',
        duration: Duration(seconds: 180),
        playCount: 5000000,
      );
      const song = SourceTrack(
        source: 'youtube',
        id: 'ok',
        title: 'РИСКИ',
        artist: 'Дора',
        duration: Duration(seconds: 163),
        playCount: 1000000,
      );
      expect(isNonMusicTrack(episode), isTrue);
      expect(isNonMusicTrack(mcdonalds), isTrue);
      expect(isNonMusicTrack(song), isFalse);
      for (final track in [episode, mcdonalds]) {
        expect(
          passesWaveFilters(
            track,
            mood: Mood.any,
            vocal: VocalFilter.any,
            language: LanguageFilter.any,
          ),
          isFalse,
        );
      }
      expect(
        passesWaveFilters(
          song,
          mood: Mood.any,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isTrue,
      );
    });

    test('official studio tracks score above ordinary clips', () {
      const official = SourceTrack(
        source: 'youtube',
        id: 'a',
        title: 'Song',
        artist: 'Artist',
        duration: Duration(seconds: 180),
        playCount: 1000000,
        isOfficial: true,
      );
      const clip = SourceTrack(
        source: 'youtube',
        id: 'b',
        title: 'Song',
        artist: 'Artist',
        duration: Duration(seconds: 180),
        playCount: 1000000,
      );
      int score(SourceTrack track) => matchScore(
        track: track,
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.any,
      );
      expect(score(official), greaterThan(score(clip)));
    });
  });

  group('hard wave filters', () {
    test('Russian drops CJK and tracks without Cyrillic', () {
      expect(
        languageAllowed(
          _track(title: '夜のピアノ', artist: '誰か'),
          LanguageFilter.ru,
          VocalFilter.any,
        ),
        isFalse,
      );
      expect(
        languageAllowed(
          _track(title: 'Night Piano', artist: 'Someone'),
          LanguageFilter.ru,
          VocalFilter.any,
        ),
        isFalse,
      );
      expect(
        languageAllowed(
          _track(title: 'Ночное пиано', artist: 'Кто-то'),
          LanguageFilter.ru,
          VocalFilter.any,
        ),
        isTrue,
      );
      // A Latin-only title is not a Russian track, even without vocals.
      expect(
        languageAllowed(
          _track(title: 'Night Piano'),
          LanguageFilter.ru,
          VocalFilter.any,
        ),
        isFalse,
      );
    });

    test('Russian keeps Latin-named Russian artists and Russian context', () {
      final knownArtist = _track(
        title: 'Breathe',
        artist: 'Miyagi & Andy Panda',
      );
      expect(
        languageAllowed(knownArtist, LanguageFilter.ru, VocalFilter.any),
        isTrue,
      );
      final unknown = _track(title: 'Breathe', artist: 'Unknown Act');
      expect(
        languageAllowed(
          unknown,
          LanguageFilter.ru,
          VocalFilter.any,
          russianContext: true,
        ),
        isTrue,
      );
      const withDescription = SourceTrack(
        source: 'youtube',
        id: 'ru2',
        title: 'Breathe',
        artist: 'Pharaoh',
        description: 'Русский рэп',
      );
      expect(
        languageAllowed(withDescription, LanguageFilter.ru, VocalFilter.any),
        isTrue,
      );
      expect(
        languageAllowed(unknown, LanguageFilter.ru, VocalFilter.any),
        isFalse,
      );
    });

    test('foreign drops Russian pop', () {
      expect(
        languageAllowed(
          _track(title: 'Моя любовь', artist: 'Исполнитель'),
          LanguageFilter.foreign,
          VocalFilter.any,
        ),
        isFalse,
      );
      expect(
        languageAllowed(
          _track(title: 'My Love', artist: 'Singer'),
          LanguageFilter.foreign,
          VocalFilter.any,
        ),
        isTrue,
      );
    });

    test('remix takes only remixes and edits', () {
      expect(
        vocalAllowed(_track(title: 'Song (Remix)'), VocalFilter.remix),
        isTrue,
      );
      expect(
        vocalAllowed(_track(title: 'Song (Sped Up)'), VocalFilter.remix),
        isTrue,
      );
      expect(vocalAllowed(_track(title: 'Song'), VocalFilter.remix), isFalse);
    });

    test('vocal drops clear backing tracks', () {
      expect(
        vocalAllowed(_track(title: 'Song (Instrumental)'), VocalFilter.vocal),
        isFalse,
      );
      expect(
        vocalAllowed(_track(title: 'Song feat. X'), VocalFilter.vocal),
        isTrue,
      );
    });

    test('long sets over 8 minutes are dropped even in Focus', () {
      final long = _track(seconds: 13 * 60);
      for (final mood in [Mood.calm, Mood.focus, Mood.any, Mood.energy]) {
        expect(
          passesWaveFilters(
            long,
            mood: mood,
            vocal: VocalFilter.any,
            language: LanguageFilter.any,
          ),
          isFalse,
          reason: mood.name,
        );
      }
    });

    test('Sleep preset accepts long calming audio and drops regular songs', () {
      final rain = _track(
        id: 'rain',
        title: 'Heavy Rain Sounds for Sleep',
        artist: 'Nature Sounds',
        seconds: 30 * 60,
      );
      final brown = _track(
        id: 'brown',
        title: 'Brown Noise 10 Hours',
        artist: 'Sleep Lab',
        seconds: 10 * 60,
      );
      final song = _track(
        id: 'song',
        title: 'Dance Hit',
        artist: 'Pop Star',
        genre: 'pop',
        seconds: 200,
      );
      expect(
        passesWaveFilters(
          rain,
          mood: Mood.sleep,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isTrue,
      );
      expect(
        passesWaveFilters(
          brown,
          mood: Mood.sleep,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isTrue,
      );
      expect(
        passesWaveFilters(
          song,
          mood: Mood.sleep,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isFalse,
      );
      expect(isRecommendable(rain, Mood.sleep), isTrue);
      expect(isRecommendable(brown, Mood.sleep), isTrue);
    });

    test('mood avoid words drop an obvious mismatch', () {
      expect(
        passesWaveFilters(
          _track(title: 'Hardcore Trap Metal'),
          mood: Mood.calm,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isFalse,
      );
    });

    test('quiet moods drop phonk and hardstyle by genre', () {
      expect(
        passesWaveFilters(
          _track(title: 'Night Drive', genre: 'Phonk'),
          mood: Mood.focus,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
        ),
        isFalse,
      );
    });

    test('genre and tags help the mood score', () {
      final tagged = matchScore(
        track: _track(title: 'Untitled', tags: const ['calm', 'piano']),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
      );
      final blank = matchScore(
        track: _track(title: 'Untitled'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
      );
      expect(tagged, greaterThan(blank));
    });

    test('a re-upload of the same title loses points', () {
      int score(int duplicateCount) => matchScore(
        track: _track(title: 'Same Song'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
        duplicateCount: duplicateCount,
      );
      expect(score(0), greaterThan(score(1)));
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

    test('instrumental tracks lose points when likes have no piano', () {
      final normal = _track(
        title: 'Normal Song',
        artist: 'Someone',
        genre: 'pop',
      );
      final instrumental = _track(
        title: 'Chill Piano',
        artist: 'Someone',
        genre: 'ambient',
        tags: const ['piano', 'study beats'],
      );
      int score(SourceTrack track, {required bool likedHasInstrumental}) =>
          matchScore(
            track: track,
            likedArtists: const {},
            historyArtists: const {},
            likedTitles: const {},
            mood: Mood.any,
            likedHasInstrumental: likedHasInstrumental,
          );
      expect(
        score(normal, likedHasInstrumental: false),
        greaterThan(score(instrumental, likedHasInstrumental: false)),
      );
      expect(
        score(instrumental, likedHasInstrumental: true),
        greaterThan(score(instrumental, likedHasInstrumental: false)),
      );
    });

    test('neutral mood does not penalise tracks without mood words', () {
      final neutral = matchScore(
        track: _track(title: 'Normal Song', artist: 'Someone'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.any,
      );
      final calm = matchScore(
        track: _track(title: 'Normal Song', artist: 'Someone'),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.calm,
      );
      expect(neutral, greaterThan(calm));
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

  group('Discover (Новое)', () {
    test(
      'gate rejects reuploads, third-party uploads, low plays and noise',
      () {
        expect(
          passesDiscoverGate(
            _track(
              title: 'Song (Slowed + Reverb)',
              isOfficial: true,
              genre: 'pop',
            ),
            verifiedRelease: true,
            tasteLinked: true,
            hasTasteSeed: true,
          ),
          isFalse,
        );
        expect(
          passesDiscoverGate(
            _track(
              title: 'Real Artist - Song',
              artist: 'Random Uploader',
              genre: 'pop',
            ),
            tasteLinked: true,
            hasTasteSeed: true,
          ),
          isFalse,
        );
        expect(
          passesDiscoverGate(
            _track(isOfficial: true, genre: 'pop', playCount: 5000),
            tasteLinked: true,
            hasTasteSeed: true,
          ),
          isFalse,
        );
        // Non-official underground with only a style tag is not tied to taste.
        expect(
          passesDiscoverGate(
            _track(genre: 'pop', playCount: 200000),
            hasTasteSeed: true,
          ),
          isFalse,
        );
        // Official releases with style metadata pass the taste link.
        expect(
          passesDiscoverGate(
            _track(isOfficial: true, genre: 'pop', playCount: 200000),
            hasTasteSeed: true,
          ),
          isTrue,
        );
        // A catalogue match is enough even without an official flag.
        expect(
          passesDiscoverGate(
            _track(playCount: 200000),
            verifiedRelease: true,
            hasTasteSeed: true,
          ),
          isTrue,
        );
        // Explicit taste linking allows a non-official styled track.
        expect(
          passesDiscoverGate(
            _track(genre: 'pop', playCount: 200000),
            tasteLinked: true,
            hasTasteSeed: true,
          ),
          isTrue,
        );
      },
    );

    test('score rewards fresh official taste-linked releases', () {
      int score({
        bool fresh = false,
        bool linked = false,
        bool verified = false,
        bool official = false,
      }) => matchScore(
        track: _track(genre: 'pop', playCount: 200000, isOfficial: official),
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.any,
        familiarity: Familiarity.discover,
        freshRelease: fresh,
        discoverTasteLinked: linked,
        verifiedRelease: verified,
      );
      final base = score();
      expect(score(fresh: true), base + 4);
      expect(score(linked: true), base + 3);
      expect(
        score(verified: true, official: true),
        greaterThan(score(official: true)),
      );
      expect(
        score(fresh: true, linked: true, official: true),
        greaterThan(score(official: true)),
      );
    });
  });
}
