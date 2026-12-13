import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/network/circuit_breaker.dart';

void main() {
  test('opens after three failures and reopens after the cooldown', () {
    var now = DateTime(2026, 12, 13, 12);
    final breaker = CircuitBreaker(clock: () => now);

    breaker
      ..recordFailure('route')
      ..recordFailure('route');
    expect(breaker.canAttempt('route'), isTrue);

    breaker.recordFailure('route');
    expect(breaker.canAttempt('route'), isFalse);
    expect(breaker.isOpen('route'), isTrue);

    now = now.add(const Duration(minutes: 5));
    expect(breaker.canAttempt('route'), isTrue);
  });

  test('a success resets the failure counter', () {
    final breaker = CircuitBreaker();

    breaker
      ..recordFailure('route')
      ..recordFailure('route')
      ..recordSuccess('route');

    expect(breaker.failures('route'), 0);
    expect(breaker.isOpen('route'), isFalse);
  });
}
