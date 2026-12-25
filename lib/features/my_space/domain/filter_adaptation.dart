import 'package:spacesound/features/my_space/domain/match_score.dart';

/// Query word that steers a source towards the selected genre.
const Map<String, String> _genreQueryTerms = <String, String>{
  'pop': 'pop',
  'rock': 'rock',
  'rap': 'rap',
  'electronic': 'electronic',
  'phonk': 'phonk',
  'indie': 'indie',
  'metal': 'metal',
  'lofi': 'lofi',
  'classical': 'classical',
  'rnb': 'rnb',
};

/// Human readable query term for a stored genre key.
String genreQueryTerm(String genre) {
  final key = genre.trim().toLowerCase();
  if (key.isEmpty) return '';
  return _genreQueryTerms[key] ?? key;
}

/// Adapts [baseQuery] so every recommendation source receives the active
/// filters either as native parameters or as explicit query terms.
///
/// Sources without native mood/vocal/language/familiarity parameters still
/// get a visible query change. Hard client-side gates in [passesWaveFilters]
/// and [matchScore] then guarantee that no filter is silently ignored.
String adaptRecommendationQuery(
  String baseQuery, {
  required String sourceKind,
  required Mood mood,
  required VocalFilter vocal,
  required LanguageFilter language,
  required Familiarity familiarity,
  String genre = '',
}) {
  final parts = <String>[];
  final seen = <String>{};
  void add(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    final key = trimmed.toLowerCase();
    if (!seen.add(key)) return;
    parts.add(trimmed);
  }

  add(baseQuery);
  var lowered = baseQuery.toLowerCase();

  if (mood == Mood.sleep) {
    // Sleep is a soundscape preset, not a song mood: steer queries to calming
    // noise/weather/ambient audio instead of regular vocal or beat music.
    for (final term in const [
      'sleep sounds',
      'white noise',
      'brown noise',
      'pink noise',
      'rain sounds',
      'thunderstorm sounds',
      'ocean waves',
      'fireplace crackling',
      'sleepy ambient',
    ]) {
      add(term);
    }
    return parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  final genreTerm = genreQueryTerm(genre);
  if (genreTerm.isNotEmpty && !lowered.contains(genreTerm)) {
    add(genreTerm);
    lowered = parts.join(' ').toLowerCase();
  }

  if (mood != Mood.any) {
    final moodTerm = mood.genre.trim();
    if (moodTerm.isNotEmpty && !lowered.contains(moodTerm.toLowerCase())) {
      add(moodTerm);
      lowered = parts.join(' ').toLowerCase();
    }
  }

  switch (vocal) {
    case VocalFilter.remix:
      if (!RegExp(r'\bremix\b').hasMatch(lowered)) add('remix');
    case VocalFilter.vocal:
      if (!RegExp(r'\bvocal').hasMatch(lowered)) add('vocals');
    case VocalFilter.any:
      break;
  }

  switch (language) {
    case LanguageFilter.ru:
      if (!containsCyrillic(baseQuery) && !lowered.contains('русск')) {
        add('русский');
      }
    case LanguageFilter.foreign:
      if (!lowered.contains('english')) add('english');
    case LanguageFilter.any:
      break;
  }

  switch (familiarity) {
    case Familiarity.discover:
      if (!RegExp(r'\bnew\b').hasMatch(lowered) && !lowered.contains('нов')) {
        add('new');
      }
    case Familiarity.favorites:
      if (!RegExp(r'\bhits\b').hasMatch(lowered)) add('hits');
    case Familiarity.balance:
      break;
  }

  // The source kind is part of the signature so callers can keep a stable
  // per-source adaptation even if a source later adds native parameters.
  final adapted = parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return sourceKind.isEmpty ? adapted : adapted;
}
