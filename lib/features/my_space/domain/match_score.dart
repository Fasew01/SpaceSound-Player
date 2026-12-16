import 'dart:math' as math show max;

import 'package:spacesound/features/sources/models/play_count.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Mood of the My Space selection (spec 8.3).
enum Mood {
  /// Neutral mode: no mood words in queries and no mood bias in the score.
  any(genre: '', boost: [], avoid: []),

  /// Quiet, slow music.
  calm(
    genre: 'ambient chill piano',
    boost: [
      'ambient',
      'calm',
      'chill',
      'piano',
      'acoustic',
      'soft',
      'lofi',
      'sleep',
    ],
    avoid: ['hardcore', 'metal', 'dubstep', 'trap'],
  ),

  /// Fast, loud music.
  energy(
    genre: 'dance electronic up beat',
    boost: [
      'dance',
      'energ',
      'upbeat',
      'party',
      'club',
      'bass',
      'rock',
      'drive',
    ],
    avoid: ['sleep', 'ambient', 'meditation', 'lullaby'],
  ),

  /// Music that does not distract.
  focus(
    genre: 'lo-fi instrumental focus',
    boost: [
      'lofi',
      'lo-fi',
      'instrumental',
      'focus',
      'study',
      'piano',
      'beats',
    ],
    avoid: ['hardcore', 'party', 'scream'],
  ),

  /// Late night listening.
  night(
    genre: 'night chill synthwave',
    boost: ['night', 'midnight', 'dream', 'wave', 'slow', 'dark', 'rain'],
    avoid: ['morning', 'sunny', 'kids'],
  ),

  /// Sad, melancholic music.
  sad(
    genre: 'sad melancholic slow',
    boost: ['sad', 'melancholy', 'slow', 'rain', 'heart', 'blue', 'cry'],
    avoid: ['party', 'dance', 'happy', 'upbeat'],
  ),

  /// Driving, intense music.
  drive(
    genre: 'drive rock intense',
    boost: ['drive', 'rock', 'intense', 'guitar', 'energy', 'fast', 'power'],
    avoid: ['sleep', 'lullaby', 'ambient'],
  );

  const Mood({required this.genre, required this.boost, required this.avoid});

  /// Query added to a seed artist to steer the mood.
  final String genre;

  /// Words that raise the score.
  final List<String> boost;

  /// Words that drop the score.
  final List<String> avoid;

  /// Shortest track that fits the mood.
  Duration get shortest => const Duration(seconds: 60);

  /// Longest track that fits the mood.
  Duration get longest => const Duration(minutes: 20);
}

/// Normalised text used to drop duplicates and compare titles.
String normalizeText(String value) {
  final lowered = value.toLowerCase();
  final withoutBrackets = lowered.replaceAll(RegExp(r'[\(\[].*?[\)\]]'), ' ');
  final withoutSuffix = withoutBrackets
      .replaceAll(RegExp(r'\s*-\s*topic\s*$'), ' ')
      .replaceAll(RegExp(r'\b(feat|ft|featuring)\.?\s'), ' ');
  final words = withoutSuffix.replaceAll(RegExp(r'[^a-zа-я0-9]+'), ' ').trim();
  return words.replaceAll(RegExp(r'\s+'), ' ');
}

/// Key that must be unique in the recommendation queue.
String trackKey(SourceTrack track) =>
    '${track.source}|${normalizeText(track.title)}|'
    '${normalizeText(track.artist)}';

final RegExp _junkTitle = RegExp(
  r'\b(?:10\s*(?:hours?|часов)|full\s+album|full\s+альбом|loop\s*10|hour\s+loop)\b',
  caseSensitive: false,
);

const Set<String> _nonMusicWords = {
  'episode',
  'episodes',
  'podcast',
  'podcasts',
  'подкаст',
  'подкасты',
  'подкаста',
  'выпуск',
  'выпуски',
  'выпуска',
  'эпизод',
  'эпизоды',
  'интервью',
  'обзор',
  'обзоры',
  'реакция',
  'реакции',
  'reaction',
  'reactions',
  'стрим',
  'стримы',
  'stream',
  'streams',
  'streaming',
  'gameplay',
  'скетч',
  'скетчи',
  'sketch',
  'sketches',
  'vlog',
  'vlogs',
  'влог',
  'влоги',
  'вебинар',
  'вебинары',
  'лекция',
  'лекции',
};

