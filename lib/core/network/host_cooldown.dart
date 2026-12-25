/// Shared host cooldown registry for stream hosts that stall.
///
/// A SoundCloud HLS host that has already produced a `receiveTimeout` is put
/// in a 15-minute cooldown so playback skips it immediately and falls through
/// to the next source instead of waiting on the same dead host again.
final class HostCooldownRegistry {
  /// Creates a registry with the given [cooldown] duration.
  HostCooldownRegistry({
    this.cooldown = defaultCooldown,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Default cooldown after a stalled request.
  static const Duration defaultCooldown = Duration(minutes: 15);

  /// The SoundCloud HLS host that stalls in the field.
  static const String soundCloudHlsHost =
      'playback.media-streaming.soundcloud.cloud';

  /// How long a stalled host stays in cooldown.
  final Duration cooldown;

  final DateTime Function() _now;
  final Map<String, DateTime> _untilByHost = <String, DateTime>{};

  static String _normalize(String host) => host.trim().toLowerCase();

  /// Marks [host] as cooling for [cooldown] (or [duration] when given).
  void markHost(String host, {Duration? duration}) {
    final key = _normalize(host);
    if (key.isEmpty) return;
    _untilByHost[key] = _now().add(duration ?? cooldown);
  }

  /// Marks the host of [uri] as cooling.
  void markUri(Uri uri, {Duration? duration}) =>
      markHost(uri.host, duration: duration);

  /// `true` while [host] is in cooldown.
  bool isCoolingHost(String host) {
    final key = _normalize(host);
    if (key.isEmpty) return false;
    final until = _untilByHost[key];
    if (until == null) return false;
    if (!_now().isBefore(until)) {
      _untilByHost.remove(key);
      return false;
    }
    return true;
  }

  /// `true` while the host of [uri] is in cooldown.
  bool isCoolingUri(Uri uri) => isCoolingHost(uri.host);

  /// Remaining cooldown for [host], or `null` when it is not cooling.
  Duration? remainingForHost(String host) {
    final key = _normalize(host);
    final until = _untilByHost[key];
    if (until == null) return null;
    final left = until.difference(_now());
    if (left <= Duration.zero) {
      _untilByHost.remove(key);
      return null;
    }
    return left;
  }

  /// Clears all cooldowns (for tests and diagnostics resets).
  void clear() => _untilByHost.clear();
}

/// Process-wide cooldown shared by the HLS proxy, SoundCloud client and
/// SoundCloud source.
final HostCooldownRegistry soundCloudHostCooldown = HostCooldownRegistry();
