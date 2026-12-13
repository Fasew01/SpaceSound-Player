import 'package:spacesound/core/audio/audio_engine.dart';

/// A track found in some source. Only the id is persisted, never a stream URL.
final class SourceTrack {
  /// Creates a track hit.
  const SourceTrack({
    required this.source,
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.duration,
    this.isPreview = false,
    this.artworkUrl,
  });

  /// Source name, for example `soundcloud`.
  final String source;

  /// Track id inside the source.
  final String id;

  /// Track title.
  final String title;

  /// Artist or uploader name.
  final String artist;

  /// Album, when the source knows it.
  final String? album;

  /// Track length, when known.
  final Duration? duration;

  /// `true` for 30-second previews (SoundCloud `SNIP`); not played in Auto.
  final bool isPreview;

  /// Square cover image URL, when the source provides one.
  final String? artworkUrl;

  /// `true` for compilations, mixes and long uploads (spec 8.3, search).
  bool get isCompilation {
    final title = this.title.toLowerCase();
    const markers = ['★', '•', 'mashup', 'megamix', 'mix', 'compilation'];
    if (markers.any(title.contains)) return true;
    final duration = this.duration;
    return duration != null && duration > const Duration(minutes: 8);
  }

  /// Reference stored in the queue and the database.
  TrackRef get ref => TrackRef(source: source, sourceId: id);

  @override
  String toString() => '$title — $artist ($source:$id)';
}
