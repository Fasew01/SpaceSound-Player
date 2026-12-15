// ignore_for_file: implementation_imports, deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:media_kit/media_kit.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/audio/media_handler.dart';
import 'package:spacesound/core/cache/cover_cache.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/theme/app_theme.dart';
import 'package:spacesound/core/utils/app_logger.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:system_tray/system_tray.dart';
import 'package:window_manager/src/legacy/window_manager.dart';
import 'package:window_manager/src/legacy/window_listener.dart';

void main() {
  // Nothing heavy runs before runApp: the window paints on the first frame.
  WidgetsFlutterBinding.ensureInitialized();
  // Cap the in-memory image cache so covers cannot eat gigabytes of RAM.
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 50 * 1024 * 1024;
  if (Platform.isWindows) {
    // Native libmpv backend; `just_audio_windows` never runs on Windows.
    MediaKit.ensureInitialized();
  }
  runApp(const SpaceSoundBootstrap());
}

/// Paints immediately, then opens storage and starts the services.
class SpaceSoundBootstrap extends StatefulWidget {
  /// Creates the bootstrap wrapper.
  const SpaceSoundBootstrap({super.key});

  @override
  State<SpaceSoundBootstrap> createState() => _SpaceSoundBootstrapState();
}

class _SpaceSoundBootstrapState extends State<SpaceSoundBootstrap> {
  ProviderContainer? _container;
  Object? _failure;

  @override
  void initState() {
    super.initState();
    // One frame is already scheduled; storage opens after it.
    unawaited(_boot());
  }

  @override
  void dispose() {
    _container?.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    try {
      final appLogger = await AppLogger.create();
      _installErrorHandlers(appLogger);

      final database = AppDatabase.openFile(await defaultDatabaseFile());
      final settings = await SettingsRepository.create();

      final container = ProviderContainer(
        overrides: [
          loggerProvider.overrideWithValue(appLogger),
          databaseProvider.overrideWithValue(database),
          settingsRepositoryProvider.overrideWithValue(settings),
          // Stream URLs come from the source chain (SoundCloud -> Audius).
          streamResolverProvider.overrideWith(
            (ref) => (track) async {
              final priority = ref.read(settingsProvider).sourcePriority;
              // Resolve lazily: try the first source first and only touch the
              // backups when it fails, so playback never waits on slow nodes.
              final getters = <Future<MusicSource> Function()>[];
              Future<MusicSource> sc() =>
                  ref.read(soundCloudSourceProvider.future);
              Future<MusicSource> au() => ref.read(audiusSourceProvider.future);
              Future<MusicSource> yt() =>
                  ref.read(youtubeSourceProvider.future);
              if (track.source == 'youtube') {
                // The YouTube chain uses InnerTube search plus mirror streams.
                getters.addAll([yt, sc]);
              } else {
                switch (priority) {
                  case SourcePriority.audiusFirst:
                    getters.addAll([au, sc, yt]);
                  case SourcePriority.soundcloudOnly:
                    getters.add(sc);
                  case SourcePriority.youtubeFirst:
                    getters.addAll([yt, au, sc]);
                  case SourcePriority.auto:
                    getters.addAll([sc, au, yt]);
                }
              }
              Object? lastError;
              for (final get in getters) {
                try {
                  final source = await get().timeout(
                    NetworkLimits.streamResolveTimeout,
                  );
                  return await source
                      .resolveStream(track)
                      .timeout(NetworkLimits.streamResolveTimeout);
                } catch (error) {
                  lastError = error;
                }
              }
              throw lastError ?? StateError('No audio source available');
            },
          ),
        ],
      );
      if (!mounted) {
        container.dispose();
        return;
      }
      setState(() => _container = container);

      // Background work: never blocks the UI.
      unawaited(_warmUp(container));
      unawaited(_initBackgroundServices(container));
    } catch (error, stackTrace) {
      if (!mounted) return;
      setState(() => _failure = error);
      debugPrint('startup failed: $error\n$stackTrace');
    }
  }

  @override
  Widget build(BuildContext context) {
    final container = _container;
    if (container != null) {
      return UncontrolledProviderScope(
        container: container,
        child: const SpaceSoundApp(),
      );
    }
    return _LaunchSplash(failure: _failure);
  }
}

/// First frame: a flat colour, so the window opens without any wait.
class _LaunchSplash extends StatelessWidget {
  const _LaunchSplash({this.failure});

  final Object? failure;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppTheme.spaceBackground,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: failure == null
              ? const SizedBox.square(dimension: 22, child: _SplashDot())
              : Text(
                  'SpaceSound could not start.\n$failure',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xB3FFFFFF)),
                ),
        ),
      ),
    );
  }
}

/// Tiny pulsing dot: no ticker, no images, no plugin calls.
class _SplashDot extends StatefulWidget {
  const _SplashDot();

  @override
  State<_SplashDot> createState() => _SplashDotState();
}

class _SplashDotState extends State<_SplashDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.25, end: 1).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOutSine),
      ),
      child: const DecoratedBox(
        decoration: BoxDecoration(color: AppTheme.seed, shape: BoxShape.circle),
        child: SizedBox.expand(),
      ),
    );
  }
}

