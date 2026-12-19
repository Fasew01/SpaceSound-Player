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
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/theme/app_theme.dart';
import 'package:spacesound/core/utils/app_logger.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';
import 'package:spacesound/shared/widgets/window_title_bar.dart';
import 'package:system_tray/system_tray.dart';
import 'package:window_manager/legacy.dart';

void main() {
  // Nothing heavy runs before runApp: the window paints on the first frame.
  WidgetsFlutterBinding.ensureInitialized();
  // Cap the in-memory image cache so covers cannot eat gigabytes of RAM.
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 50 * 1024 * 1024;
  if (Platform.isWindows) {
    // Native libmpv backend; `just_audio_windows` never runs on Windows.
    MediaKit.ensureInitialized();
    // The Flutter UI draws its own title bar on Windows.
    AppWindowChrome.enabled = true;
    unawaited(_prepareWindow());
  }
  if (Platform.isAndroid) {
    // Draw edge-to-edge behind transparent status and navigation bars, so
    // player and lyrics backdrops reach all screen edges without a black frame.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Color(0x00000000),
        systemNavigationBarColor: Color(0x00000000),
        systemNavigationBarDividerColor: Color(0x00000000),
      ),
    );
  }
  runApp(const SpaceSoundBootstrap());
}

/// Prepares the dark frameless window. The native runner already creates it
/// without WS_CAPTION, so no runtime title-bar style call is needed.
Future<void> _prepareWindow() async {
  try {
    await windowManager.ensureInitialized();
    await windowManager.setBackgroundColor(AppTheme.spaceBackground);
    await windowManager.setMinimumSize(const Size(420, 640));
  } catch (error) {
    debugPrint('window chrome init failed: $error');
  }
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
          // Full chain with source names and a prefetch cache: priority
          // source with a head start -> all fallbacks -> next-track preload.
          sourcedStreamResolverProvider.overrideWith(
            (ref) => ref.read(sourcedStreamCacheProvider).resolveForPlayback,
          ),
          streamResolverProvider.overrideWith(
            (ref) => (track) async {
              final stream = await ref
                  .read(sourcedStreamCacheProvider)
                  .resolveForPlayback(track);
              return stream.uri;
            },
          ),
          streamPrefetcherProvider.overrideWith(
            (ref) => ref.read(sourcedStreamCacheProvider).prefetch,
          ),
          releaseMetadataClientProvider.overrideWith((ref) {
            final logger = ref.read(loggerProvider);
            return ReleaseMetadataClient(
              dio: ref.read(dioProvider),
              log: (message) => logger.debug(message),
            );
          }),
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
      _startMirrorRefresh(container);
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
  // Warm the adaptive scorer in the background: it measures availability and
  // latency of every source, then re-checks every 10 minutes.
  try {
    unawaited(container.read(adaptiveSourceScorerProvider.notifier).refresh());
  } catch (_) {
    // Scoring is best effort.
  }
}

/// Starts the background mirror health check; a failure is logged only.
void _startMirrorRefresh(ProviderContainer container) {
  try {
    container.read(mirrorAutoRefreshProvider).start();
  } catch (error, stackTrace) {
    try {
      container
          .read(loggerProvider)
          .error(
            'Mirror auto-refresh failed to start',
            error: error,
            stackTrace: stackTrace,
          );
    } catch (_) {
      // Logger may not be available; ignore.
    }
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
        onLike: () async =>
            container.read(playbackProvider.notifier).toggleLike(),
        onDislike: () async =>
            container.read(playbackProvider.notifier).toggleDislike(),
      ),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.fasew01.spacesound.channel',
        androidNotificationChannelName: 'SpaceSound',
        androidNotificationIcon: 'drawable/ic_stat_notify',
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
  await hotKeyManager.register(
    HotKey(key: PhysicalKeyboardKey.mediaStop, modifiers: []),
    keyDownHandler: (_) => notifier.pause(),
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
