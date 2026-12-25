/// Timeouts and budgets for the network layer (spec 4.1, 4.2).
abstract final class NetworkLimits {
  /// One route attempt, after which the route counts as failed.
  static const Duration routeTimeout = Duration(seconds: 2);

  /// Connect and response timeout for metadata sources (Deezer and others).
  ///
  /// On mobile networks and VPN tunnels a TLS handshake can take 2.2-3 s, so
  /// the 2 s route timeout is too tight for these requests.
  static const Duration sourceConnectTimeout = Duration(milliseconds: 3500);

  /// Worst case from request to sound or error.
  static const Duration totalBudget = Duration(seconds: 8);

  /// Timeout for resolving a stream URL from one general source.
  static const Duration streamResolveTimeout = Duration(seconds: 4);

  /// Timeout for creating or loading one source provider.
  static const Duration sourceInitTimeout = Duration(seconds: 4);

  /// Timeout for one YouTube source attempt (direct, Piped, Invidious).
  static const Duration youtubeSourceTimeout = Duration(milliseconds: 2500);

  /// Hard timeout for every RusMp3 request and HTML parse step.
  static const Duration rusMp3Timeout = Duration(milliseconds: 3000);

  /// How long a chosen stream may stay silent after play is requested before
  /// it is treated as broken and the next source is tried.
  static const Duration streamStartTimeout = Duration(seconds: 3);

  /// Head start for the priority source in the source race.
  static const Duration priorityHeadStart = Duration(milliseconds: 350);

  /// Head start for the very first track after launch, before the source
  /// scorer knows the current network. Zero starts YouTube, SoundCloud and
  /// RusMp3 together, so a blocked YouTube never delays the first sound.
  static const Duration coldStartHeadStart = Duration.zero;

  /// Timeout for the SoundCloud match fallback. On Windows the HLS bridge
  /// returns a live streaming URI at once, so only API resolution is covered.
  static const Duration soundCloudResolveTimeout = Duration(seconds: 8);

  /// Connect timeout for one direct SoundCloud request.
  static const Duration soundCloudConnectTimeout = Duration(seconds: 7);

  /// Receive timeout for one direct SoundCloud request.
  static const Duration soundCloudReceiveTimeout = Duration(seconds: 10);

  /// Send timeout for one direct SoundCloud request.
  static const Duration soundCloudSendTimeout = Duration(seconds: 10);

  /// How long a prefetched stream URL stays valid in the resolve cache.
  static const Duration streamCacheTtl = Duration(minutes: 10);

  /// Timeout for loading a resolved stream in the audio engine.
  ///
  /// YouTube, mirrors and SoundCloud match are already raced during URL
  /// resolution, so a stalled engine load is cut at 4 seconds and the track
  /// moves on instead of freezing playback for 12 seconds.
  static const Duration streamLoadTimeout = Duration(seconds: 4);

  /// Timeout for the immediate retry after a failed engine load.
  static const Duration streamRetryTimeout = Duration(seconds: 4);

  /// How long a loaded track may stay silent before the player retries it with
  /// a fresh stream URL, then skips it. A stalled libmpv buffer is caught
  /// here without slowing down normal track starts.
  static const Duration startupWatchdog = Duration(seconds: 4);

  /// Retries per request after the first attempt.
  static const int retries = 2;

  /// Delay before the first retry; doubles up to [maxRetryDelay].
  static const Duration firstRetryDelay = Duration(milliseconds: 500);

  /// Upper bound of the retry delay.
  static const Duration maxRetryDelay = Duration(seconds: 2);

  /// Failures in a row that put a route to sleep.
  static const int breakerFailures = 3;

  /// How long a broken route is skipped.
  static const Duration breakerCooldown = Duration(minutes: 5);

  /// Mirrors in one race (spec 4.3: 3–5 best).
  static const int raceMirrors = 4;

  /// User-Agent for every outgoing request (spec 4.2).
  static const String userAgent =
      'SpaceSound/0.0.1 (+https://github.com/Fasew01/SpaceSound-Player)';

  /// Browser User-Agent for pages that need a real one (SoundCloud, YouTube).
  static const String browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// How long a SoundCloud `client_id` stays valid in the cache.
  static const Duration clientIdTtl = Duration(hours: 6);

  /// How long a loaded `mirrors.json` is reused.
  static const Duration mirrorCacheTtl = Duration(hours: 12);

  /// Where `mirrors.json` is loaded from, in order (spec 4.4).
  ///
  /// The `data` branch does not exist on the remote; the current file lives
  /// on `main` under `assets/mirrors.json`. GitHub Raw is tried first, then
  /// the jsDelivr CDN as the fallback.
  static const List<String> mirrorsSources = [
    'https://raw.githubusercontent.com/Fasew01/SpaceSound-Player/main/assets/mirrors.json',
    'https://cdn.jsdelivr.net/gh/Fasew01/SpaceSound-Player@main/assets/mirrors.json',
  ];

  /// Normal interval between mirror health checks after stabilization.
  static const Duration mirrorRefreshNormal = Duration(minutes: 25);

  /// Faster interval while fewer than 3 mirrors are stable.
  static const Duration mirrorRefreshStabilizing = Duration(minutes: 10);

  /// Fastest interval while fewer than 2 mirrors answer.
  static const Duration mirrorRefreshUnstable = Duration(minutes: 7);
}
