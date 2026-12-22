import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/transition_wake_lock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('acquires once and releases at zero references', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('spacesound/transition_wake_lock'),
          (call) async {
            calls.add(call.method);
            return null;
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('spacesound/transition_wake_lock'),
            null,
          ),
    );

    final lock = PlatformTransitionWakeLock(android: true);
    await lock.acquire();
    await lock.acquire();
    expect(lock.holds, 2);
    expect(calls, ['acquire']);
    await lock.release();
    expect(lock.holds, 1);
    expect(calls, ['acquire']);
    await lock.release();
    expect(lock.holds, 0);
    expect(calls, ['acquire', 'release']);
  });

  test('is a no-op outside Android', () async {
    final lock = PlatformTransitionWakeLock(android: false);
    await lock.acquire();
    await lock.release();
    expect(lock.holds, 0);
  });
}