bool _hasNonMusicToken(String text) {
  final normalized = normalizeText(text);
  if (normalized.isEmpty) return false;
  if (normalized.contains('заказ в макдаке') || normalized.contains('макдак')) {
    return true;
  }
  for (final token in normalized.split(' ')) {
    if (_nonMusicWords.contains(token)) return true;
    if (token.startsWith('подкаст') ||
        token.startsWith('эпизод') ||
        token.startsWith('реакц') ||
        token.startsWith('стрим') ||
        token.startsWith('скетч') ||
        token.startsWith('влог') ||
        token.startsWith('вебинар')) {
      return true;
    }
    // `выпускной` is a song word, not a show episode.
    if (token.startsWith('выпуск') && !token.startsWith('выпускн')) {
      return true;
    }
  }
  return false;
}

/// `true` for podcasts, show episodes, interviews, sketches and streams.
///
/// These are not music and must never enter the My Space wave.
bool isNonMusicTrack(SourceTrack track) {
  return _hasNonMusicToken(track.title) || _hasNonMusicToken(track.artist);
}

/// `true` when a track passes the popularity gate (`>= 1000` plays).
///
/// A source that does not report plays (for example SoundCloud search) is not
/// rejected; only a known count below the threshold is dropped.
bool passesPopularity(
  SourceTrack track, {
  int minPlays = minRecommendPlayCount,
}) {
  final plays = track.playCount;
  if (plays == null) return true;
  return plays >= minPlays;
}

/// `true` when a track may enter the recommendation queue (spec 4.7).
///
/// Clips under 45 seconds are teasers, not music. Long sets are dropped above
/// 12 minutes, except in Focus where a long ambient piece is normal. Loops and
/// full-album reuploads are dropped as junk.
bool isRecommendable(SourceTrack track, Mood mood) {
  if (track.isPreview || track.isCompilation) return false;
  if (isNonMusicTrack(track)) return false;
  if (_junkTitle.hasMatch(track.title)) return false;
  final duration = track.duration;
  if (duration == null) return true;
  if (duration < const Duration(seconds: 45)) return false;
  final limit = mood == Mood.focus
      ? const Duration(minutes: 20)
      : const Duration(minutes: 12);
  return duration <= limit;
}

const List<String> _remixHints = [
  'remix',
  'rework',
  'bootleg',
  'flip',
  'mashup',
  'medley',
  'sped up',
  'speed up',
  'slowed',
  'nightcore',
  'vip mix',
  'dub mix',
  'extended mix',
  'edit',
];

/// Words that mean "no vocals here".
const List<String> _instrumentalHints = [
  'instrumental',
  'type beat',
  'karaoke',
  'minus',
  'acapella',
  'a cappella',
];

final RegExp _beatWord = RegExp(r'\bbeat\b');

/// Hard character gate: a remix wave takes only remixes and edits, a vocal
/// wave drops clear backing tracks, and an instrumental wave drops clear
/// vocal credits.
bool vocalAllowed(SourceTrack track, VocalFilter vocal) {
  final text = track.searchableText;
  switch (vocal) {
    case VocalFilter.any:
      return true;
    case VocalFilter.remix:
      return _remixHints.any(text.contains);
    case VocalFilter.vocal:
      return !_instrumentalHints.any(text.contains) &&
          !_beatWord.hasMatch(text);
  }
}

const Set<Mood> _softMoods = {Mood.calm, Mood.focus, Mood.night, Mood.sad};

/// Loud genres that never fit a quiet wave, even when the title hides it.
const List<String> _loudGenres = [
  'hardstyle',
  'hardcore',
  'gabber',
  'trap',
  'phonk',
  'dubstep',
  'metal',
  'scream',
];

