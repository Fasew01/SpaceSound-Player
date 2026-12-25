import 'dart:math' as math;

import 'package:spacesound/features/sources/models/source_track.dart';

/// Junk words that never identify the song itself. They are stripped from
/// titles before two uploads are compared.
final RegExp _bracketContent = RegExp(r'[\(\[\{].*?[\)\]\}]');

final RegExp _featTail = RegExp(
  r'\b(?:feat|ft|featuring)\b\.?.*$',
  caseSensitive: false,
);

final RegExp _junkPhrases = RegExp(
  r'\b(?:'
  r'official\s+(?:music\s+)?(?:audio|video)|'
  r'lyric\s+video|lyrics?|'
  r'премьера|клип|'
  r'hd|hq|'
  r'slowed(?:\s*\+\s*reverb)?|reverb|nightcore|bass\s+boosted|8d(?:\s+audio)?|'
  r'speed\s*up|sped\s*up|tiktok\s+version|'
  r'перезалив|слив|'
  r'remix|rmx|'
  r'кавер|karaoke|караоке|минус'
  r')\b',
  caseSensitive: false,
);

final RegExp _topicSuffix = RegExp(
  r'[\s\-–—|]*topic\s*$',
  caseSensitive: false,
);

final RegExp _punctuation = RegExp(r'[^a-zа-я0-9]+');

/// Normalised base text for duplicate comparison: lower case, no brackets,
/// no junk tags (`(Official Audio)`, `[Lyrics]`, `(Slowed)`, `HD`, `премьера`,
/// `клип`, ...), no `feat.` tail, only core words separated by single spaces.
String normalizeForMatch(String value) {
  var text = value.toLowerCase().replaceAll('ё', 'е');
  text = text.replaceAll(_bracketContent, ' ');
  text = text.replaceAll(_topicSuffix, ' ');
  text = text.replaceAll(_featTail, ' ');
  text = text.replaceAll(_junkPhrases, ' ');
  // A trailing `- official audio` or `- live` is a tag, not a song word.
  text = text.replaceAll(
    RegExp(
      r'\s[-–—|]\s(?:official|live|concert|концерт|cover|кавер)\b.*$',
      caseSensitive: false,
    ),
    ' ',
  );
  final words = text.replaceAll(_punctuation, ' ').trim();
  return words.replaceAll(RegExp(r'\s+'), ' ');
}

/// Canonical key for favorite/liked artists: trimmed lower-case name.
///
/// Unlike [normalizeForMatch], punctuation and diacritics stay part of the
/// name so two different artists are never merged just because their names
/// share words after cleaning. When a catalogue [id] is known it is appended
/// to keep source identities distinct.
String favoriteArtistKey(String name, {String? id}) {
  final normalizedName = name.trim().toLowerCase();
  if (normalizedName.isEmpty) return '';
  final normalizedId = (id ?? '').trim().toLowerCase();
  return normalizedId.isEmpty
      ? normalizedName
      : '$normalizedName|$normalizedId';
}

/// `true` when two favorite-artist names refer to the same artist.
///
/// Uses the canonical trimmed lower-case key first, then falls back to the
/// legacy `normalizeForMatch` comparison so rows saved by older versions keep
/// matching punctuation-heavy names such as `Tyler, The Creator`.
bool favoriteArtistNamesMatch(String left, String right) {
  final a = favoriteArtistKey(left);
  final b = favoriteArtistKey(right);
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b) return true;
  final leftBase = normalizeForMatch(left);
  final rightBase = normalizeForMatch(right);
  if (leftBase.isNotEmpty && leftBase == rightBase) return true;
  for (final one in artistKeysOf(left)) {
    for (final other in artistKeysOf(right)) {
      if (one == other) return true;
    }
  }
  return false;
}

/// Separators between co-artists: commas, ampersands, `feat.`/`ft.` and
/// `Artist x Artist`. A slash splits only when surrounded by spaces, so
/// names like `AC/DC` stay whole.
final RegExp _artistSeparator = RegExp(
  r'\s*(?:,'
  r'|&'
  r'|;'
  r'|\s+/\s+'
  r'|\b(?:feat|ft|featuring)\.?\s+'
  r'|\s+[xX×]\s+)'
  r'\s*',
  caseSensitive: false,
);

/// Splits a credit line like `greyrock, tewiq & madk1d` into individual
/// artist names, keeping the original spelling and order.
List<String> splitArtists(String raw) {
  final out = <String>[];
  final seen = <String>{};
  for (final part in raw.split(_artistSeparator)) {
    final name = part.trim();
    if (name.isEmpty) continue;
    final key = name.toLowerCase();
    if (seen.add(key)) out.add(name);
  }
  if (out.isEmpty) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? const <String>[] : <String>[trimmed];
  }
  return out;
}

