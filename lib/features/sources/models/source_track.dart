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

  /// Reference stored in the queue and the database.
  TrackRef get ref => TrackRef(source: source, sourceId: id);

  @override
  String toString() => '$title — $artist ($source:$id)';
}
