import 'package:spacesound/features/sources/models/source_track.dart';

/// A track as Audius returns it.
final class AudiusTrack {
  /// Creates a track.
  const AudiusTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.duration = Duration.zero,
    this.artworkUrl,
    this.genre,
    this.tags = const <String>[],
    this.description,
    this.playCount,
    this.isStreamable = true,
  });

  /// Track id (string on Audius).
  final String id;

  /// Track title.
  final String title;

  /// Artist or uploader name.
  final String artist;

  /// Track length.
  final Duration duration;

  /// Square cover image URL, when the source provides one.
  final String? artworkUrl;

  /// Genre as Audius reports it.
  final String? genre;

  /// Tags reported by the source.
  final List<String> tags;

  /// Upload description.
  final String? description;

  /// Play count.
  final int? playCount;

  /// Whether the track can be streamed.
  final bool isStreamable;

  /// `true` for 30-second previews (Audius has none, kept for parity).
  bool get isPreview => duration <= const Duration(seconds: 30);

  /// Converts the hit into the app model.
  SourceTrack toSourceTrack() => SourceTrack(
    source: 'audius',
    id: id,
    title: title,
    artist: artist,
    duration: duration,
    isPreview: isPreview,
    artworkUrl: artworkUrl,
    genre: genre,
    tags: tags,
    description: description,
    playCount: playCount,
  );

  /// Reads a track object. Returns `null` when required fields are missing.
  static AudiusTrack? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    if (id == null) return null;
    final user = json['user'];
    final rawArtwork = json['artwork'] ?? json['artwork_url'];
    final durationMs = json['duration'];
    return AudiusTrack(
      id: '$id',
      title: '${json['title'] ?? ''}',
      artist: user is Map
          ? '${user['name'] ?? user['handle'] ?? 'Audius'}'
          : '${json['artist'] ?? 'Audius'}',
      duration: Duration(
        milliseconds: (durationMs is num) ? durationMs.toInt() : 0,
      ),
      artworkUrl: _artworkUrl(rawArtwork),
      genre: _text(json['genre']),
      tags: _tags(json['tags']),
      description: _text(json['description']),
      playCount: (json['play_count'] as num?)?.toInt(),
      isStreamable: json['is_streamable'] != false,
    );
  }

  static String? _text(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }

  static List<String> _tags(Object? value) {
    if (value is List) {
      return value
          .map((e) => '$e'.trim().toLowerCase())
          .where((tag) => tag.length > 1)
          .toSet()
          .toList(growable: false);
    }
    if (value is String) {
      return value
          .toLowerCase()
          .split(RegExp(r'[\s,]+'))
          .where((tag) => tag.trim().length > 1)
          .toSet()
          .toList(growable: false);
    }
    return const <String>[];
  }

  static String? _artworkUrl(Object? value) {
    if (value is String) return value;
    if (value is Map) {
      for (final key in const ['1000x1000', '480x480', '150x150']) {
        final url = value[key];
        if (url is String && url.isNotEmpty) return url;
      }
      for (final entry in value.entries) {
        if (entry.value is String && (entry.value as String).isNotEmpty) {
          return entry.value as String;
        }
      }
    }
    return null;
  }
}