/// Normalised keys of every artist in a credit line.
Set<String> artistKeysOf(String raw) {
  final keys = <String>{};
  for (final name in splitArtists(raw)) {
    final key = normalizeForMatch(name);
    if (key.isNotEmpty) keys.add(key);
  }
  final full = normalizeForMatch(raw);
  if (full.isNotEmpty) keys.add(full);
  return keys;
}

/// `true` when two credit lines share at least one artist name.
bool artistsMatch(String left, String right) {
  final a = artistKeysOf(left);
  final b = artistKeysOf(right);
  if (a.isEmpty || b.isEmpty) return false;
  for (final one in a) {
    for (final other in b) {
      if (one == other || one.contains(other) || other.contains(one)) {
        return true;
      }
    }
  }
  return false;
}

/// `true` only when [candidate] is [wanted] itself or lists it as a joined
/// artist (`Aarne, Big Baby Tape`, `Aarne feat. ...`, `Aarne & ...`).
///
/// A different person whose name merely starts with the wanted name
/// (`Aarne Pelkonen` for `Aarne`) never matches.
bool artistCreditMatches(String candidate, String wanted) {
  final wantedKey = normalizeForMatch(wanted);
  if (wantedKey.isEmpty) return false;
  if (normalizeForMatch(candidate) == wantedKey) return true;
  for (final part in splitArtists(candidate)) {
    if (normalizeForMatch(part) == wantedKey) return true;
  }
  for (final part in splitArtists(wanted)) {
    if (normalizeForMatch(part) == wantedKey) continue;
  }
  // A page name with several artists matches a credit that lists all of them.
  final wantedParts = splitArtists(wanted)
      .map(normalizeForMatch)
      .where((key) => key.isNotEmpty)
      .toSet();
  if (wantedParts.length > 1) {
    final candidateParts = splitArtists(candidate)
        .map(normalizeForMatch)
        .where((key) => key.isNotEmpty)
        .toSet();
    if (candidateParts.containsAll(wantedParts)) return true;
  }
  return false;
}

/// Primary artist without featured guests, or the same normalised text.
String primaryArtistKey(String artist) {
  final parts = splitArtists(artist);
  final first = parts.isEmpty ? artist : parts.first;
  final normalized = normalizeForMatch(first);
  return normalized.isEmpty ? normalizeForMatch(artist) : normalized;
}

/// Base `normalizedArtist|normalizedTitle` fingerprint of [track].
String trackFingerprint(SourceTrack track) =>
    '${normalizeForMatch(track.artist)}|${normalizeForMatch(track.title)}';

/// Fingerprint built from raw artist/title strings.
String fingerprintOf(String artist, String title) =>
    '${normalizeForMatch(artist)}|${normalizeForMatch(title)}';

/// Splits a YouTube-style `Artist - Title` title into its two parts.
///
/// Returns `null` when the title has no separator or the halves are empty.
({String artist, String title})? splitArtistTitle(
  String rawArtist,
  String rawTitle,
) {
  final parts = rawTitle.split(RegExp(r'\s+[-–—]\s+'));
  if (parts.length < 2) return null;
  final left = parts.first.trim();
  final right = parts.skip(1).join(' - ').trim();
  if (left.isEmpty || right.isEmpty) return null;
  if (normalizeForMatch(right).isEmpty) return null;
  return (artist: left, title: right);
}

/// All fingerprints of [track]: the raw pair plus the derived pair when the
/// title starts with `Artist - `.
Set<String> trackFingerprints(SourceTrack track) {
  final out = <String>{trackFingerprint(track)};
  final derived = splitArtistTitle(track.artist, track.title);
  if (derived != null) {
    out.add(fingerprintOf(derived.artist, derived.title));
  }
  return out;
}

/// Levenshtein edit distance between two strings.
int levenshteinDistance(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var previous = List<int>.generate(b.length + 1, (i) => i);
  var current = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    current[0] = i;
    final ca = a.codeUnitAt(i - 1);
    for (var j = 1; j <= b.length; j++) {
      final cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
      final deletion = previous[j] + 1;
      final insertion = current[j - 1] + 1;
      final substitution = previous[j - 1] + cost;
      current[j] = math.min(math.min(deletion, insertion), substitution);
    }
    final swap = previous;
    previous = current;
    current = swap;
  }
  return previous[b.length];
}

