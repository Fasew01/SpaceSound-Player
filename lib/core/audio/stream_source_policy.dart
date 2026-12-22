import 'package:spacesound/core/config/network_limits.dart';

/// One audio-stream provider with its quality tier and hard timeout.
///
/// Lower [tier] means a preferred source: better codec/bitrate ceiling,
/// exact track identity rather than a metadata match, and a faster response.
/// The playback resolver never depends on which service recommended the
/// track; it builds this plan from the track itself.
final class StreamSourceProfile {
  /// Creates a profile.
  const StreamSourceProfile({
    required this.name,
    required this.tier,
    required this.timeout,
    required this.quality,
  });

  /// Resolver source name (`youtube`, `soundcloud-match`, ...).
  final String name;

  /// Priority tier, lower is better.
  final int tier;

  /// Hard timeout for resolving one URL from this provider.
  final Duration timeout;

  /// Human-readable codec/bitrate rationale for diagnostics.
  final String quality;
}

/// Quality and speed grading for audio-stream providers.
///
/// The order favours exact track identity and the highest available audio
/// stream (InnerTube m4a/opus), then the track's own catalogue source, then
/// mirrors and metadata-matched fallbacks. Timeouts are hard upper bounds so
/// one slow provider can never keep the listener waiting.
abstract final class StreamSourcePolicy {
  /// Direct YouTube Music (InnerTube) audio: best codec and exact video id.
  static const youtube = StreamSourceProfile(
    name: 'youtube',
    tier: 0,
    timeout: NetworkLimits.youtubeSourceTimeout,
    quality: 'audio/mp4 m4a or opus, highest bitrate',
  );

  /// Track's own SoundCloud catalogue entry: exact id, MP3/HLS AAC 160k.
  static const soundcloud = StreamSourceProfile(
    name: 'soundcloud',
    tier: 0,
    timeout: NetworkLimits.soundCloudResolveTimeout,
    quality: 'progressive MP3 or HLS AAC 160k, exact id',
  );

  /// Piped mirrors of the same YouTube video.
  static const piped = StreamSourceProfile(
    name: 'piped',
    tier: 1,
    timeout: NetworkLimits.youtubeSourceTimeout,
    quality: 'mirrored InnerTube audio, exact id, variable latency',
  );

  /// Invidious mirrors of the same YouTube video.
  static const invidious = StreamSourceProfile(
    name: 'invidious',
    tier: 1,
    timeout: NetworkLimits.youtubeSourceTimeout,
    quality: 'mirrored InnerTube audio, exact id, variable latency',
  );

  /// SoundCloud cross-match by artist, title and duration.
  static const soundcloudMatch = StreamSourceProfile(
    name: 'soundcloud-match',
    tier: 2,
    timeout: NetworkLimits.soundCloudResolveTimeout,
    quality: 'MP3 or HLS AAC 160k, metadata match',
  );

  /// Russian MP3 mirrors by artist and title.
  static const rusmp3 = StreamSourceProfile(
    name: 'rusmp3',
    tier: 3,
    timeout: NetworkLimits.rusMp3Timeout,
    quality: 'MP3 search, metadata match',
  );

  /// Audius metadata-matched audio.
  static const audius = StreamSourceProfile(
    name: 'audius',
    tier: 4,
    timeout: NetworkLimits.streamResolveTimeout,
    quality: 'MP3/AAC catalogue match, metadata match',
  );

  /// All known profiles by resolver name.
  static const Map<String, StreamSourceProfile> profiles = {
    'youtube': youtube,
    'soundcloud': soundcloud,
    'piped': piped,
    'invidious': invidious,
    'soundcloud-match': soundcloudMatch,
    'rusmp3': rusmp3,
    'audius': audius,
  };

  /// Profile for [name], or a conservative last-resort default.
  static StreamSourceProfile profileOf(String name) =>
      profiles[name] ??
      StreamSourceProfile(
        name: name,
        tier: 99,
        timeout: NetworkLimits.streamResolveTimeout,
        quality: 'unknown provider',
      );

  /// Hard timeout for one resolve attempt.
  static Duration timeoutOf(String name) => profileOf(name).timeout;

  /// Sorts provider names by tier while keeping their relative order inside
  /// the same tier.
  static List<String> rank(Iterable<String> names) {
    final indexed = names.toList().asMap().entries.toList();
    indexed.sort((a, b) {
      final byTier = profileOf(a.value).tier.compareTo(profileOf(b.value).tier);
      if (byTier != 0) return byTier;
      return a.key.compareTo(b.key);
    });
    return [for (final entry in indexed) entry.value];
  }
}
