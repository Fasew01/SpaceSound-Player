import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/network/circuit_breaker.dart';
import 'package:spacesound/core/network/network_route.dart';
import 'package:spacesound/core/network/route_racer.dart';

NetworkRoute _route(String id) => NetworkRoute(
  id: id,
  kind: RouteKind.piped,
  baseUri: Uri.parse('https://$id.example'),
);

void main() {
  test('returns the fastest successful route', () async {
    final racer = RouteRacer(breaker: CircuitBreaker());

    final result = await racer.race([_route('slow'), _route('fast')], (
      route,
    ) async {
      if (route.id == 'slow') {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    });

    expect(result.route.id, 'fast');
    expect(result.elapsed, lessThan(const Duration(milliseconds: 40)));
  });

  test('fails when every route fails and counts failures', () async {
    final breaker = CircuitBreaker();
    final racer = RouteRacer(breaker: breaker);

    await expectLater(
      racer.race([_route('a'), _route('b')], (route) async {
        throw StateError('down');
      }),
      throwsA(isA<RouteRaceException>()),
    );
    expect(breaker.failures('a'), 1);
    expect(breaker.failures('b'), 1);
  });

  test('skips routes with an open circuit', () async {
    final breaker = CircuitBreaker(failuresToOpen: 1);
    breaker.recordFailure('a');
    final racer = RouteRacer(breaker: breaker);

    await expectLater(
      racer.race([_route('a')], (route) async {}),
      throwsA(isA<RouteRaceException>()),
    );
  });

  test('timeout counts as a failure', () async {
    final racer = RouteRacer(
      breaker: CircuitBreaker(),
      timeout: const Duration(milliseconds: 20),
    );

    await expectLater(
      racer.race([_route('slow')], (route) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }),
      throwsA(isA<RouteRaceException>()),
    );
  });
}
