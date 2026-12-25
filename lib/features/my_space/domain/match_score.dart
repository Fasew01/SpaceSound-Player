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

  /// Sleep and relaxation soundscape: noise colours, rain, storm, ocean,
  /// fireplace and sleepy ambient. Regular vocal/beat songs are excluded.
  sleep(
    genre: 'sleep sounds',
    boost: [
      'sleep',
      'white noise',
      'brown noise',
      'pink noise',
      'noise',
      'rain',
      'thunder',
      'storm',
      'ocean',
      'wave',
      'sea',
      'water',
      'fireplace',
      'fire',
      'crackl',
      'ambient',
      'calm',
      'relax',
      'meditation',
      'nature',
      'binaural',
      'soundscape',
      'lullaby',
      'dream',
      'soothing',
      'smooth',
      'spa',
      'massage',
      'night',
    ],
    avoid: [
      'hardcore',
      'metal',
      'dubstep',
      'trap',
      'party',
      'dance',
      'remix',
      'beat',
      'vocal',
      'feat',
      'rock',
      'rap',
    ],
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

/// `true` when a candidate may match a track whose artist name and title are
/// the same words (`Нервы — Нервы`).
///
/// A single shared word used to score as both the title and the artist, so
/// `Нервы - Батареи (Live)` passed the check and replaced the self-titled song.
/// For such tracks the candidate title must name only the same words, so a
/// different song after the artist name is rejected.
bool selfTitledMatchAllowed({
  required String title,
  required String artist,
  required String candidateTitle,
  required String candidateArtist,
}) {
  final key = normalizeText(title);
  if (key.isEmpty || key != normalizeText(artist)) return true;
  final wantedWords = key.split(' ').where((word) => word.isNotEmpty).toSet();
  final candidateWords = normalizeText(candidateTitle)
      .split(' ')
      .where((word) => word.isNotEmpty)
      .toList(growable: false);
  if (candidateWords.isEmpty) return false;
  return candidateWords.every(wantedWords.contains);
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

/// Remix/variant markers used to keep variants out of the cold-start pool.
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

/// `true` when the title marks a remix/edit/sped-up variant.
bool isRemixTrack(SourceTrack track) {
  final title = track.title.toLowerCase();
  return _remixHints.any(title.contains);
}

/// Background/technical filler that must never seed a cold start.
///
/// The log showed the cold start pulling Kevin MacLeod and Jason Stephenson
/// "Deep Sleep Music" stock tracks; those are production-library filler, not
/// an artist the user asked to hear.
final RegExp _coldStartFillerArtist = RegExp(
  r'\b(kevin\s+macleod|jason\s+stephenson|production\s+music|background\s+music)\b',
  caseSensitive: false,
);
final RegExp _coldStartFillerTitle = RegExp(
  r'\b(background\s+music|royalty[\s-]?free|production\s+music|stock\s+music|'
  r'no\s+copyright|music\s+for\s+videos|test\s+tone|sine\s+wave(?:s)?|'
  r'tuning\s+note|calibration|sound\s+effect|sfx|deep\s+sleep\s+music)\b',
  caseSensitive: false,
);

/// `true` for stock/background/technical filler tracks.
bool isColdStartFiller(SourceTrack track) {
  if (_coldStartFillerArtist.hasMatch(track.artist)) return true;
  if (_coldStartFillerTitle.hasMatch(track.title)) return true;
  return false;
}

/// `true` when a track may enter the recommendation queue (spec 4.7).
///
/// Clips under 45 seconds are teasers, not music. In normal modes long
/// tracks are dropped above 8 minutes; the Sleep preset is exempt because
/// sleep noise/ambient pieces are routinely 10+ minutes long. Loops and
/// full-album reuploads are dropped as junk.
bool isRecommendable(SourceTrack track, Mood mood) {
  if (track.isPreview || track.isCompilation) return false;
  if (isNonMusicTrack(track)) return false;
  if (mood != Mood.sleep && isColdStartFiller(track)) return false;
  // Long "10 hours" loops are expected in the Sleep soundscape preset; other
  // moods still reject such uploads as junk.
  if (mood != Mood.sleep && _junkTitle.hasMatch(track.title)) return false;
  final duration = track.duration;
  if (duration == null) return true;
  if (duration < const Duration(seconds: 45)) return false;
  if (mood == Mood.sleep) return true;
  return duration <= const Duration(milliseconds: 480000);
}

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

/// Calming sleep-sound markers (noise colours, weather, water, fire, ambient).
const List<String> _sleepKeywords = [
  'sleep',
  'white noise',
  'brown noise',
  'pink noise',
  'noise',
  'rain',
  'thunder',
  'storm',
  'ocean',
  'wave',
  'sea',
  'water',
  'fireplace',
  'fire',
  'crackl',
  'ambient',
  'calm',
  'relax',
  'meditation',
  'nature',
  'binaural',
  'soundscape',
  'lullaby',
  'dream',
  'soothing',
  'smooth',
  'spa',
  'massage',
  'night',
  'дождь',
  'гроза',
  'шум',
  'океан',
  'волн',
  'камин',
  'природ',
  'релакс',
  'медитац',
  'колыбель',
  'для сна',
  'спокой',
];

/// Regular vocal/song/beat markers that never fit the Sleep preset.
final RegExp _sleepRegularMarkers = RegExp(
  r'\b(feat|ft|featuring|vocal|vocals|lyrics|lyric|song|songs|beat|beats|'
  r'rap|trap|dance|party|club|rock|metal|hardcore|dubstep|remix|drums|bass|'
  r'concert|live)\b|песн|вокал|слова|бит|рэп|танц|ремикс',
  caseSensitive: false,
);

/// `true` when the track is calming sleep audio rather than a regular song.
bool isSleepTrack(SourceTrack track) {
  final text = track.searchableText;
  if (_sleepRegularMarkers.hasMatch(text)) return false;
  return _sleepKeywords.any(text.contains);
}

/// Rejects a track whose text names a mood it should avoid, unless it also
/// names a mood word it should boost. Quiet moods also drop loud genres by
/// name, so a hardstyle remix cannot land in Calm or Focus. Sleep takes only
/// calming soundscapes and drops regular vocal/beat tracks.
bool moodAllowed(SourceTrack track, Mood mood) {
  if (mood == Mood.sleep) return isSleepTrack(track);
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
  bool localeRussian = false,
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
    localeRussian: localeRussian,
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

/// Arabic, Hebrew, Indic, Thai, Georgian and other non-Latin scripts that
/// never belong in a Russian profile's related-artist wave.
final RegExp _unsupportedScripts = RegExp(
  r'[\u0590-\u05FF\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF'
  r'\u0900-\u097F\u0980-\u09FF\u0A00-\u0A7F\u0A80-\u0AFF'
  r'\u0B00-\u0B7F\u0B80-\u0BFF\u0C00-\u0C7F\u0C80-\u0CFF'
  r'\u0D00-\u0D7F\u0E00-\u0E7F\u0E80-\u0EFF\u0F00-\u0FFF'
  r'\u1000-\u109F\u10A0-\u10FF\u1200-\u137F\u1780-\u17FF]',
);

/// `true` when [value] contains at least one Cyrillic letter.
bool containsCyrillic(String value) => _cyrillic.hasMatch(value);

/// `true` when [value] contains a non-Latin, non-Cyrillic script.
bool containsUnsupportedScript(String value) =>
    _unsupportedScripts.hasMatch(value) || _cjk.hasMatch(value);

final RegExp _frenchDiacritics = RegExp(r'[àâäçéèêëîïôöùûüÿœ]');
const Set<String> _frenchStopWords = {
  'le',
  'la',
  'les',
  'des',
  'une',
  'et',
  'dans',
  'pour',
  'avec',
  'sur',
  'mon',
  'ma',
  'mes',
  'je',
  'tu',
  'il',
  'elle',
  'nous',
  'vous',
  'ils',
  'ce',
  'cette',
  'qui',
  'que',
  'pas',
  'plus',
  'du',
  'au',
  'aux',
  'sans',
  'sous',
  'comme',
  'tout',
  'tous',
  'toute',
  'est',
  'sont',
  'chanson',
  'francaise',
  'française',
  'nuit',
  'amour',
  'coeur',
  'cœur',
  'reve',
  'rêve',
  'vie',
  'monde',
  'soleil',
  'lune',
  'etoile',
  'étoile',
  'etoiles',
  'étoiles',
};

/// `true` for French-language Latin text, so a Russian profile does not mix
/// random French underground tracks from a related-artist graph.
bool looksFrenchText(String value) {
  if (containsCyrillic(value) || !_latin.hasMatch(value.toLowerCase())) {
    return false;
  }
  if (_frenchDiacritics.hasMatch(value.toLowerCase())) return true;
  final words = normalizeText(value).split(' ').where((w) => w.isNotEmpty);
  var hits = 0;
  for (final word in words) {
    if (_frenchStopWords.contains(word)) hits++;
  }
  return hits >= 2;
}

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
///
/// With [localeRussian] the wave also drops Arabic/Indic/other non-Latin
/// scripts and French-language Latin tracks, so a Russian profile never mixes
/// random non-English underground from a related-artist graph.
bool languageAllowed(
  SourceTrack track,
  LanguageFilter language,
  VocalFilter vocal, {
  bool russianContext = false,
  bool localeRussian = false,
}) {
  final haystack = '${track.title} ${track.artist}';
  final hasCjk = _cjk.hasMatch(haystack);
  final cyrillic = _cyrillic.allMatches(haystack).length;
  final latin = _latin.allMatches(haystack.toLowerCase()).length;
  final russian = isRussianTrack(track, russianContext: russianContext);
  if ((language == LanguageFilter.ru || localeRussian) &&
      !russian &&
      (containsUnsupportedScript(haystack) || looksFrenchText(haystack))) {
    return false;
  }
  switch (language) {
    case LanguageFilter.ru:
      if (hasCjk) return false;
      if (cyrillic > 0) return true;
      return russian;
    case LanguageFilter.foreign:
      if (localeRussian && containsUnsupportedScript(haystack)) return false;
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
  double? coldStartWeight,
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
  bool localeRussian = false,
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
  // Calm, Focus and Sleep moods still want them, so they are exempt.
  if (!likedHasInstrumental &&
      mood != Mood.calm &&
      mood != Mood.focus &&
      mood != Mood.sleep) {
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

  // Sleep prefers long, smooth soundscapes without sharp volume jumps.
  if (mood == Mood.sleep && duration != null) {
    if (duration >= const Duration(minutes: 3)) score += 2;
    if (duration >= const Duration(minutes: 8)) score += 3;
  }
  if (mood == Mood.sleep) {
    if (_sleepSharpWords.any(haystack.contains)) score -= 5;
    if (_sleepSmoothWords.any(haystack.contains)) score += 2;
  }

  // Russian profile favours Cyrillic releases from related artists.
  final cyrillicTrack =
      containsCyrillic(haystack) || looksRussianArtist(track.artist);
  if (localeRussian && cyrillicTrack) score += 4;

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

  // Cold-start boost (favorite genres from onboarding): full strength for an
  // empty profile, zero as soon as the profile has any user signal. With
  // signals the wave is built purely from the artist graph.
  final startWeight = coldStartWeight ?? (likesCount <= 0 ? 1.0 : 0.0);
  if (startWeight > 0 && favoriteGenres.isNotEmpty) {
    if (favoriteGenreHits(track, favoriteGenres) > 0) {
      score += math.max(1, (4 * startWeight).round());
    }
  }
  if (genre.trim().isNotEmpty && genreAllowed(track, genre)) {
    final keywords = _keywordsForGenre(genre.trim().toLowerCase());
    if (keywords.any(track.searchableText.contains)) score += 4;
  }

  return score;
}

const List<String> _sleepSharpWords = [
  'sudden',
  'jump scare',
  'loud',
  'alarm',
  'siren',
  'scream',
  'bang',
  'explosion',
  'honk',
  'horn',
  'shout',
  'yell',
  'резк',
  'крик',
  'сирен',
  'громк',
];

const List<String> _sleepSmoothWords = [
  'smooth',
  'soft',
  'gentle',
  'soothing',
  'calm',
  'relax',
  'slow',
  'fade',
  'no talking',
  'no vocals',
  'continuous',
  'loop',
  '8 hours',
  '10 hours',
  'плащ',
  'плавн',
  'мягк',
  'спокой',
];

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