/// Rejects a track whose text names a mood it should avoid, unless it also
/// names a mood word it should boost. Quiet moods also drop loud genres by
/// name, so a hardstyle remix cannot land in Calm or Focus.
bool moodAllowed(SourceTrack track, Mood mood) {
  final text = track.searchableText;
  if (_softMoods.contains(mood) && _loudGenres.any(text.contains)) {
    return false;
  }
  final avoidHit = mood.avoid.any(text.contains);
  if (!avoidHit) return true;
  return mood.boost.any(text.contains);
}

/// Every hard gate of the My Space wave in one place.
///
/// A track that fails here never enters the buffer, so no amount of score can
/// bring it back into the queue.
bool passesWaveFilters(
  SourceTrack track, {
  required Mood mood,
  required VocalFilter vocal,
  required LanguageFilter language,
  bool russianContext = false,
}) {
  if (!isRecommendable(track, mood)) return false;
  if (!passesPopularity(track)) return false;
  if (!languageAllowed(
    track,
    language,
    vocal,
    russianContext: russianContext,
  )) {
    return false;
  }
  if (!vocalAllowed(track, vocal)) return false;
  if (!moodAllowed(track, mood)) return false;
  return true;
}

/// CJK letters: kana, Chinese ideographs and Hangul.
final RegExp _cjk = RegExp(r'[\u3040-\u30FF\u4E00-\u9FFF\uAC00-\uD7AF]');
final RegExp _cyrillic = RegExp(r'[а-яёА-ЯЁ]');
final RegExp _latin = RegExp(r'[a-z]');

/// `true` when [value] contains at least one Cyrillic letter.
bool containsCyrillic(String value) => _cyrillic.hasMatch(value);

/// Russian-speaking artists whose names are usually written in Latin.
const List<String> _knownRussianLatinArtists = [
  'miyagi',
  'andy panda',
  'gone fludd',
  'pharaoh',
  'kizaru',
  'markul',
  'og buda',
  'big baby tape',
  'lizer',
  'face',
  'morgenshtern',
  'basta',
  't-fest',
  'skriptonit',
];

/// `true` when the artist is a known Russian-speaking act with a Latin name.
bool looksRussianArtist(String artist) {
  final normalized = normalizeText(artist);
  if (normalized.isEmpty) return false;
  for (final name in _knownRussianLatinArtists) {
    if (normalized.contains(name)) return true;
  }
  return false;
}

/// `true` when the track counts as Russian for the Russian language filter.
///
/// Cyrillic anywhere in the metadata (title, artist, album, genre, tags,
/// description) is enough. A track found by a Russian query or in the RU
/// chart also counts, even when the artist writes the name in Latin.
bool isRussianTrack(SourceTrack track, {bool russianContext = false}) {
  if (russianContext) return true;
  if (_cyrillic.hasMatch(track.searchableText)) return true;
  return looksRussianArtist(track.artist);
}

/// Hard language gate for the My Space wave.
///
/// The filter is not a score hint here: a track that does not fit the chosen
/// language never enters the queue. A Russian wave drops every track with CJK
/// letters and accepts a track when Cyrillic is in its metadata, when it comes
/// from a Russian query or chart, or when the artist is a known Russian act
/// with a Latin name. Only clearly foreign tracks are dropped. A foreign wave
/// drops tracks where Cyrillic letters dominate Latin ones.
bool languageAllowed(
  SourceTrack track,
  LanguageFilter language,
  VocalFilter vocal, {
  bool russianContext = false,
}) {
  final haystack = '${track.title} ${track.artist}';
  final hasCjk = _cjk.hasMatch(haystack);
  final cyrillic = _cyrillic.allMatches(haystack).length;
  final latin = _latin.allMatches(haystack.toLowerCase()).length;
  switch (language) {
    case LanguageFilter.ru:
      if (hasCjk) return false;
      if (cyrillic > 0) return true;
      return isRussianTrack(track, russianContext: russianContext);
    case LanguageFilter.foreign:
      return cyrillic <= latin;
    case LanguageFilter.any:
      return true;
  }
}

