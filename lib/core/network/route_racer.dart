import 'dart:async';

import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/circuit_breaker.dart';
import 'package:spacesound/core/network/network_route.dart';

/// One lightweight request that proves a route works.
typedef RouteProbe = Future<void> Function(NetworkRoute route);

/// Winner of a race.
final class RouteRaceResult {
  /// Creates the result of the winning [route].
  const RouteRaceResult({required this.route, required this.elapsed});

  /// Route that answered first.
  final NetworkRoute route;

  /// How long the winning answer took.
  final Duration elapsed;
}

/// Race failed: every candidate route errored, timed out or was asleep.
final class RouteRaceException implements Exception {
  /// Creates the exception with the per-route [errors].
  const RouteRaceException(this.errors);

  /// Last error per route id.
  final Map<String, Object> errors;

  @override
  String toString() => 'No route answered: $errors';
}

/// Races routes in parallel and remembers which one is alive (spec 4.3).
final class RouteRacer {
  /// Creates a racer with a shared [breaker] and a per-route [timeout].
  RouteRacer({
    required this.breaker,
    this.timeout = NetworkLimits.routeTimeout,
  });

  /// Shared circuit breaker.
  final CircuitBreaker breaker;

  /// Per-route timeout.
  final Duration timeout;

  /// Probes all healthy [routes] at once and returns the fastest success.
  Future<RouteRaceResult> race(
    List<NetworkRoute> routes,
    RouteProbe probe,
  ) async {
    final candidates = routes
        .where((route) => breaker.canAttempt(route.id))
        .toList();
    if (candidates.isEmpty) {
      throw RouteRaceException({
        for (final route in routes) route.id: 'circuit is open',
      });
    }

    final completer = Completer<RouteRaceResult>();
    final errors = <String, Object>{};
    var pending = candidates.length;

    void handleFailure(NetworkRoute route, Object error) {
      breaker.recordFailure(route.id);
      errors[route.id] = error;
      pending--;
      if (pending == 0 && !completer.isCompleted) {
        completer.completeError(RouteRaceException(errors));
      }
    }

    for (final route in candidates) {
      final stopwatch = Stopwatch()..start();
      unawaited(
        probe(route).timeout(timeout).then((_) {
          breaker.recordSuccess(route.id);
          if (!completer.isCompleted) {
            completer.complete(
              RouteRaceResult(route: route, elapsed: stopwatch.elapsed),
            );
          }
        }, onError: (Object error) => handleFailure(route, error)),
      );
    }

    return completer.future;
  }
}
