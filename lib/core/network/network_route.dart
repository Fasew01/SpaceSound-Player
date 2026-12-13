/// What a route is used for.
enum RouteKind {
  /// SoundCloud web API (`api-v2.soundcloud.com`).
  soundCloudApi,

  /// SoundCloud audio host (HLS segments).
  soundCloudAudio,

  /// YouTube itself.
  youtube,

  /// Piped mirror.
  piped,

  /// Invidious mirror.
  invidious,

  /// Lyrics service.
  lrclib,

  /// GitHub (mirrors list, releases).
  github,
}

/// One network path: a base address plus what it serves.
final class NetworkRoute {
  /// Creates a route with a stable [id], a [kind] and its [baseUri].
  const NetworkRoute({
    required this.id,
    required this.kind,
    required this.baseUri,
  });

  /// Stable id used by the circuit breaker and the diagnostics screen.
  final String id;

  /// What the route is used for.
  final RouteKind kind;

  /// Base address, without a trailing slash.
  final Uri baseUri;

  @override
  String toString() => '$id (${baseUri.host})';
}
