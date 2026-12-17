import 'dart:async';

import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/sources/youtube/mirror_repository.dart';

/// Background health check for the mirror list.
///
/// Normal mode checks every 25 minutes. While fewer than 2 mirrors answer,
/// checks run every 7 minutes; with 2 healthy mirrors every 10 minutes, until
/// the list stabilizes at 3+ live mirrors. The timer is always single: calling
/// [start] twice does not create a second timer.
final class MirrorAutoRefresh {
  /// Creates the scheduler around [repository].
  MirrorAutoRefresh({
    required this.repository,
    this.onRefreshed,
    this.log,
    this.normalInterval = NetworkLimits.mirrorRefreshNormal,
    this.stabilizingInterval = NetworkLimits.mirrorRefreshStabilizing,
    this.unstableInterval = NetworkLimits.mirrorRefreshUnstable,
    this.initialDelay = const Duration(seconds: 15),
    this.stableThreshold = 3,
    this.partialThreshold = 2,
  });

  /// Repository that loads and probes the mirrors.
  final MirrorRepository repository;

  /// Called after a successful check, for example to refresh source providers.
  final void Function()? onRefreshed;

  /// Optional log sink.
  final void Function(String message)? log;

  /// Interval after the list is stable.
  final Duration normalInterval;

  /// Interval while 2 mirrors answer.
  final Duration stabilizingInterval;

  /// Interval while fewer than 2 mirrors answer.
  final Duration unstableInterval;

  /// Delay before the first background check after app start.
  final Duration initialDelay;

  /// Number of live mirrors that makes the list stable.
  final int stableThreshold;

  /// Number of live mirrors that already counts as partial recovery.
  final int partialThreshold;

  Timer? _timer;
  bool _running = false;
  bool _refreshing = false;
  int _checks = 0;

  /// `true` while the scheduler is armed.
  bool get isRunning => _running;

  /// Number of completed checks (for diagnostics and tests).
  int get checks => _checks;

  /// Chooses the next delay from the number of live mirrors.
  Duration intervalFor(int liveMirrors) {
    if (liveMirrors >= stableThreshold) return normalInterval;
    if (liveMirrors >= partialThreshold) return stabilizingInterval;
    return unstableInterval;
  }

  /// Arms the background checks. Does nothing when already running.
  void start() {
    if (_running) return;
    _running = true;
    _schedule(initialDelay);
  }

  /// Stops the timer. Safe to call more than once.
  void stop() {
    _running = false;
    _timer?.cancel();
    _timer = null;
  }

  /// Runs one reload and health check now, then schedules the next one.
  Future<void> refreshNow() async {
    if (!_running || _refreshing) return;
    _refreshing = true;
    try {
      await repository.checkAndRefresh();
      _checks++;
      onRefreshed?.call();
    } catch (error) {
      log?.call('mirror background refresh failed: $error');
    } finally {
      _refreshing = false;
      if (_running) {
        final interval = intervalFor(repository.liveMirrorCount);
        log?.call(
          'mirror next check in ${interval.inMinutes} min '
          '(live=${repository.liveMirrorCount})',
        );
        _schedule(interval);
      }
    }
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (!_running) return;
    _timer = Timer(delay, () {
      unawaited(refreshNow());
    });
  }
}
