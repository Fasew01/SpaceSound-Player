import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Chooses when a lower audio bitrate is acceptable.
///
/// Rules:
/// - The highest bitrate is used by default.
/// - A high ping or VPN latency never lowers the bitrate.
/// - Only long tracks (10 minutes or more) may use a lower bitrate, and only
///   after at least two rebuffers in that track or while mobile data saver is
///   on. The lower mode lasts for 10 minutes after the second rebuffer.
final class AudioBitratePolicy {
  /// Creates the policy. [now] is injectable for tests.
  AudioBitratePolicy({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Tracks shorter than this always keep the highest bitrate.
  static const Duration minLongTrack = Duration(minutes: 10);

  /// Rebuffers older than this are ignored.
  static const Duration rebufferWindow = Duration(minutes: 10);

  /// How long the reduced bitrate stays active after repeated buffering.
  static const Duration lowTtl = Duration(minutes: 10);

  /// Number of rebuffers in one track needed to lower the bitrate.
  static const int rebufferThreshold = 2;

  final DateTime Function() _now;

  String? _trackKey;
  final List<DateTime> _rebuffers = <DateTime>[];
  DateTime? _lowUntil;
  bool _mobileDataSaver = false;
  int? _lastLatencyMs;

  /// Last measured source latency. Recorded for diagnostics only: it never
  /// changes the bitrate decision.
  int? get lastLatencyMs => _lastLatencyMs;

  /// `true` while the reduced-bitrate window after repeated buffering is on.
  bool get lowWindowActive {
    final until = _lowUntil;
    return until != null && _now().isBefore(until);
  }

  /// Starts a new track. Rebuffers of other tracks are forgotten.
  void startTrack(String trackKey) {
    if (_trackKey == trackKey) return;
    _trackKey = trackKey;
    _rebuffers.clear();
  }

  /// Updates the mobile data saver switch from settings.
  void noteDataSaver(bool enabled) {
    _mobileDataSaver = enabled;
  }

  /// Records the current latency. Deliberately does not affect bitrate.
  void noteLatency(int? latencyMs) {
    _lastLatencyMs = latencyMs;
  }

  /// Records one mid-track rebuffer event.
  void noteRebuffer() {
    final now = _now();
    final until = _lowUntil;
    if (until != null && !now.isBefore(until)) _lowUntil = null;
    if (lowWindowActive) return;
    _rebuffers.removeWhere((t) => now.difference(t) > rebufferWindow);
    _rebuffers.add(now);
    if (_rebuffers.length >= rebufferThreshold) {
      _lowUntil = now.add(lowTtl);
      _rebuffers.clear();
    }
  }

  /// Whether [trackKey] with [duration] should use a lower bitrate now.
  bool preferLowFor(String trackKey, Duration? duration) {
    if (duration == null || duration < minLongTrack) return false;
    if (lowWindowActive) return true;
    if (_mobileDataSaver) return true;
    return _trackKey == trackKey && _rebuffers.length >= rebufferThreshold;
  }
}

/// Shared bitrate policy used by playback and stream resolution.
final audioBitratePolicyProvider = Provider<AudioBitratePolicy>(
  (ref) => AudioBitratePolicy(),
);
