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
    this.genre,
    this.tags = const <String>[],
    this.description,
    this.playCount,
    this.isOfficial = false,
    this.isVerified = false,
    this.isTopic = false,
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

  /// Genre as the source reports it, when known.
  final String? genre;

  /// Tags reported by the source, lower case.
  final List<String> tags;

  /// Upload description. Used only for filter hints, never shown raw.
  final String? description;

  /// Play count as the source reports it, when known.
  final int? playCount;

  /// `true` for official studio tracks (YouTube Music `MUSIC_VIDEO_TYPE_ATV`).
  final bool isOfficial;

  /// `true` when the source marks the uploader as verified.
  final bool isVerified;

  /// `true` for an auto-generated `Artist - Topic` channel.
  final bool isTopic;

  /// Everything that can describe the sound: title, artist, album, genre,
  /// tags and description in one lower-case string.
  String get searchableText => [
    title,
    artist,
    album ?? '',
    genre ?? '',
    tags.join(' '),
    description ?? '',
  ].join(' ').toLowerCase();

  /// `true` for compilations and DJ mixes (spec 8.3).
  ///
  /// A remix is not a compilation. The old `contains('mix')` check dropped
  /// every remix, so word boundaries are used now.
  bool get isCompilation {
    final title = this.title.toLowerCase();
    if (title.contains('★') || title.contains('•')) return true;
    return RegExp(r'\b(megamix|mashup|mixtape|compilation|dj mix)\b')
        .hasMatch(title);
  }

  /// Copy with changed display fields.
  SourceTrack copyWith({
    String? title,
    String? artist,
    String? album,
    Duration? duration,
    bool? isPreview,
    String? artworkUrl,
    String? genre,
    List<String>? tags,
    String? description,
    int? playCount,
    bool? isOfficial,
    bool? isVerified,
    bool? isTopic,
  }) => SourceTrack(
    source: source,
    id: id,
    title: title ?? this.title,
    artist: artist ?? this.artist,
    album: album ?? this.album,
    duration: duration ?? this.duration,
    isPreview: isPreview ?? this.isPreview,
    artworkUrl: artworkUrl ?? this.artworkUrl,
    genre: genre ?? this.genre,
    tags: tags ?? this.tags,
    description: description ?? this.description,
    playCount: playCount ?? this.playCount,
    isOfficial: isOfficial ?? this.isOfficial,
    isVerified: isVerified ?? this.isVerified,
    isTopic: isTopic ?? this.isTopic,
  );

  /// Reference stored in the queue and the database.
  TrackRef get ref => TrackRef(
    source: source,
    sourceId: id,
    title: title,
    artist: artist,
    duration: duration,
  );

  @override
  String toString() => '$title — $artist ($source:$id)';
}
