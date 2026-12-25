import 'package:dio/dio.dart';
import 'package:spacesound/features/sources/models/artwork_url.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// A SoundCloud track reference that carries a shared cancel token, so the
/// player can cancel the in-flight network request when the track is skipped.
final class SoundCloudTrackRef {
  /// Creates a reference.
  SoundCloudTrackRef({required this.source, required this.sourceId});

  /// Source name, for example `'soundcloud'`.
  final String source;

  /// Source-scoped id of the track.
  final String sourceId;

  /// Shared token cancelled when this track is dropped.
  CancelToken? cancelToken;
}

/// One SoundCloud media transcoding.
final class SoundCloudTranscoding {
  /// Creates a transcoding.
  const SoundCloudTranscoding({
    required this.protocol,
    required this.preset,
    required this.mimeType,
    required this.url,
  });

  /// `progressive`, `hls` or one of the encrypted HLS variants.
  final String protocol;

  /// Preset name, for example `aac_160k`.
  final String preset;

  /// MIME type of the stream.
  final String mimeType;

  /// Resolve endpoint; the stream URL comes from it plus `client_id`.
  final String url;

  /// `true` for plain (non-encrypted) HLS.
  bool get isHls => protocol == 'hls';

  /// `true` for a plain progressive file.
  bool get isProgressive => protocol == 'progressive';

  /// `true` when the stream is encrypted and needs extra work.
  bool get isEncrypted => protocol.contains('encrypted');
}

/// A track as SoundCloud returns it.
final class SoundCloudTrack {
  /// Creates a track.
  const SoundCloudTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.duration,
    required this.policy,
    required this.streamable,
    required this.transcodings,
    this.snipped = false,
    this.artworkUrl,
    this.genre,
    this.tags = const <String>[],
    this.description,
    this.playCount,
  });

  /// Numeric track id.
  final int id;

  /// Track title.
  final String title;

  /// Uploader name.
  final String artist;

  /// Track length.
  final Duration duration;

  /// `ALLOW`, `SNIP` or another policy string.
  final String policy;

  /// Whether the uploader allowed streaming.
  final bool streamable;

  /// `true` when the API marks the track as a cut Go+ fragment.
  final bool snipped;

  /// Available transcodings, in the order the API returned them.
  final List<SoundCloudTranscoding> transcodings;

  /// Square cover URL, or `null` when the track has none.
  final String? artworkUrl;

  /// Genre as SoundCloud reports it.
  final String? genre;

  /// Tags from `tag_list`, split and lower-cased.
  final List<String> tags;

  /// Upload description.
  final String? description;

  /// Play count.
  final int? playCount;

  /// `true` for a 30-second preview (spec 4.7: filter them in Auto mode).
  bool get isPreview =>
      policy == 'SNIP' || snipped || duration <= previewMaxDuration;

  /// Longest length that counts as a Go+ preview, not a real short track.
  static const Duration previewMaxDuration = Duration(seconds: 35);

  /// Best stream for us: progressive first (Range is easier), then HLS.
  SoundCloudTranscoding? get playable {
    final candidates = streams();
    return candidates.isEmpty ? null : candidates.first;
  }

  /// Usable streams, best first: plain MP3, then plain HLS by quality.
  ///
  /// Windows prefers the plain MP3 file: libmpv plays it without an HLS
  /// demuxer. When only HLS exists, the source layer bridges it through the
  /// local proxy.
  List<SoundCloudTranscoding> streams() {
    final progressive = transcodings
        .where((t) => t.isProgressive && !t.isEncrypted)
        .toList();
    final hls = transcodings
        .where(
          (t) => t.isHls && (t.preset == 'aac_160k' || t.preset == 'aac_96k'),
        )
        .toList();
    final otherHls = transcodings.where((t) => t.isHls).toList();
    return [...progressive, ...hls, ...otherHls];
  }

  /// Reads a track object. Returns `null` when required fields are missing.
  static SoundCloudTrack? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! num) return null;
    final media = json['media'];
    final rawTranscodings = media is Map
        ? media['transcodings'] as List? ?? const []
        : const [];
    final user = json['user'];
    final rawArtwork =
        json['artwork_url'] ?? (user is Map ? user['avatar_url'] : null);
    return SoundCloudTrack(
      id: id.toInt(),
      title: '${json['title'] ?? ''}',
      artist: user is Map
          ? '${user['username'] ?? 'SoundCloud'}'
          : 'SoundCloud',
      duration: Duration(
        milliseconds: (json['duration'] as num?)?.toInt() ?? 0,
      ),
      artworkUrl: rawArtwork is String ? _largeArtwork(rawArtwork) : null,
      policy: '${json['policy'] ?? ''}',
      streamable: json['streamable'] == true,
      snipped: json['snipped'] == true,
      genre: _text(json['genre']),
      tags: _tags(json['tag_list']),
      description: _text(json['description']),
      playCount: (json['playback_count'] as num?)?.toInt(),
      transcodings: [
        for (final raw in rawTranscodings)
          if (raw is Map && raw['url'] is String)
            SoundCloudTranscoding(
              protocol: '${raw['format']?['protocol'] ?? ''}',
              preset: '${raw['preset'] ?? ''}',
              mimeType: '${raw['format']?['mime_type'] ?? ''}',
              url: raw['url'] as String,
            ),
      ],
    );
  }

  /// Converts the hit into the app model.
  SourceTrack toSourceTrack() => SourceTrack(
    source: 'soundcloud',
    id: '$id',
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

  static String? _text(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }

  /// SoundCloud sends `tag_list` as a space-separated, quoted string.
  static List<String> _tags(Object? value) {
    if (value is! String) return const <String>[];
    return value
        .toLowerCase()
        .split(RegExp(r'[\\s\"]+'))
        .where((tag) => tag.trim().length > 1)
        .toSet()
        .toList(growable: false);
  }

  static String _largeArtwork(String url) => upgradeSoundCloudArtwork(url);
}