/// Similarity from 0 to 1 based on edit distance.
double levenshteinSimilarity(String a, String b) {
  if (a.isEmpty && b.isEmpty) return 1;
  final maxLength = math.max(a.length, b.length);
  if (maxLength == 0) return 1;
  return 1 - levenshteinDistance(a, b) / maxLength;
}

/// Jaccard similarity of the word sets of [a] and [b].
double jaccardSimilarity(String a, String b) {
  final aWords = a.split(' ').where((word) => word.isNotEmpty).toSet();
  final bWords = b.split(' ').where((word) => word.isNotEmpty).toSet();
  if (aWords.isEmpty && bWords.isEmpty) return 1;
  if (aWords.isEmpty || bWords.isEmpty) return 0;
  final shared = aWords.intersection(bWords).length;
  final union = aWords.union(bWords).length;
  return union == 0 ? 0 : shared / union;
}

/// `true` when both strings have numbers and the number sets differ.
///
/// "Track 1" and "Track 2" are different songs, not a typo of one title.
bool _differentNumbers(String a, String b) {
  final aNumbers = RegExp(r'\d+').allMatches(a).map((m) => m[0]).toSet();
  final bNumbers = RegExp(r'\d+').allMatches(b).map((m) => m[0]).toSet();
  if (aNumbers.isEmpty || bNumbers.isEmpty) return false;
  return aNumbers.length != bNumbers.length || !aNumbers.containsAll(bNumbers);
}

/// `true` when two normalised titles describe the same song.
bool titlesSimilar(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b) return true;
  if (_differentNumbers(a, b)) return false;
  if (jaccardSimilarity(a, b) >= 0.6) return true;
  if (math.min(a.length, b.length) >= 8 &&
      levenshteinSimilarity(a, b) >= 0.88) {
    return true;
  }
  return false;
}

/// `true` when two normalised artist names describe the same act.
bool artistsSimilar(String a, String b) {
  if (a.isEmpty || b.isEmpty) return a == b;
  if (a == b) return true;
  if (_differentNumbers(a, b)) return false;
  if (jaccardSimilarity(a, b) >= 0.5) return true;
  return math.min(a.length, b.length) >= 5 &&
      levenshteinSimilarity(a, b) >= 0.85;
}

/// `true` when the two durations are within [tolerance] seconds.
bool durationClose(Duration? a, Duration? b, {int tolerance = 5}) {
  if (a == null || b == null) return false;
  return (a.inSeconds - b.inSeconds).abs() <= tolerance;
}

bool _durationCompatible(Duration? a, Duration? b, int tolerance) {
  if (a == null || b == null) return true;
  return durationClose(a, b, tolerance: tolerance);
}

/// `true` when two hits describe the same recording, even when one of them
/// is a re-upload by another channel with extra tags in the title.
bool areLikelySameTrack(
  SourceTrack a,
  SourceTrack b, {
  int durationTolerance = 5,
}) {
  if (a.source == b.source && a.id == b.id) return true;

  final aPairs = _pairs(a);
  final bPairs = _pairs(b);
  for (final left in aPairs) {
    for (final right in bPairs) {
      if (!titlesSimilar(left.title, right.title)) continue;
      if (!artistsSimilar(left.artist, right.artist)) continue;
      if (!_durationCompatible(a.duration, b.duration, durationTolerance)) {
        continue;
      }
      return true;
    }
  }

  // Same song on a different channel: exact title and close duration, when at
  // least one upload is a reupload or has reupload tags.
  final aTitle = normalizeForMatch(a.title);
  final bTitle = normalizeForMatch(b.title);
  if (aTitle.isNotEmpty &&
      aTitle == bTitle &&
      durationClose(a.duration, b.duration, tolerance: durationTolerance)) {
    final reupload = hasReuploadMarkers(a) || hasReuploadMarkers(b);
    if (reupload && (!isOfficialRelease(a) || !isOfficialRelease(b))) {
      return true;
    }
  }
  return false;
}

List<({String artist, String title})> _pairs(SourceTrack track) {
  final out = <({String artist, String title})>[
    (
      artist: normalizeForMatch(track.artist),
      title: normalizeForMatch(track.title),
    ),
  ];
  final derived = splitArtistTitle(track.artist, track.title);
  if (derived != null) {
    out.add((
      artist: normalizeForMatch(derived.artist),
      title: normalizeForMatch(derived.title),
    ));
  }
  return out;
}

