import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Transport button sent by the system media session.
enum SmtcButton { play, pause, stop, next, previous }

/// Parses the button name sent by the native Windows SMTC host.
SmtcButton? smtcButtonFromName(String name) {
  for (final button in SmtcButton.values) {
    if (button.name == name) return button;
  }
  return null;
}

/// One metadata/status update for the system media session.
final class SmtcPlaybackInfo {
  /// Creates an update.
  const SmtcPlaybackInfo({
    required this.title,
    required this.artist,
    required this.status,
    required this.canNext,
    required this.canPrevious,
    this.album = '',
    this.artworkUrl = '',
    this.position = Duration.zero,
    this.duration,
  });

  /// Track title.
  final String title;

  /// Track artist.
  final String artist;

  /// Album title, when known.
  final String album;

  /// Cover URL, when known.
  final String artworkUrl;

  /// `playing`, `paused`, `stopped` or `closed`.
  final String status;

  /// Whether the Next button is enabled.
  final bool canNext;

  /// Whether the Previous button is enabled.
  final bool canPrevious;

  /// Current position.
  final Duration position;

  /// Track length, when known.
  final Duration? duration;

  /// Payload for the native method channel.
  Map<String, Object?> toMap() => <String, Object?>{
    'title': title,
    'artist': artist,
    'album': album,
    'artwork': artworkUrl,
    'status': status,
    'canNext': canNext,
    'canPrevious': canPrevious,
    'positionMs': position.inMilliseconds,
    'durationMs': duration?.inMilliseconds ?? 0,
  };
}

/// Bridge to the native system media session.
abstract interface class SmtcBridge {
  /// Sends a metadata/status update.
  Future<void> update(SmtcPlaybackInfo info);

  /// Marks the session closed.
  Future<void> close();

  /// Registers the callback for hardware media keys.
  Future<void> attach(Future<void> Function(SmtcButton button) onButton);
}

/// No-op bridge on platforms without SMTC.
final class NoopSmtcBridge implements SmtcBridge {
  /// Creates the no-op bridge.
  const NoopSmtcBridge();

  @override
  Future<void> update(SmtcPlaybackInfo info) async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> attach(
    Future<void> Function(SmtcButton button) onButton,
  ) async {}
}

/// Windows implementation over a method channel to `windows/runner`.
final class MethodChannelSmtcBridge implements SmtcBridge {
  /// Creates the bridge.
  MethodChannelSmtcBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('spacesound/smtc');

  final MethodChannel _channel;

  @override
  Future<void> attach(Future<void> Function(SmtcButton button) onButton) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'button') return null;
      final name = call.arguments;
      if (name is! String) return null;
      final button = smtcButtonFromName(name);
      if (button != null) await onButton(button);
      return null;
    });
  }

  @override
  Future<void> update(SmtcPlaybackInfo info) async {
    try {
      await _channel.invokeMethod<void>('update', info.toMap());
    } on MissingPluginException {
      // Tests and other hosts have no native SMTC channel.
    } on PlatformException {
      // A native SMTC failure must never break playback.
    }
  }

  @override
  Future<void> close() async {
    try {
      await _channel.invokeMethod<void>('update', <String, Object?>{
        'title': '',
        'artist': '',
        'album': '',
        'artwork': '',
        'status': 'closed',
        'canNext': false,
        'canPrevious': false,
        'positionMs': 0,
        'durationMs': 0,
      });
    } on MissingPluginException {
      // No native host.
    } on PlatformException {
      // Ignore native failures.
    }
  }
}

/// Routes system media button events to player callbacks.
final class SmtcButtonHandler {
  /// Creates the router.
  const SmtcButtonHandler({
    required this.onPlay,
    required this.onPause,
    required this.onNext,
    required this.onPrevious,
    required this.onStop,
  });

  /// Play/resume callback.
  final Future<void> Function() onPlay;

  /// Pause callback.
  final Future<void> Function() onPause;

  /// Next track callback.
  final Future<void> Function() onNext;

  /// Previous track callback.
  final Future<void> Function() onPrevious;

  /// Stop callback.
  final Future<void> Function() onStop;

  /// Runs the action for [button].
  Future<void> handle(SmtcButton button) async {
    switch (button) {
      case SmtcButton.play:
        await onPlay();
      case SmtcButton.pause:
        await onPause();
      case SmtcButton.stop:
        await onStop();
      case SmtcButton.next:
        await onNext();
      case SmtcButton.previous:
        await onPrevious();
    }
  }
}

/// System media bridge. Windows gets the native session; other platforms get
/// a no-op bridge.
final smtcBridgeProvider = Provider<SmtcBridge>((ref) {
  if (!kIsWeb && Platform.isWindows) return MethodChannelSmtcBridge();
  return const NoopSmtcBridge();
});
