/// Formats a track count with correct Russian (or English) plural forms.
///
/// Russian examples: `1 трек`, `2 трека`, `5 треков`, `21 трек`.
/// English examples: `1 track`, `2 tracks`, `0 tracks`.
String formatTrackCount(int count, {String languageCode = 'ru'}) {
  final absolute = count.abs();
  if (languageCode.toLowerCase().startsWith('en')) {
    final word = absolute == 1 ? 'track' : 'tracks';
    return '$count $word';
  }
  final mod10 = absolute % 10;
  final mod100 = absolute % 100;
  final String word;
  if (mod10 == 1 && mod100 != 11) {
    word = 'трек';
  } else if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    word = 'трека';
  } else {
    word = 'треков';
  }
  return '$count $word';
}
