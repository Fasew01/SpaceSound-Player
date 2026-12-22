/// One artist found by live artist search or taken from a curated list.
final class ArtistHit {
  /// Creates a hit.
  const ArtistHit({required this.name, this.avatarUrl, this.source = ''});

  /// Artist name shown in the picker and saved to preferences.
  final String name;

  /// Artist photo URL when the source returned one.
  final String? avatarUrl;

  /// Source that produced the hit (`youtube`, `deezer`, `itunes`).
  final String source;
}