/// Score of one track for the My Space selection (spec 8.3, `matchScore`).
///
/// The score is additive and roughly in the 0..12 range. Higher is better.
int matchScore({
  required SourceTrack track,
  required Set<String> likedArtists,
  required Set<String> historyArtists,
  required Set<String> likedTitles,
  required Mood mood,
  VocalFilter vocal = VocalFilter.any,
  LanguageFilter language = LanguageFilter.any,
  Familiarity familiarity = Familiarity.balance,
  Set<String> favoriteGenres = const <String>{},
  int likesCount = 0,
  Map<String, DateTime>? likedDates,
  DateTime? now,
  int duplicateCount = 0,
  String? previousArtist,
  bool likedHasInstrumental = false,
}) {
  var score = 0;
  final artist = normalizeText(track.artist);
  final title = normalizeText(track.title);
  // Genre, tags and description are weak hints, but they help when the title
  // says nothing about the sound.
  final haystack = track.searchableText;

  // The same song re-uploaded by other people must not fill the wave.
  score -= duplicateCount * 4;

  // Official studio tracks (ATV / Songs category) beat reuploads and clips.
  if (track.isOfficial) score += 6;

  // Popular tracks are much stronger candidates; unknown counts stay neutral.
  // Tracks under 1 000 plays never pass the hard gate in passesWaveFilters.
  final plays = track.playCount;
  if (plays != null) {
    if (plays >= 10000000) {
      score += 10;
    } else if (plays >= 1000000) {
      score += 7;
    } else if (plays >= 100000) {
      score += 4;
    } else if (plays >= 10000) {
      score += 2;
    } else if (plays >= 1000) {
      score += 1;
    }
  }

  // Two tracks by the same artist in a row make the wave feel repetitive.
  if (previousArtist != null &&
      previousArtist.isNotEmpty &&
      artist == previousArtist) {
    score -= 2;
  }

  if (likedArtists.contains(artist)) {
    score += 4;
    // Recency boost: recent likes weigh more than month-old ones.
    final reference = now ?? DateTime.now();
    final likedAt = likedDates?[artist];
    if (likedAt != null) {
      final days = reference.difference(likedAt).inDays.abs();
      if (days <= 7) {
        score += 3;
      } else if (days <= 14) {
        score += 2;
      } else if (days <= 30) {
        score += 1;
      }
    }
  }
  if (historyArtists.contains(artist)) score += 2;
  if (likedArtists.contains(artist) && historyArtists.contains(artist)) {
    score += 1;
  }

  // A feature or a remix credits the liked artist in the title.
  for (final likedArtist in likedArtists) {
    if (likedArtist.length > 2 && title.contains(likedArtist)) {
      score += 3;
      break;
    }
  }

  for (final likedTitle in likedTitles) {
    final words = likedTitle.split(' ').where((word) => word.length > 3);
    for (final word in words) {
      if (title.contains(word)) {
        score += 1;
        break;
      }
    }
  }

  var boostHits = 0;
  for (final word in mood.boost) {
    if (haystack.contains(word)) boostHits++;
  }
  score += boostHits.clamp(0, 3);
  // A track that names no mood word at all is a weak fit. Neutral mode has
  // no mood words, so it must not lose points for that.
  if (mood != Mood.any && boostHits == 0) score -= 2;

  // Anti-instrumental penalty: when the likes have no piano/ambient music,
  // quiet instrumental tracks must not crowd out normal songs. Explicit
  // Calm and Focus moods still want them, so they are exempt.
  if (!likedHasInstrumental && mood != Mood.calm && mood != Mood.focus) {
    for (final word in _instrumentalPenaltyWords) {
      if (haystack.contains(word)) {
        score -= 4;
        break;
      }
    }
  }

  for (final word in mood.avoid) {
    if (haystack.contains(word)) score -= 3;
  }

  final duration = track.duration;
  if (duration != null && duration >= mood.shortest) {
    score += 1;
    if (duration >= const Duration(minutes: 2) &&
        duration <= const Duration(minutes: 7)) {
      score += 1;
    }
  }

  // Vocal character filter.
  switch (vocal) {
    case VocalFilter.vocal:
      if (haystack.contains('vocal') || haystack.contains('feat')) {
        score += 2;
      }
    case VocalFilter.remix:
      if (haystack.contains('remix') || haystack.contains('mix')) {
        score += 2;
      }
    case VocalFilter.any:
      break;
  }

  // Language filter.
  final hasCyrillic = containsCyrillic(haystack);
  switch (language) {
    case LanguageFilter.ru:
      if (hasCyrillic || looksRussianArtist(track.artist)) score += 2;
    case LanguageFilter.foreign:
      if (!hasCyrillic) score += 2;
    case LanguageFilter.any:
      break;
  }

  // Familiarity filter.
  switch (familiarity) {
    case Familiarity.favorites:
      if (likedArtists.contains(artist)) score += 4;
      if (historyArtists.contains(artist)) score += 2;
    case Familiarity.discover:
      if (!historyArtists.contains(artist) && !likedArtists.contains(artist)) {
        score += 3;
      } else {
        score -= 4;
      }
    case Familiarity.balance:
      break;
  }

  // Favorite genres from onboarding: strong bonus on start, fading with likes.
  final genreWeight = math.max(0.0, 1.0 - likesCount / 25.0);
  if (genreWeight > 0 && favoriteGenres.isNotEmpty) {
    final haystackLower = haystack.toLowerCase();
    for (final genre in favoriteGenres) {
      final keywords = _keywordsForGenre(genre);
      if (keywords.any((word) => haystackLower.contains(word))) {
        score += (4 * genreWeight).round();
      }
    }
  }

  return score;
}

