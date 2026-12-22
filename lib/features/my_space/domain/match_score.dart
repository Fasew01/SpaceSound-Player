import 'dart:math' as math show max;

import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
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
  String genre = '',
}) {
  if (!isRecommendable(track, mood)) return false;
  if (!passesPopularity(track)) return false;
  if (!genreAllowed(track, genre)) return false;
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

/// Minimum play count for a track to count as a real release in Discover
/// ("Новое"). Unknown counts stay allowed when other quality signals exist.
const int discoverMinPlayCount = 50000;

/// Hard gate for Discover ("Новое").
///
/// Discover must show new-to-user music tied to taste, genres and official
/// releases, never random reuploads or unknown underground uploads. Known
/// artists are filtered separately by the controller.
bool passesDiscoverGate(
  SourceTrack track, {
  bool allowRemixes = false,
  bool verifiedRelease = false,
  bool tasteLinked = false,
  bool hasTasteSeed = false,
}) {
  if (hasReuploadMarkers(track, allowRemixes: allowRemixes)) return false;
  if (isThirdPartyUploader(track)) return false;
  final plays = track.playCount;
  if (plays != null && plays < discoverMinPlayCount) return false;
  final official = isOfficialRelease(track);
  final hasStyle =
      (track.genre != null && track.genre!.trim().isNotEmpty) ||
      track.tags.isNotEmpty;
  // A random upload with no official flag, no catalogue match and no style
  // metadata is underground noise, not a discover recommendation.
  if (!official && !verifiedRelease && !hasStyle && !tasteLinked) return false;
  // With a taste profile, require at least one link to it: a related-radio
  // result, a catalogue match, an official release with style metadata, or
  // explicit taste tags.
  if (hasTasteSeed &&
      !tasteLinked &&
      !verifiedRelease &&
      !(official && hasStyle)) {
    return false;
  }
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

/// Hard genre gate.
///
/// Tracks with explicit conflicting genre metadata are rejected. When the
/// source returns no genre metadata at all (for example an RF MP3 mirror), the
/// adapted genre query already drove the selection, so the candidate stays.
bool genreAllowed(SourceTrack track, String genre) {
  final selected = genre.trim().toLowerCase();
  if (selected.isEmpty) return true;
  final keywords = _keywordsForGenre(selected);
  if (keywords.isEmpty) {
    final term = selected;
    return track.searchableText.contains(term);
  }
  final haystack = track.searchableText.toLowerCase();
  if (keywords.any(haystack.contains)) return true;
  final hasExplicitGenre =
      (track.genre?.trim().isNotEmpty ?? false) || track.tags.isNotEmpty;
  return !hasExplicitGenre;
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
  bool verifiedRelease = false,
  int? releaseDurationDeltaSeconds,
  int artistBias = 0,
  int tagBias = 0,
  bool freshRelease = false,
  bool discoverTasteLinked = false,
  String genre = '',
}) {
  var score = 0;
  // Taste profile bias: negative after dislikes and 25% skips, positive after
  // 75%+ completions and likes.
  score += artistBias + tagBias;
  final artist = normalizeText(track.artist);
  final title = normalizeText(track.title);
  // Co-artist credits like `greyrock, tewiq & madk1d` count for every name.
  final artistKeys = <String>{
    artist,
    for (final part in splitArtists(track.artist)) normalizeText(part),
  }..remove('');
  final likedArtist = artistKeys.any(likedArtists.contains);
  final historyArtist = artistKeys.any(historyArtists.contains);
  // Genre, tags and description are weak hints, but they help when the title
  // says nothing about the sound.
  final haystack = track.searchableText;

  // The same song re-uploaded by other people must not fill the wave.
  score -= duplicateCount * 4;

  // Official studio tracks (ATV / Songs category) beat reuploads and clips.
  if (track.isOfficial) {
    score += 6;
  } else if (track.isVerified || track.isTopic) {
    score += 4;
  }
  if (isOfficialRelease(track) && !track.isOfficial) score += 2;
  if (hasOfficialTitleTag(track)) score += 1;
  // A verified match in the official iTunes / Deezer catalogue is a strong
  // signal that the upload is the real release.
  if (verifiedRelease) score += 5;
  // Reuploads by fan or pirate channels lose points even when the source
  // does not mark them as unofficial. Remixes are allowed only when the user
  // chose the remix character filter.
  final allowRemixes = vocal == VocalFilter.remix;
  if (hasReuploadMarkers(track, allowRemixes: allowRemixes)) {
    score -= 8;
  }
  if (isThirdPartyUploader(track)) score -= 4;
  // A big duration difference from the official release means a cut, an
  // extended upload or another recording.
  if (releaseDurationDeltaSeconds != null && releaseDurationDeltaSeconds > 7) {
    score -= 5;
  }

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

  if (likedArtist) {
    score += 4;
    // Recency boost: recent likes weigh more than month-old ones.
    final reference = now ?? DateTime.now();
    DateTime? likedAt;
    for (final key in artistKeys) {
      final candidate = likedDates?[key];
      if (candidate != null &&
          (likedAt == null || candidate.isAfter(likedAt))) {
        likedAt = candidate;
      }
    }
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
  if (historyArtist) score += 2;
  if (likedArtist && historyArtist) {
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
      if (likedArtist) score += 4;
      if (historyArtist) score += 2;
    case Familiarity.discover:
      if (!historyArtist && !likedArtist) {
        score += 3;
      } else {
        score -= 4;
      }
      // Discover rewards fresh official releases tied to the taste profile
      // and pushes random unofficial uploads down.
      if (freshRelease) score += 4;
      if (discoverTasteLinked) score += 3;
      if (isOfficialRelease(track)) {
        score += 2;
      } else if (!verifiedRelease) {
        score -= 3;
      }
    case Familiarity.balance:
      break;
  }

  // Favorite genres from onboarding: strong bonus on start, fading with likes.
  final genreWeight = math.max(0.0, 1.0 - likesCount / 25.0);
  if (genreWeight > 0 && favoriteGenres.isNotEmpty) {
    if (favoriteGenreHits(track, favoriteGenres) > 0) {
      score += (4 * genreWeight).round();
    }
  }
  if (genre.trim().isNotEmpty && genreAllowed(track, genre)) {
    final keywords = _keywordsForGenre(genre.trim().toLowerCase());
    if (keywords.any(track.searchableText.contains)) score += 4;
  }

  return score;
}

/// Number of favorite genres whose keywords appear in [track]'s metadata.
int favoriteGenreHits(SourceTrack track, Set<String> favoriteGenres) {
  if (favoriteGenres.isEmpty) return 0;
  final haystack = track.searchableText.toLowerCase();
  var hits = 0;
  for (final genre in favoriteGenres) {
    final keywords = _keywordsForGenre(genre);
    if (keywords.any((word) => haystack.contains(word))) hits++;
  }
  return hits;
}

/// Diversity window: at most one track of an artist in this many tracks.
const int artistDiversityWindow = 6;

/// Maximum number of tracks by one artist inside a single batch of
/// [artistBatchSize] emitted tracks. Liked artists may appear twice; every
/// other artist only once.
const int artistBatchSize = 12;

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
