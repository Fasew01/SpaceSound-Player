import 'package:spacesound/core/config/network_limits.dart';

/// Skips routes that failed [NetworkLimits.breakerFailures] times in a row
/// and gives them another chance after [NetworkLimits.breakerCooldown].
final class CircuitBreaker {
  /// Creates a breaker. [clock] is replaceable so tests need no real time.
  CircuitBreaker({
    this.failuresToOpen = NetworkLimits.breakerFailures,
    this.cooldown = NetworkLimits.breakerCooldown,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Failures in a row that open the circuit.
  final int failuresToOpen;

  /// How long an open circuit stays closed for new attempts.
  final Duration cooldown;

  final DateTime Function() _clock;
  final Map<String, _RouteState> _states = <String, _RouteState>{};

  /// `true` when a request may go through [routeId].
  bool canAttempt(String routeId) {
    final state = _states[routeId];
    if (state == null || state.openedAt == null) return true;
    return _clock().difference(state.openedAt!) >= cooldown;
  }

  /// `true` when the route is asleep right now.
  bool isOpen(String routeId) => !canAttempt(routeId);

  /// Counts one success and resets the route.
  void recordSuccess(String routeId) {
    final state = _states.putIfAbsent(routeId, _RouteState.new);
    state
      ..failures = 0
      ..openedAt = null;
  }

  /// Counts one failure and opens the circuit when the limit is reached.
  void recordFailure(String routeId) {
    final state = _states.putIfAbsent(routeId, _RouteState.new);
    state.failures++;
    if (state.failures >= failuresToOpen) {
      state.openedAt = _clock();
    }
  }

  /// Failures in a row for [routeId].
  int failures(String routeId) => _states[routeId]?.failures ?? 0;

  /// Forgets everything, for example after the network changes.
  void reset() => _states.clear();
}

final class _RouteState {
  int failures = 0;
  DateTime? openedAt;
}