/// Diversity window: at most one track of an artist in this many tracks.
const int artistDiversityWindow = 5;

/// `true` when [artist] may follow [recentArtists] without breaking the
/// artist cap.
///
/// No artist appears twice in a row, and in any [window] consecutive tracks
/// an artist appears at most once. Pass `window: 6` for a tighter ~16% cap.
bool canAddArtist(
  List<String> recentArtists,
  String artist, {
  int window = artistDiversityWindow,
}) {
  final key = normalizeText(artist);
  if (key.isEmpty) return true;
  if (window < 2) return true;
  if (recentArtists.isNotEmpty && recentArtists.last == key) return false;
  final start = math.max(0, recentArtists.length - (window - 1));
  for (var i = start; i < recentArtists.length; i++) {
    if (recentArtists[i] == key) return false;
  }
  return true;
}

/// Instrumental words that get a score penalty when the likes have none.
const List<String> _instrumentalPenaltyWords = [
  'piano',
  'ambient',
  'instrumental',
  'study beats',
  'sleep',
];

/// Keywords associated with an onboarding genre key.
const Map<String, List<String>> _genreKeywords = {
  'pop': ['pop', 'dance', 'hit'],
  'rock': ['rock', 'guitar', 'band'],
  'rap': ['rap', 'hip', 'trap', 'beat'],
  'electronic': ['electro', 'edm', 'synth', 'techno', 'house', 'dance'],
  'phonk': ['phonk', 'drift'],
  'indie': ['indie', 'alternative'],
  'metal': ['metal', 'heavy', 'core'],
  'lofi': ['lofi', 'lo-fi', 'chill'],
  'classical': ['classical', 'orchestra', 'soundtrack', 'piano', 'score'],
  'rnb': ['r&b', 'rnb', 'soul'],
};

List<String> _keywordsForGenre(String genre) =>
    _genreKeywords[genre.toLowerCase()] ?? const <String>[];

/// Vocal character filter for the My Space wave.
///
/// There is no `instrumental` value: SoundCloud metadata cannot tell a real
/// instrumental from a quiet vocal track, so the filter returned random music
/// and was removed instead of pretending to work.
enum VocalFilter { any, vocal, remix }

/// Language filter for the My Space wave.
enum LanguageFilter { any, ru, foreign }

/// Familiarity filter for the My Space wave.
enum Familiarity { favorites, balance, discover }
