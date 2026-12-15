/// Minimum play count for tracks in recommendations and playlists.
const int minRecommendPlayCount = 1000;

final RegExp _countPattern = RegExp(
  r'(\d[\d\s\u00A0.,]*)\s*'
  r'(тыс\.?|млн\.?|млрд\.?|k|m|b)?'
  r'(?=\s*(?:просмотр|прослуш|plays?|views?|воспр|слушат|$))',
  caseSensitive: false,
);

/// Parses a play/view count from text like `1.2M views`, `12 тыс.`, `1 234`.
///
/// Returns `null` when the text has no count.
int? parsePlayCount(String? raw) {
  if (raw == null) return null;
  final text = raw.trim();
  if (text.isEmpty) return null;
  final match = _countPattern.firstMatch(text);
  if (match == null) return null;
  final numberRaw = match.group(1)!;
  final suffix = (match.group(2) ?? '').toLowerCase().replaceAll('.', '');
  final number = _parseNumber(numberRaw);
  if (number == null) return null;
  final multiplier = switch (suffix) {
    'k' || 'тыс' => 1000.0,
    'm' || 'млн' => 1000000.0,
    'b' || 'млрд' => 1000000000.0,
    _ => 1.0,
  };
  return (number * multiplier).round();
}

double? _parseNumber(String raw) {
  var value = raw.replaceAll(RegExp(r'[\s\u00A0]'), '');
  if (value.isEmpty) return null;
  // Russian decimal comma or English thousands comma.
  final hasComma = value.contains(',');
  final hasDot = value.contains('.');
  if (hasComma && hasDot) {
    value = value.replaceAll(',', '');
  } else if (hasComma) {
    final parts = value.split(',');
    if (parts.length == 2 && parts[1].length == 3 && parts[0].length <= 3) {
      // `1,234` is a thousands separator in English output.
      value = parts.join();
    } else {
      value = value.replaceAll(',', '.');
    }
  }
  if (value.contains('.')) {
    final parts = value.split('.');
    if (parts.length > 2) {
      // `1.234.567` uses dots as thousands separators.
      value = parts.join();
    } else if (parts[1].length == 3 && parts[0].length <= 3) {
      // `1.234` with a 3-digit tail is a thousands separator.
      value = parts.join();
    }
  }
  return double.tryParse(value);
}
