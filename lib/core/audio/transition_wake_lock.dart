import 'dart:io';

import 'package:flutter/services.dart';

/// Keeps the CPU awake while the player switches to the next track.
///
/// Android doze can suspend the app isolate after the previous stream ended,
/// before the next URL is resolved and the system `MediaItem` is published.
/// The window is short, so a partial wake lock is held only around the
/// transition and released as soon as playback has been requested.
abstract interface class TransitionWakeLock {
  /// Acquires one reference to the wake lock.
  Future<void> acquire();

  /// Releases one reference; the native lock is dropped at zero.
  Future<void> release();
}

/// Platform wake lock backed by a tiny Android method channel.
///
/// On Windows, iOS and in unit tests every call is a no-op, so playback code
/// needs no platform branches.
final class PlatformTransitionWakeLock implements TransitionWakeLock {
  /// Creates the wake lock. [android] is injectable for tests.
  PlatformTransitionWakeLock({bool? android})
    : _android = android ?? Platform.isAndroid;

  static const MethodChannel _channel = MethodChannel(
    'spacesound/transition_wake_lock',
  );

  final bool _android;
  int _holds = 0;

  /// Number of active references, for tests and diagnostics.
  int get holds => _holds;

  @override
  Future<void> acquire() async {
    if (!_android) return;
    _holds++;
    if (_holds != 1) return;
    try {
      await _channel.invokeMethod<void>('acquire');
    } catch (_) {
      // A missing native handler must never block playback.
    }
  }

  @override
  Future<void> release() async {
    if (!_android || _holds == 0) return;
    _holds--;
    if (_holds != 0) return;
    try {
      await _channel.invokeMethod<void>('release');
    } catch (_) {
      // A missing native handler must never block playback.
    }
  }
}