/// Warms the cache and the SoundCloud session without blocking the UI.
Future<void> _warmUp(ProviderContainer container) async {
  try {
    final settings = container.read(settingsProvider);
    await CoverCache.cleanup(settings.coverCacheLimitMb);
  } catch (_) {
    // Cache cleanup is best effort.
  }
  try {
    // Starts the HLS bridge and fetches/caches the web `client_id`.
    unawaited(container.read(soundCloudSourceProvider.future));
    await container.read(soundCloudClientProvider).clientId();
  } catch (_) {
    // Offline start is fine; the first request retries.
  }
}

Future<void> _initBackgroundServices(ProviderContainer container) async {
  // System media service: never block startup, never crash the app on failure.
  try {
    final handler = await AudioService.init(
      builder: () => MediaHandler(
        onPlay: () async =>
            container.read(playbackProvider.notifier).togglePlay(),
        onPause: () async => container.read(playbackProvider.notifier).pause(),
        onNext: () async => container.read(playbackProvider.notifier).next(),
        onPrevious: () async =>
            container.read(playbackProvider.notifier).previous(),
        onSeek: (position) async =>
            container.read(playbackProvider.notifier).seek(position),
      ),
      config: const AudioServiceConfig(
        androidNotificationChannelName: 'SpaceSound',
        androidNotificationOngoing: true,
      ),
    ).timeout(const Duration(seconds: 3));
    setMediaHandler(handler);
    container.invalidate(mediaHandlerProvider);
  } catch (error, stackTrace) {
    try {
      container
          .read(loggerProvider)
          .error(
            'AudioService init failed or timed out',
            error: error,
            stackTrace: stackTrace,
          );
    } catch (_) {
      // Logger may not be available; ignore.
    }
  }

  if (Platform.isWindows) {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setMinimumSize(const Size(420, 640));
      await windowManager.setPreventClose(true);
      windowManager.addListener(_WindowListener(container));
      await _setupTray(container);
      await _registerHotkeys(container);
      AppLifecycleListener(
        onDetach: () {
          unawaited(container.read(playbackProvider.notifier).shutdown());
        },
      );
    } catch (error, stackTrace) {
      try {
        container
            .read(loggerProvider)
            .error(
              'Windows tray/hotkeys init failed',
              error: error,
              stackTrace: stackTrace,
            );
      } catch (_) {
        // Ignore.
      }
    }
  }
}

Future<void> _setupTray(ProviderContainer container) async {
  final tray = SystemTray();
  await tray.initSystemTray(
    title: 'SpaceSound',
    iconPath: 'windows/runner/resources/app_icon.ico',
  );
  await tray.setContextMenu([
    MenuItem(
      label: 'Play/Pause',
      onClicked: () {
        unawaited(container.read(playbackProvider.notifier).togglePlay());
      },
    ),
    MenuItem(
      label: 'Next',
      onClicked: () {
        unawaited(container.read(playbackProvider.notifier).next());
      },
    ),
    MenuItem(
      label: 'Previous',
      onClicked: () {
        unawaited(container.read(playbackProvider.notifier).previous());
      },
    ),
    MenuSeparator(),
    MenuItem(
      label: 'Show',
      onClicked: () {
        unawaited(windowManager.show());
      },
    ),
    MenuItem(
      label: 'Quit',
      onClicked: () async {
        await container.read(playbackProvider.notifier).shutdown();
        exit(0);
      },
    ),
  ]);
  tray.registerSystemTrayEventHandler((eventName) {
    if (eventName == "leftMouseUp") {
      windowManager.show();
    }
  });
}

Future<void> _registerHotkeys(ProviderContainer container) async {
  final notifier = container.read(playbackProvider.notifier);
  await hotKeyManager.register(
    HotKey(key: PhysicalKeyboardKey.mediaPlayPause, modifiers: []),
    keyDownHandler: (_) => notifier.togglePlay(),
  );
  await hotKeyManager.register(
    HotKey(key: PhysicalKeyboardKey.mediaTrackNext, modifiers: []),
    keyDownHandler: (_) => notifier.next(),
  );
  await hotKeyManager.register(
    HotKey(key: PhysicalKeyboardKey.mediaTrackPrevious, modifiers: []),
    keyDownHandler: (_) => notifier.previous(),
  );
}

class _WindowListener extends WindowListener {
  _WindowListener(this.container);
  final ProviderContainer container;

  @override
  void onWindowClose() {
    unawaited(_shutdownAndExit(container));
  }
}

/// Releases the audio engine, then exits. Always exits, even on failure.
Future<void> _shutdownAndExit(ProviderContainer container) async {
  const timeout = Duration(seconds: 3);
  try {
    await container.read(playbackProvider.notifier).shutdown().timeout(timeout);
  } catch (_) {
    // Continue: the process must exit anyway.
  }
  try {
    await container.read(audioEngineProvider).dispose().timeout(timeout);
  } catch (_) {
    // Continue: the process must exit anyway.
  }
  exit(0);
}

void _installErrorHandlers(AppLogger appLogger) {
  FlutterError.onError = (details) {
    appLogger.error(
      'FlutterError: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
    FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (error, stackTrace) {
    appLogger.error(
      'Uncaught platform error',
      error: error,
      stackTrace: stackTrace,
    );
    return true;
  };
}