/// Words in brackets or at the end of a title that mean a fan upload.
const List<String> _strongReuploadMarkers = <String>[
  'slowed',
  'reverb',
  'nightcore',
  'bass boosted',
  '8d audio',
  'tiktok version',
  'speed up',
  'sped up',
  'перезалив',
  'слив',
  'караоке',
  'karaoke',
];

const List<String> _remixMarkers = <String>['remix', 'rmx'];

final RegExp _strongMarkerPattern = RegExp(
  r'\b(?:' +
      _strongReuploadMarkers
          .map((word) => RegExp.escape(word).replaceAll(r'\ ', r'\s+'))
          .join('|') +
      r')\b',
  caseSensitive: false,
);

final RegExp _suffixMarkerPattern = RegExp(
  r'(?:^|[\s\-–—|])(?:live|concert|концерт|cover|кавер|remix|rmx|минус|'
  r'instrumental|acoustic|slowed|reverb|nightcore|karaoke|караоке|'
  r'speed\s*up|sped\s*up|bass\s+boosted|8d)\s*$',
  caseSensitive: false,
);

final RegExp _bracketMarkerPattern = RegExp(
  r'[\(\[\{][^\)\]\}]*\b(?:live|concert|концерт|cover|кавер|remix|rmx|'
  r'минус|instrumental|acoustic|slowed|reverb|nightcore|karaoke|караоке|'
  r'speed\s*up|sped\s*up|bass\s+boosted|8d)\b[^\)\]\}]*[\)\]\}]',
  caseSensitive: false,
);

final RegExp _coverPhrase = RegExp(
  r'\b(?:кавер\s+на|cover\s+(?:by|of)|\bcover\b\s*$)',
  caseSensitive: false,
);

/// `true` when the title or uploader carries re-upload / fan-edit markers.
///
/// [allowRemixes] is set when the User chose the remix character filter:
/// remix, cover and speed edits then stay allowed and are not penalised.
bool hasReuploadMarkers(SourceTrack track, {bool allowRemixes = false}) {
  final text = '${track.title} ${track.artist}'.toLowerCase();
  if (text.trim().isEmpty) return false;

  if (!allowRemixes && _strongMarkerPattern.hasMatch(text)) return true;
  if (!allowRemixes && _suffixMarkerPattern.hasMatch(track.title.trim())) {
    return true;
  }
  if (!allowRemixes && _bracketMarkerPattern.hasMatch(track.title)) return true;

  if (!allowRemixes) {
    for (final marker in _remixMarkers) {
      if (marker.length < 3) continue;
      if (RegExp(r'\b' + marker + r'\b').hasMatch(text)) return true;
    }
  }
  // Always a reupload signal, even for a remix wave.
  if (RegExp(r'\b(перезалив|слив)\b').hasMatch(text)) return true;
  if (_coverPhrase.hasMatch('${track.title} ${track.artist}')) {
    return !allowRemixes;
  }
  return false;
}

final RegExp _officialChannelPattern = RegExp(
  r'(?:^|\s-\s|[\s_])(?:official|official\s+channel|vevo|официальный)\b',
  caseSensitive: false,
);

/// `true` for an official artist release: YouTube Music song/ATV, a `Topic`
/// channel, a verified flag or an official/VEVO channel name.
bool isOfficialRelease(SourceTrack track) {
  if (track.isOfficial || track.isVerified || track.isTopic) return true;
  final artist = track.artist.trim().toLowerCase();
  if (artist.isEmpty) return false;
  if (RegExp(r'-\s*topic$').hasMatch(artist)) return true;
  if (_officialChannelPattern.hasMatch(artist)) return true;
  return false;
}

/// `true` when the title names an artist different from the uploader channel.
///
/// YouTube reuploads often have `Real Artist - Song Title` as the title while
/// the uploader is a random account. A mismatch costs points in the ranking.
bool isThirdPartyUploader(SourceTrack track) {
  if (isOfficialRelease(track)) return false;
  final derived = splitArtistTitle(track.artist, track.title);
  if (derived == null) return false;
  final left = normalizeForMatch(derived.artist);
  final uploader = normalizeForMatch(track.artist);
  if (left.isEmpty || uploader.isEmpty) return false;
  return !artistsSimilar(left, uploader);
}

/// Soft evidence that the title itself says "official audio/video".
bool hasOfficialTitleTag(SourceTrack track) {
  final title = track.title.toLowerCase();
  return RegExp(
    r'\b(?:official\s+(?:music\s+)?(?:audio|video)|премьера\s+клипа)\b',
  ).hasMatch(title);
}
